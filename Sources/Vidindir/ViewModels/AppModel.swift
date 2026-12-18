import AppKit
import Combine
import Foundation
import VidindirDomain

struct EngineUpdateSchedule: Sendable {
    let interval: Duration
    let sleep: @Sendable (Duration) async throws -> Void

    static let hourly = EngineUpdateSchedule(interval: .seconds(3_600)) { duration in
        try await Task.sleep(for: duration)
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var linkText = ""
    @Published private(set) var selectedFormat: DownloadFormat
    @Published private(set) var selectedQuality: DownloadQuality
    @Published private(set) var destinationDirectory: URL
    @Published private(set) var engineStatus: DownloadEngineStatus
    @Published private(set) var phase: DownloadPhase = .idle
    @Published private(set) var metrics: DownloadMetrics = .empty
    @Published private(set) var currentTitle = ""
    @Published private(set) var currentOutputURL: URL?
    @Published private(set) var processLog = ""
    @Published private(set) var isInstallingTools = false
    @Published private(set) var toolInstallStatus = "Checking required tools…"
    @Published private(set) var isCheckingEngineUpdates = false
    @Published private(set) var engineUpdateResult: DownloadEngineUpdateResult?
    @Published private(set) var requiresManualEngineRepair = false
    @Published private(set) var isDownloadOperationActive = false
    @Published private(set) var isEnqueuingDownload = false
    @Published private(set) var hasPendingDownloads = false
    @Published private(set) var downloadActivityRevision: UInt64 = 0
    @Published var showsResponsibleUse: Bool
    @Published var alert: AppAlert?

    private let preferences: DownloadPreferencesStore
    private let downloadBackend: any DownloadBackend
    private let engineManager: any DownloadEngineManaging
    private let defaults: UserDefaults
    private let engineUpdateSchedule: EngineUpdateSchedule
    private let downloadCoordinator: DownloadCoordinator?
    private var downloadTask: Task<Void, Never>?
    private var failedJobID: DownloadJobID?
    private var coordinatorEventsTask: Task<Void, Never>?
    private var installTask: Task<Void, Never>?
    private var installOperationID: UUID?
    private var engineUpdateTask: Task<Void, Never>?
    private var engineUpdateSchedulerTask: Task<Void, Never>?
    private var didBootstrap = false
    @Published private(set) var currentDownloadJobID: DownloadJobID?

    private static let responsibleUseKey = "legal.responsibleUseAccepted"

    init(
        downloadBackend: any DownloadBackend,
        engineManager: any DownloadEngineManaging,
        preferences: DownloadPreferencesStore = DownloadPreferencesStore(),
        defaults: UserDefaults = .standard,
        engineUpdateSchedule: EngineUpdateSchedule = .hourly,
        downloadCoordinator: DownloadCoordinator? = nil
    ) {
        self.downloadBackend = downloadBackend
        self.engineManager = engineManager
        self.preferences = preferences
        self.defaults = defaults
        self.engineUpdateSchedule = engineUpdateSchedule
        self.downloadCoordinator = downloadCoordinator

        let format = preferences.selectedFormat
        selectedFormat = format
        selectedQuality = preferences.quality(for: format)
        destinationDirectory = preferences.destinationDirectory(for: format)
        engineStatus = engineManager.currentStatus()
        showsResponsibleUse = !defaults.bool(forKey: Self.responsibleUseKey)
    }

    deinit {
        downloadTask?.cancel()
        coordinatorEventsTask?.cancel()
        installTask?.cancel()
        engineUpdateTask?.cancel()
        engineUpdateSchedulerTask?.cancel()
    }

    var shouldShowToolSetup: Bool {
        isInstallingTools || !engineStatus.isReady
    }

    var canPrepareEngine: Bool {
        engineManager.canPrepareAutomatically
            && !phase.isBusy
            && !downloadBackend.isDownloading
            && !isEnqueuingDownload
            && !hasPendingDownloads
            && !isInstallingTools
            && !isCheckingEngineUpdates
    }

    var missingToolsDescription: String {
        let names = engineStatus.missingComponents
        guard !names.isEmpty else { return "All required tools are ready." }
        let list = ListFormatter.localizedString(byJoining: names)
        if requiresManualEngineRepair {
            return "\(list) still needs manual repair. Open the setup guide, repair the listed component, then refresh the engine status."
        }
        switch engineStatus.recoveryKind {
        case .assessInterruptedMutation:
            return "A previous engine change was interrupted. Vidindir must verify \(list) before downloads can continue."
        case .repairUnhealthyComponents:
            return "\(list) did not pass its health check. Vidindir can repair Homebrew-managed components without touching your downloads."
        case .installMissingComponents, nil:
            return "Vidindir needs \(list) to download and convert media. The engine setup can prepare them for you."
        }
    }

    var engineSetupTitle: String {
        if isInstallingTools { return "Preparing engine…" }
        switch engineStatus.recoveryKind {
        case .assessInterruptedMutation, .repairUnhealthyComponents:
            return "Engine repair"
        case .installMissingComponents, nil:
            return "One-time setup"
        }
    }

    var engineSetupActionLabel: String {
        guard canPrepareEngine else { return "Open Setup Guide" }
        if requiresManualEngineRepair { return "Recheck Engine" }
        switch engineStatus.recoveryKind {
        case .assessInterruptedMutation, .repairUnhealthyComponents:
            return "Repair Engine"
        case .installMissingComponents, nil:
            return "Prepare Engine"
        }
    }

    var engineUpdateMessage: String {
        if isCheckingEngineUpdates {
            return "Checking for download engine updates…"
        }
        return engineUpdateResult?.message ?? "Automatic engine updates are enabled."
    }

    private var runningFormat: DownloadFormat?

    var postProcessingLabel: String {
        (runningFormat ?? selectedFormat) == .mp3 ? "Converting audio to MP3…" : "Merging audio and video…"
    }

    func bootstrap() {
        guard !didBootstrap else { return }
        didBootstrap = true
        refreshEngineStatus()
        startDownloadCoordinator()
        startEngineUpdateScheduler()
    }

    func refreshEngineStatus() {
        engineStatus = engineManager.currentStatus()
        if engineStatus.isReady
            || engineStatus.recoveryKind != .repairUnhealthyComponents {
            requiresManualEngineRepair = false
        }
    }

    func selectFormat(_ format: DownloadFormat) {
        guard !isEnqueuingDownload, format != selectedFormat else { return }
        selectedFormat = format
        preferences.selectedFormat = format
        selectedQuality = preferences.quality(for: format)
        destinationDirectory = preferences.destinationDirectory(for: format)
    }

    func selectQuality(_ quality: DownloadQuality) {
        guard !isEnqueuingDownload, quality != selectedQuality else { return }
        selectedQuality = quality
        preferences.setQuality(quality, for: selectedFormat)
    }

    func chooseDestinationDirectory() {
        guard !isEnqueuingDownload else { return }

        let panel = NSOpenPanel()
        panel.title = "Choose a download folder"
        panel.prompt = "Choose"
        panel.message = "Vidindir will remember this folder for \(selectedFormat.displayName) downloads."
        panel.directoryURL = destinationDirectory
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false

        panel.begin { [weak self] response in
            guard response == .OK, let directory = panel.url else { return }
            Task { @MainActor [weak self] in
                self?.setDestinationDirectory(directory)
            }
        }
    }

    var downloadBlocker: String? {
        if isCheckingEngineUpdates { return "The download engine is checking for updates. Try again when it finishes." }
        if isInstallingTools || !engineStatus.isReady { return "Prepare the download engine before starting a download." }
        if isEnqueuingDownload { return "Another request is being added to the queue. Try again in a moment." }
        if downloadCoordinator == nil && phase.isBusy { return "Wait for the current download to finish." }
        var isDirectory: ObjCBool = false
        if !FileManager.default.fileExists(atPath: destinationDirectory.path, isDirectory: &isDirectory)
            || !isDirectory.boolValue || !FileManager.default.isWritableFile(atPath: destinationDirectory.path) {
            return "Choose a writable download folder and try again."
        }
        return nil
    }

    func startDownload(item: MediaItem? = nil) async throws {
        if let downloadBlocker { throw DownloadSubmissionError(message: downloadBlocker) }
        let request = try DownloadRequest(
            urlString: item?.sourceURL.absoluteString ?? linkText,
            format: selectedFormat,
            quality: selectedQuality,
            destinationDirectory: destinationDirectory
        )
        try request.validateForDownload()

        _ = try? preferences.remember(
            format: selectedFormat,
            destinationDirectory: destinationDirectory
        )

        if let downloadCoordinator {
            isEnqueuingDownload = true
            defer { isEnqueuingDownload = false }
            try await downloadCoordinator.enqueue(request, mediaItemID: item?.id)
            return
        }

        runningFormat = request.format
        linkText = request.sourceURL.absoluteString
        isDownloadOperationActive = true
        phase = .preparing
        metrics = .empty
        currentTitle = request.sourceURL.host ?? "Media"
        currentOutputURL = nil
        processLog = ""
        let backend = downloadBackend
        downloadTask = Task { [weak self, backend] in
            do {
                _ = try await backend.download(request) { [weak self] event in
                    Task { @MainActor [weak self] in
                        self?.handleDownloadEvent(event)
                    }
                }
            } catch is CancellationError {
                guard let self else { return }
                if self.phase.isBusy {
                    self.handleDownloadEvent(.cancelled)
                }
            } catch {
                guard let self else { return }
                if self.phase.isBusy {
                    self.finishFailure(error.localizedDescription)
                }
            }
            guard let self else { return }
            self.downloadTask = nil
            self.isDownloadOperationActive = false
        }
    }

    func cancelDownload() {
        guard phase.isBusy else { return }
        if let downloadCoordinator, let currentDownloadJobID {
            Task { await downloadCoordinator.cancel(currentDownloadJobID) }
            phase = .cancelled
            return
        }
        downloadBackend.cancelCurrentDownload()
        downloadTask?.cancel()
        phase = .cancelled
    }

    func retryDownload(_ id: DownloadJobID) {
        guard let downloadCoordinator else { return }
        Task { [weak self, downloadCoordinator] in
            do {
                _ = try await downloadCoordinator.retry(id)
            } catch {
                self?.alert = AppAlert(
                    title: "Could not retry the download",
                    message: error.localizedDescription
                )
            }
        }
    }

    func startDownloads(_ items: [MediaItem], skipMatchingFiles: Bool = false) async throws -> DownloadBatchEnqueueResult {
        if let downloadBlocker { throw DownloadSubmissionError(message: downloadBlocker) }
        guard let downloadCoordinator else {
            throw DownloadSubmissionError(message: "The download queue is unavailable.")
        }

        _ = try? preferences.remember(
            format: selectedFormat,
            destinationDirectory: destinationDirectory
        )
        let entries = items.map { item in
            DownloadBatchEntry(
                request: DownloadRequest(
                    sourceURL: item.sourceURL,
                    format: selectedFormat,
                    quality: selectedQuality,
                    destinationDirectory: destinationDirectory
                ),
                mediaItemID: item.id
            )
        }

        isEnqueuingDownload = true
        defer { isEnqueuingDownload = false }
        return await downloadCoordinator.enqueueBatch(entries, skipMatchingFiles: skipMatchingFiles)
    }

    func retryFailedDownload() {
        if let failedJobID {
            retryDownload(failedJobID)
        } else {
            Task {
                do { try await startDownload() }
                catch { alert = AppAlert(title: "Could not start download", message: error.localizedDescription) }
            }
        }
    }

    func resetForNewDownload() {
        guard !phase.isBusy else { return }
        phase = .idle
        metrics = .empty
        currentTitle = ""
        currentOutputURL = nil
        processLog = ""
        linkText = ""
    }

    func validateCurrentDownload() {
        guard phase == .completed else { return }
        guard let url = currentOutputURL, LocalAssetVerifier.isPresent(url) else {
            resetForNewDownload()
            return
        }
    }

    func revealCurrentDownload() {
        validateCurrentDownload()
        guard let currentOutputURL else {
            alert = AppAlert(title: "File missing", message: "Download a new copy from History.")
            return
        }
        revealURL(currentOutputURL)
    }

    func copyProcessLog() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(processLog, forType: .string)
    }

    func acceptResponsibleUse() {
        defaults.set(true, forKey: Self.responsibleUseKey)
        showsResponsibleUse = false
    }

    func prepareEngine() {
        guard !phase.isBusy,
              !downloadBackend.isDownloading,
              !isEnqueuingDownload,
              !hasPendingDownloads,
              !isInstallingTools,
              !isCheckingEngineUpdates else { return }
        guard engineManager.canPrepareAutomatically else {
            openEngineSetupGuide()
            return
        }

        isInstallingTools = true
        toolInstallStatus = engineStatus.recoveryKind == .installMissingComponents
            ? "Homebrew is downloading the required packages…"
            : "Checking the download engine…"
        processLog = ""
        let operationID = UUID()
        installOperationID = operationID
        let manager = engineManager
        installTask = Task { [weak self, manager] in
            do {
                try await manager.prepare { [weak self] line in
                    Task { @MainActor [weak self] in
                        guard let self,
                              self.installOperationID == operationID,
                              self.isInstallingTools else { return }
                        self.appendLog(line)
                        self.toolInstallStatus = Self.friendlyInstallStatus(for: line)
                    }
                }
                guard let self,
                      self.installOperationID == operationID else { return }
                self.refreshEngineStatus()
                if self.engineStatus.isReady {
                    self.toolInstallStatus = "Tools are ready."
                } else {
                    throw DownloadEngineError.componentsStillMissing
                }
            } catch is CancellationError {
                guard let self,
                      self.installOperationID == operationID else { return }
                self.toolInstallStatus = "Tool setup was cancelled."
            } catch {
                guard let self,
                      self.installOperationID == operationID else { return }
                self.refreshEngineStatus()
                if let engineError = error as? DownloadEngineError {
                    switch engineError {
                    case .manualRepairRequired, .automaticRepairFailed:
                        self.requiresManualEngineRepair = true
                    case .componentsStillMissing, .operationInProgress:
                        break
                    }
                }
                self.alert = AppAlert(
                    title: "Tool setup failed",
                    message: error.localizedDescription
                )
                self.toolInstallStatus = "Setup did not finish."
            }
            guard let self,
                  self.installOperationID == operationID else { return }
            self.installOperationID = nil
            self.isInstallingTools = false
            self.installTask = nil
        }
    }

    /// Runs the same updater used by the background schedule, bypassing its
    /// daily cadence when explicitly requested by the user.
    func updateEngineNow() {
        checkForEngineUpdates(force: true)
    }

    func openEngineSetupGuide() {
        guard let url = engineManager.setupGuideURL else { return }
        NSWorkspace.shared.open(url)
    }

    private func startDownloadCoordinator() {
        guard coordinatorEventsTask == nil,
              let downloadCoordinator else { return }
        coordinatorEventsTask = Task { @MainActor [weak self, downloadCoordinator] in
            let events = await downloadCoordinator.events()
            await downloadCoordinator.start()
            for await event in events {
                guard !Task.isCancelled else { return }
                self?.handleCoordinatorEvent(event)
            }
        }
    }

    private func handleCoordinatorEvent(_ event: DownloadCoordinatorEvent) {
        switch event {
        case .idle:
            hasPendingDownloads = false

        case .queued:
            if currentDownloadJobID == nil {
                resetForNewDownload()
            }
            hasPendingDownloads = true
            downloadActivityRevision &+= 1

        case .started(let jobID, let request):
            failedJobID = nil
            runningFormat = request.format
            currentDownloadJobID = jobID
            hasPendingDownloads = true
            isDownloadOperationActive = true
            phase = .preparing
            metrics = .empty
            currentTitle = request.sourceURL.host ?? "Media"
            currentOutputURL = nil
            processLog = ""
            downloadActivityRevision &+= 1

        case .backend(let jobID, let backendEvent):
            guard currentDownloadJobID == jobID else { return }
            handleDownloadEvent(backendEvent)

        case .completed(let jobID, let record):
            guard currentDownloadJobID == jobID else { return }
            handleDownloadEvent(.completed(record))
            currentDownloadJobID = nil
            isDownloadOperationActive = false
            downloadActivityRevision &+= 1

        case .failed(let jobID, let message):
            guard currentDownloadJobID == jobID || currentDownloadJobID == nil else { return }
            failedJobID = jobID
            finishFailure(message)
            if currentDownloadJobID == jobID {
                currentDownloadJobID = nil
                isDownloadOperationActive = false
            }
            downloadActivityRevision &+= 1

        case .cancelled(let jobID):
            if currentDownloadJobID == jobID {
                handleDownloadEvent(.cancelled)
                currentDownloadJobID = nil
                isDownloadOperationActive = false
            }
            downloadActivityRevision &+= 1

        case .queueUnavailable(let message):
            hasPendingDownloads = false
            alert = AppAlert(
                title: "Download queue is unavailable",
                message: message
            )
        }
    }

    private func startEngineUpdateScheduler() {
        guard engineUpdateSchedulerTask == nil else { return }
        let schedule = engineUpdateSchedule
        engineUpdateSchedulerTask = Task { @MainActor [weak self] in
            defer {
                self?.engineUpdateSchedulerTask = nil
            }
            while !Task.isCancelled {
                guard self != nil else { return }
                self?.checkForEngineUpdates(force: false)

                do {
                    // The persistent policy performs real Homebrew work at
                    // most daily. Hourly wakeups also cover apps left open for
                    // several days and retry transient failures after six hours.
                    try await schedule.sleep(schedule.interval)
                } catch {
                    return
                }
            }
        }
    }

    private func checkForEngineUpdates(force: Bool) {
        guard engineUpdateTask == nil,
              !phase.isBusy,
              !downloadBackend.isDownloading,
              !isEnqueuingDownload,
              !hasPendingDownloads,
              !isInstallingTools else { return }

        isCheckingEngineUpdates = true
        let manager = engineManager
        engineUpdateTask = Task { [weak self, manager] in
            let result = await manager.checkForUpdates(force: force)
            guard !Task.isCancelled, let self else { return }

            self.engineUpdateResult = result
            // Readiness can change even when the high-level result is a
            // failure (for example, cancellation after a package mutation
            // leaves a persisted health check pending). Always re-read the
            // manager after a completed check.
            self.refreshEngineStatus()
            self.isCheckingEngineUpdates = false
            self.engineUpdateTask = nil
        }
    }

    private func setDestinationDirectory(_ directory: URL) {
        do {
            try preferences.setDestinationDirectory(directory, for: selectedFormat)
            destinationDirectory = directory.standardizedFileURL
        } catch {
            alert = AppAlert(title: "Could not remember this folder", message: error.localizedDescription)
        }
    }

    private func handleDownloadEvent(_ event: DownloadBackendEvent) {
        switch event {
        case .started:
            phase = .preparing

        case .progress(let progress):
            phase = .downloading
            metrics = DownloadMetrics(
                fractionCompleted: progress.fractionCompleted,
                downloadedBytes: progress.downloadedBytes,
                totalBytes: progress.totalBytes,
                speedBytesPerSecond: progress.speedBytesPerSecond,
                etaSeconds: progress.etaSeconds
            )
            if let filename = progress.suggestedFilename, !filename.isEmpty {
                currentTitle = URL(fileURLWithPath: filename)
                    .deletingPathExtension()
                    .lastPathComponent
            }

        case .plannedArtifact(let url):
            currentTitle = url.deletingPathExtension().lastPathComponent

        case .postProcessing:
            phase = .postProcessing
            metrics.fractionCompleted = nil

        case .log(let line):
            appendLog(line)
            if line.hasPrefix("[Merger]") || line.hasPrefix("[ExtractAudio]") || line.hasPrefix("[VideoRemuxer]") {
                phase = .postProcessing
                metrics.fractionCompleted = nil
            }

        case .completed(var record):
            record.title = currentTitle
            currentOutputURL = record.outputFileURL
            currentTitle = record.outputFileURL?.lastPathComponent ?? currentTitle
            phase = .completed
            metrics.fractionCompleted = 1

        case .failed(let message):
            finishFailure(message)

        case .cancelled:
            if phase != .cancelled {
                phase = .cancelled
            }
        }
    }

    private func finishFailure(_ rawMessage: String) {
        let message = friendlyDownloadError(rawMessage)
        phase = .failed(message)
    }

    private func appendLog(_ line: String) {
        guard !line.isEmpty else { return }
        let combined = processLog.isEmpty ? line : processLog + "\n" + line
        processLog = String(combined.suffix(60_000))
    }

    private func revealURL(_ url: URL) {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
           !isDirectory.boolValue {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    private func friendlyDownloadError(_ message: String) -> String {
        let lowercased = message.lowercased()
        if lowercased.contains("unsupported url") {
            return "This link is not supported by the current yt-dlp version."
        }
        if lowercased.contains("private") || lowercased.contains("sign in") || lowercased.contains("login") {
            return "This content requires an account or is not publicly accessible."
        }
        if lowercased.contains("requested format is not available") {
            return "This source has no matching format. Try Best quality or a different format."
        }
        if lowercased.contains("video unavailable") || lowercased.contains("not available") {
            return "This media is unavailable or restricted in your region."
        }
        if lowercased.contains("no space left") {
            return "There is not enough free disk space in the selected destination."
        }
        if lowercased.contains("failed to resolve") || lowercased.contains("network") {
            return "Vidindir could not reach the media service. Check your internet connection and try again."
        }
        return "The download could not be completed. Open Process Details for more information."
    }

    private static func friendlyInstallStatus(for line: String) -> String {
        if line.contains("Downloading") { return "Downloading packages…" }
        if line.contains("Installing") { return "Installing packages…" }
        if line.contains("Pouring") { return "Finishing installation…" }
        return "Homebrew is working…"
    }
}

extension AppModel: AppUpdateActivityProviding {
    var shouldDeferAppUpdateInstallation: Bool {
        isDownloadOperationActive
            || downloadBackend.isDownloading
            || isInstallingTools
            || isCheckingEngineUpdates
    }

    var appUpdateActivityChanges: AnyPublisher<Void, Never> {
        Publishers.CombineLatest3(
            $isDownloadOperationActive,
            $isInstallingTools,
            $isCheckingEngineUpdates
        )
        .map { downloadActive, engineInstallActive, engineUpdateActive in
            downloadActive || engineInstallActive || engineUpdateActive
        }
        .removeDuplicates()
        .map { _ in () }
        .eraseToAnyPublisher()
    }
}

private struct DownloadSubmissionError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
