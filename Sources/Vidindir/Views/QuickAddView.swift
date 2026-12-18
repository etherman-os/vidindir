import SwiftUI
import VidindirDomain

struct QuickAddView: View {
    @ObservedObject var library: LibraryViewModel
    @ObservedObject var download: AppModel
    let initialLink: String
    let close: () -> Void
    @State private var linkText = ""
    @State private var metadataURL: URL?
    @State private var destination: SaveDestination = .inbox
    @State private var isWorking = false
    @State private var duplicateCandidates: [DuplicateCandidate] = []
    @State private var errorMessage: String?
    @State private var resolvedMetadata: ResolvedMediaMetadata?
    @State private var isResolvingMetadata = false
    @State private var metadataMessage: String?
    @FocusState private var linkIsFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Add Link").font(.title2.weight(.semibold))
            HStack(spacing: 10) {
                TextField("Paste one or more media links", text: $linkText, axis: .vertical)
                    .lineLimit(1...3)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.large)
                    .focused($linkIsFocused)
                    .accessibilityIdentifier("quickAdd.links")
                Button("Paste") {
                    if let value = NSPasteboard.general.string(forType: .string), !value.isEmpty {
                        linkText = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    } else {
                        errorMessage = "Copy a link first."
                    }
                    linkIsFocused = true
                }
            }

            if let message = validationMessage ?? errorMessage {
                Text(message).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            if parsedInput.isValid, parsedInput.isBatch || parsedInput.duplicateTokenCount > 0 {
                Text(batchSummary).foregroundStyle(.secondary)
            } else if !duplicateCandidates.isEmpty {
                duplicateNotice
            } else if metadataURL == singleURL, isResolvingMetadata || resolvedMetadata != nil || metadataMessage != nil {
                metadataPreview
            }

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
                GridRow {
                    Text("Save to").foregroundStyle(.secondary)
                    HStack {
                        Picker("Library", selection: $destination) {
                            Text("Review Later").tag(SaveDestination.inbox)
                            Text("All Media only").tag(SaveDestination.libraryOnly)
                            if !userCollections.isEmpty {
                                Divider()
                                ForEach(userCollections) { collection in
                                    Text(collection.name).tag(SaveDestination.collection(collection.id))
                                }
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 300, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                    }
                }
                if destination == .inbox {
                    GridRow {
                        Color.clear.frame(width: 0, height: 0)
                        Text("Also saved in All Media. Mark as Reviewed when you’re done.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Divider()
                GridRow {
                    Text("Format").foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        Picker("Format", selection: formatBinding) {
                            Text("Video · MP4").tag(DownloadFormat.mp4)
                            Text("Audio · MP3").tag(DownloadFormat.mp3)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                        if download.selectedFormat == .mp4 {
                            Picker("Quality", selection: qualityBinding) {
                                ForEach(DownloadQuality.allCases) { quality in
                                    Text(quality.displayName).tag(quality)
                                }
                            }
                            .labelsHidden()
                            .fixedSize()
                        }
                    }
                }
                GridRow {
                    Text("Folder").foregroundStyle(.secondary)
                    HStack {
                        Text((download.destinationDirectory.path as NSString).abbreviatingWithTildeInPath)
                            .lineLimit(1).truncationMode(.middle)
                            .help(download.destinationDirectory.path)
                        Spacer()
                        Button("Change…", action: download.chooseDestinationDirectory)
                    }
                }
            }
            if let blocker = download.downloadBlocker, !isWorking {
                HStack {
                    Text(blocker).font(.callout).foregroundStyle(.secondary)
                    if download.shouldShowToolSetup {
                        SettingsLink { Text("Settings…") }
                    }
                }
            }
            Divider()
            HStack {
                Button("Cancel", role: .cancel) { close() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if isWorking { ProgressView().controlSize(.small) }
                Button(parsedInput.isBatch ? "Save Links Only" : "Save Link Only") {
                    submit(downloadNow: false)
                }
                .disabled(!parsedInput.isValid)
                .accessibilityIdentifier("quickAdd.save")
                Button(downloadTitle) { submit(downloadNow: true) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(!canDownload)
                    .accessibilityIdentifier("quickAdd.download")
            }
        }
        .disabled(isWorking)
        .interactiveDismissDisabled(isWorking)
        .padding(24)
        .frame(width: 540)
        .onAppear {
            if let collection = library.currentCollection {
                destination = .collection(collection.id)
            } else if library.destination == .library {
                destination = .libraryOnly
            }
            if linkText.isEmpty { linkText = initialLink }
            DispatchQueue.main.async { linkIsFocused = true }
        }
        .onChange(of: initialLink) {
            if !initialLink.isEmpty, !isWorking { linkText = initialLink }
        }
        .onKeyPress(.return, phases: .down) { key in
            guard key.modifiers == .command else { return .ignored }
            submit(downloadNow: true)
            return .handled
        }
        .task(id: linkText) { await resolveCurrentLink() }
    }

    private var batchSummary: String {
        let count = parsedInput.urls.count
        let duplicates = parsedInput.duplicateTokenCount
        let summary = count == 1 ? "1 link" : "\(count) links"
        return duplicates == 0 ? summary : "\(summary) · \(duplicates) repeated and skipped"
    }

    private var canDownload: Bool {
        parsedInput.isValid && download.downloadBlocker == nil && !isWorking
    }

    private var downloadTitle: String {
        let format = download.selectedFormat.displayName
        return parsedInput.isBatch ? "Download \(parsedInput.urls.count) × \(format)" : "Download \(format)"
    }

    private var duplicateNotice: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Link already saved")
                    .font(.subheadline.weight(.medium))

                Spacer()
                Button("Open Existing") {
                    if let first = duplicateCandidates.first {
                        library.searchText = ""
                        library.destination = .library
                        library.selectedMediaItemID = first.mediaItem.id
                    }
                    close()
                }
                .buttonStyle(.borderless)
                Button("Save Another Copy") { submit(downloadNow: false, allowDuplicate: true) }
                    .buttonStyle(.borderless)
            }
            if let first = duplicateCandidates.first {
                Text(first.mediaItem.displayTitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 2)
    }

    private var metadataPreview: some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.secondary.opacity(0.08))
                if let thumbnailURL = resolvedMetadata?.thumbnailURL {
                    AsyncImage(url: thumbnailURL) { phase in
                        if case .success(let image) = phase {
                            image.resizable().scaledToFill()
                        } else {
                            Image(systemName: "play.rectangle")
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if isResolvingMetadata {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "play.rectangle")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 96, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                if let metadata = resolvedMetadata {
                    Text(metadata.title ?? "Video details unavailable")
                        .font(.subheadline.weight(.medium))
                        .lineLimit(2)
                    HStack(spacing: 5) {
                        if let creator = metadata.creator { Text(creator) }
                        if let duration = LibraryBrowserView.duration(metadata.durationSeconds) {
                            if metadata.creator != nil { Text("·") }
                            Text(duration).monospacedDigit()
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                } else if isResolvingMetadata {
                    Text("Loading preview…")
                        .font(.subheadline.weight(.medium))
                    Text("You can download or save the link now.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if let metadataMessage {
                    Text("Video details unavailable")
                        .font(.subheadline.weight(.medium))
                    Text(metadataMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer()
        }
    }

    private var userCollections: [Collection] {
        library.collections.filter { $0.kind == .user }
    }

    private var parsedInput: QuickAddInput {
        QuickAddInput.parse(linkText)
    }

    private var singleURL: URL? {
        guard parsedInput.isValid, parsedInput.urls.count == 1 else { return nil }
        return parsedInput.urls[0]
    }

    private var validationMessage: String? {
        guard !linkText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              parsedInput.invalidTokenCount > 0 else { return nil }
        return "Paste complete http(s) links separated by spaces or new lines."
    }

    private var formatBinding: Binding<DownloadFormat> {
        Binding(
            get: { download.selectedFormat },
            set: { download.selectFormat($0) }
        )
    }

    private var qualityBinding: Binding<DownloadQuality> {
        Binding(
            get: { download.selectedQuality },
            set: { download.selectQuality($0) }
        )
    }

    private func submit(downloadNow: Bool, allowDuplicate: Bool = false) {
        guard parsedInput.isValid, !isWorking, !downloadNow || canDownload else { return }
        if parsedInput.isBatch {
            submitBatch(downloadNow: downloadNow)
            return
        }
        guard let url = singleURL else { return }
        let metadata = metadataURL == url ? resolvedMetadata : nil
        isWorking = true
        errorMessage = nil
        Task {
            defer { isWorking = false }
            do {
                if downloadNow {
                    let item = try await library.itemForDownload(url, destination: destination, metadata: metadata)
                    do {
                        try await download.startDownload(item: item)
                    } catch {
                        errorMessage = "The link is in your library. Download could not start. \(error.localizedDescription)"
                        return
                    }
                    library.showDownloadQueue()
                } else {
                    let result = try await library.addLink(
                        url, destination: destination, allowDuplicate: allowDuplicate, metadata: metadata
                    )
                    if case .duplicate(let candidates) = result {
                        duplicateCandidates = candidates
                        return
                    }
                    library.showSavedLinks(in: destination)
                }
                close()
            } catch {
                errorMessage = "Vidindir could not save this link. Check the address and try again."
            }
        }
    }

    private func submitBatch(downloadNow: Bool) {
        let urls = parsedInput.urls
        let selectedDestination = destination
        isWorking = true
        errorMessage = nil
        duplicateCandidates = []

        Task {
            let result = await library.addLinks(urls, destination: selectedDestination)
            defer { isWorking = false }

            if downloadNow {
                guard !result.downloadItems.isEmpty else {
                    errorMessage = "No links could be saved or queued."
                    return
                }
                do {
                    let queue = try await download.startDownloads(result.downloadItems)
                    let summary = queue.summary(unsavedCount: result.failedURLs.count)
                    if queue.queuedJobIDs.isEmpty, !queue.failures.isEmpty {
                        errorMessage = summary?.message
                        return
                    }
                    if !queue.queuedJobIDs.isEmpty { library.showDownloadQueue() }
                    library.alert = summary
                } catch {
                    errorMessage = "Downloads could not start. \(error.localizedDescription)"
                    return
                }
            } else {
                library.showSavedLinks(in: selectedDestination)
                library.alert = batchSaveAlert(result)
            }
            close()
        }
    }

    private func batchSaveAlert(_ result: BatchAddResult) -> AppAlert? {
        let addedCount = result.addedItems.count
        let failedCount = result.failedURLs.count

        guard result.duplicateCount > 0 || failedCount > 0 else { return nil }
        var details: [String] = []
        if result.duplicateCount > 0 {
            details.append("\(result.duplicateCount) already in your library")
        }
        if failedCount > 0 {
            details.append("\(failedCount) could not be saved")
        }
        return AppAlert(
            title: addedCount == 0
                ? "No New Links Added"
                : "Added \(addedCount) Link\(addedCount == 1 ? "" : "s")",
            message: details.joined(separator: ". ") + "."
        )
    }

    private func resolveCurrentLink() async {
        metadataURL = singleURL
        resolvedMetadata = nil
        metadataMessage = nil
        isResolvingMetadata = false
        duplicateCandidates = []
        errorMessage = nil
        guard let url = singleURL else { return }
        do {
            try await Task.sleep(for: .milliseconds(350))
            try Task.checkCancellation()
            isResolvingMetadata = true
            let metadata = try await library.resolveMetadata(for: url)
            try Task.checkCancellation()
            guard url == singleURL else { return }
            resolvedMetadata = metadata
            isResolvingMetadata = false
        } catch {
            guard !Task.isCancelled, url == singleURL else { return }
            isResolvingMetadata = false
            metadataMessage = "You can still save the link or try a download."
        }
    }
}
