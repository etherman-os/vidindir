import SwiftUI
import VidindirDomain

struct LibraryBrowserView: View {
    @ObservedObject var library: LibraryViewModel
    let displayMode: LibraryDisplayMode
    let startDownload: (LibraryItemSummary) -> Void
    let startCollectionDownload: ([LibraryItemSummary]) -> Void
    @State private var pendingDelete: LibraryItemSummary?
    @State private var pendingRename: LibraryItemSummary?
    @State private var renameText = ""
    @State private var pendingCollectionItems: [LibraryItemSummary] = []
    @State private var isPreparingCollectionDownload = false
    @State private var showsCollectionDownloadConfirmation = false
    @FocusState private var focusedMediaID: MediaItemID?

    var body: some View {
        VStack(spacing: 0) {
            if library.currentCollection != nil {
                collectionActions
            } else if library.destination == .inbox, !library.items.isEmpty {
                HStack(spacing: 12) {
                    Text("Reviewed links stay in All Media.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button("Mark as Reviewed") {
                        if let item = library.selectedItem { library.removeFromInbox(item) }
                    }
                    .disabled(library.selectedItem == nil)
                    .help("Remove the selected link from Review Later and keep it in All Media.")
                    .accessibilityIdentifier("library.review")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                Divider()
            }
            Group {
                if library.items.isEmpty, !library.isLoading {
                    emptyState
                } else {
                    switch displayMode {
                    case .grid:
                        grid
                    case .list:
                        GeometryReader { area in
                            if area.size.width < 740 {
                                compactList
                            } else {
                                table
                            }
                        }
                    case .compact:
                        compactList
                    }
                }
            }
            if library.canLoadMore {
                Button {
                    library.loadMore()
                } label: {
                    if library.isLoadingMore {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("Load More")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(library.isLoadingMore)
                .padding(.vertical, 10)
            }
        }
        .overlay {
            if library.isLoading, library.items.isEmpty {
                ProgressView("Loading library…")
                    .controlSize(.small)
            }
        }
        .alert(
            "Delete from Library?",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            presenting: pendingDelete
        ) { item in
            Button("Cancel", role: .cancel) {}
            Button("Delete from Library", role: .destructive) {
                library.deleteFromLibrary(item)
                pendingDelete = nil
            }
        } message: { _ in
            Text("This removes the link from All Media and every collection. Downloaded files stay on your Mac.")
        }
        .alert(
            "Rename Media",
            isPresented: Binding(
                get: { pendingRename != nil },
                set: { if !$0 { pendingRename = nil } }
            )
        ) {
            TextField("Media name", text: $renameText)
            Button("Cancel", role: .cancel) { pendingRename = nil }
            Button("Save") {
                if let item = pendingRename {
                    library.rename(item, to: renameText)
                }
                pendingRename = nil
            }
            .disabled(renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } message: {
            Text("Use a name that will make this item easy to find later.")
        }
        .alert(
            "Download Entire Collection?",
            isPresented: $showsCollectionDownloadConfirmation
        ) {
            Button("Cancel", role: .cancel) {
                pendingCollectionItems = []
            }
            Button("Queue \(pendingCollectionItems.count) Downloads") {
                let items = pendingCollectionItems
                pendingCollectionItems = []
                startCollectionDownload(items)
            }
        } message: {
            Text("Files already in the chosen folder with the same format and quality will be skipped.")
        }
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 176, maximum: 260), spacing: 14)],
                alignment: .leading,
                spacing: 18
            ) {
                ForEach(library.items) { item in
                    MediaGridCell(
                        item: item,
                        isSelected: library.selectedMediaItemID == item.id,
                        select: {
                            library.selectedMediaItemID = item.id
                            focusedMediaID = item.id
                        }
                    )
                    .focusable()
                    .focused($focusedMediaID, equals: item.id)
                    .onKeyPress(.space) {
                        guard item.localAssetStatus == .available else { return .ignored }
                        library.presentQuickLook(item)
                        return .handled
                    }
                    .contextMenu { itemMenu(item) }
                    .draggable(item.mediaItem.sourceURL.absoluteString)
                }
            }
            .padding(16)
        }
    }

    private var table: some View {
        Table(library.items, selection: $library.selectedMediaItemID) {
            TableColumn("Title") { item in
                HStack(spacing: 10) {
                    MediaThumbnail(item: item, compact: true)
                        .frame(width: 64, height: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.mediaItem.displayTitle)
                            .fontWeight(.medium)
                            .lineLimit(1)
                        Text(item.mediaItem.sourceURL.host ?? "Media link")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .contextMenu { itemMenu(item) }
            }
            .width(min: 210, ideal: 295)

            TableColumn("Creator") { item in
                Text(item.mediaItem.creator ?? "—")
                    .foregroundStyle(item.mediaItem.creator == nil ? .secondary : .primary)
            }
            .width(min: 90, ideal: 120)

            TableColumn("Duration") { item in
                Text(Self.duration(item.mediaItem.durationSeconds) ?? "—")
                    .monospacedDigit()
                    .foregroundStyle(item.mediaItem.durationSeconds == nil ? .secondary : .primary)
            }
            .width(75)

            TableColumn("Local Status") { item in
                LocalStatusLabel(item: item)
            }
            .width(min: 105, ideal: 130)

            TableColumn("Added") { item in
                Text(item.mediaItem.version.createdAt, format: .dateTime.month(.abbreviated).day().year())
                    .foregroundStyle(.secondary)
            }
            .width(min: 106, ideal: 110)
        }
    }

    private var compactList: some View {
        List(library.items, selection: $library.selectedMediaItemID) { item in
            HStack(spacing: 14) {
                MediaThumbnail(item: item, compact: true)
                    .frame(width: 88, height: 50)
                VStack(alignment: .leading, spacing: 5) {
                    Text(item.mediaItem.displayTitle)
                        .font(.body.weight(.medium))
                        .lineLimit(2)
                        .help(item.mediaItem.displayTitle)
                    HStack(spacing: 6) {
                        if item.isFavorite { Image(systemName: "star.fill").accessibilityLabel("Favorite") }
                        Text(item.mediaItem.creator ?? item.mediaItem.sourceURL.host ?? "Media")
                            .lineLimit(1)
                        if let duration = Self.duration(item.mediaItem.durationSeconds) {
                            Text("·")
                            Text(duration).monospacedDigit()
                        }
                        if item.localAssetStatus == .missing {
                            Text("·")
                            Text("File missing").fixedSize()
                        }
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if item.hasActiveDownload {
                    Text(item.latestDownloadState?.displayName ?? "Queued")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else if item.localAssetStatus == .available {
                    Button("Show in Finder") { library.revealLocalFile(item) }
                        .buttonStyle(.borderless)
                } else {
                    Button("Download") { startDownload(item) }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("library.download")
                }
            }
            .padding(.vertical, 7)
            .contentShape(Rectangle())
            .tag(item.id)
            .contextMenu { itemMenu(item) }
            .draggable(item.mediaItem.sourceURL.absoluteString)
        }
        .listStyle(.inset)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label(emptyTitle, systemImage: emptySymbol)
        } description: {
            Text(emptyDescription)
        } actions: {
            if library.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button("Add Link") { library.presentQuickAdd() }
                    .buttonStyle(.borderedProminent)
                    .tint(VidindirTheme.accent)
            } else {
                Button("Clear Search") { library.searchText = "" }
            }
        }
    }

    @ViewBuilder
    private func itemMenu(_ item: LibraryItemSummary) -> some View {
        if library.destination == .inbox {
            Button("Mark as Reviewed") { library.removeFromInbox(item) }
            Divider()
        }
        Button("Download on This Mac") { startDownload(item) }
        if item.localAssetStatus == .available {
            Button("Quick Look") { library.presentQuickLook(item) }
            Button("Reveal in Finder") { library.revealLocalFile(item) }
        }
        Divider()
        Button("Open Source") { library.openSource(item) }
        Button("Copy URL") { library.copySourceURL(item) }
        Button("Rename…") {
            renameText = item.mediaItem.title ?? ""
            pendingRename = item
        }
        Button("Fetch Details") { library.refreshMetadata(item) }
            .disabled(library.isResolvingMetadata(for: item))
        Button(item.isFavorite ? "Remove from Favorites" : "Add to Favorites") {
            library.setFavorite(item, value: !item.isFavorite)
        }
        if !library.collections.filter({ $0.kind == .user }).isEmpty {
            Menu("Collections") {
                ForEach(library.collections.filter { $0.kind == .user }) { collection in
                    let isMember = item.collectionIDs.contains(collection.id)
                    Button {
                        library.setCollectionMembership(
                            item: item,
                            collectionID: collection.id,
                            value: !isMember
                        )
                    } label: {
                        Label(collection.name, systemImage: isMember ? "checkmark" : "folder")
                    }
                }
            }
        }
        Divider()
        Button("Delete from Library", role: .destructive) { pendingDelete = item }
    }

    private var emptyTitle: String {
        if !library.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "No results for “\(library.searchText)”"
        }
        return switch library.destination {
        case .inbox: "Nothing left to review"
        case .library: "No saved links"
        case .favorites: "No favorites yet"
        case .collection: "No media in this collection"
        default: "Nothing here yet"
        }
    }

    private var emptyDescription: String {
        if !library.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Try a different title, creator, URL, or collection name."
        }
        return switch library.destination {
        case .inbox: "Your saved links are in All Media."
        case .library: "Press ⌘L to add a link."
        case .favorites: "Choose Add to Favorites from a link’s menu."
        case .collection: "Add a link here or use an item's Collections menu."
        default: "Saved media will appear here."
        }
    }

    private var emptySymbol: String {
        if !library.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "magnifyingglass"
        }
        return library.destination.systemImage
    }

    private var collectionActions: some View {
        HStack {
            Spacer()
            Button {
                prepareCollectionDownload()
            } label: {
                if isPreparingCollectionDownload {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Label("Download Collection", systemImage: "arrow.down.circle")
                }
            }
            .buttonStyle(.borderless)
            .disabled(isPreparingCollectionDownload)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func prepareCollectionDownload() {
        guard !isPreparingCollectionDownload else { return }
        isPreparingCollectionDownload = true
        Task { @MainActor in
            defer { isPreparingCollectionDownload = false }
            do {
                let items = try await library.allItemsInCurrentCollection()
                guard !items.isEmpty else {
                    library.alert = AppAlert(
                        title: "Collection is empty",
                        message: "Add at least one media link before downloading this collection."
                    )
                    return
                }
                pendingCollectionItems = items
                showsCollectionDownloadConfirmation = true
            } catch is CancellationError {
                return
            } catch {
                library.alert = AppAlert(
                    title: "Could not prepare the collection",
                    message: error.localizedDescription
                )
            }
        }
    }

    static func duration(_ seconds: Double?) -> String? {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return nil }
        let total = Int(seconds.rounded())
        let hours = total / 3_600
        let minutes = (total % 3_600) / 60
        let remaining = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, remaining)
        }
        return String(format: "%d:%02d", minutes, remaining)
    }
}

struct MediaThumbnail: View {
    let item: LibraryItemSummary
    var compact = false

    var body: some View {
        ZStack {
            Rectangle()
                .fill(Color.secondary.opacity(0.09))
            if let thumbnailURL = item.mediaItem.thumbnailURL {
                AsyncImage(url: thumbnailURL) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    case .failure:
                        placeholder
                    case .empty:
                        ProgressView().controlSize(.small)
                    @unknown default:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: compact ? 5 : 7, style: .continuous))
    }

    private var placeholder: some View {
        Image(systemName: item.mediaItem.sourceType == .youtube ? "play.rectangle" : "film")
            .font(compact ? .body : .largeTitle)
            .foregroundStyle(.secondary)
    }
}

private struct MediaGridCell: View {
    let item: LibraryItemSummary
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 7) {
                ZStack(alignment: .bottomTrailing) {
                    MediaThumbnail(item: item)
                    if let duration = LibraryBrowserView.duration(item.mediaItem.durationSeconds) {
                        Text(duration)
                            .font(.caption2.monospacedDigit().weight(.medium))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .foregroundStyle(.white)
                            .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 3))
                            .padding(6)
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(
                            isSelected ? VidindirTheme.accent.opacity(0.8) : Color.clear,
                            lineWidth: 1.5
                        )
                }

                Text(item.mediaItem.displayTitle)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                HStack(spacing: 5) {
                    Text(item.mediaItem.creator ?? item.mediaItem.sourceType.displayName)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if item.isFavorite {
                        Image(systemName: "star.fill")
                    }
                    LocalStatusLabel(item: item, iconOnly: true)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private extension LibraryItemSummary {
    var hasActiveDownload: Bool {
        guard let latestDownloadState else { return false }
        return [DownloadJobState.created, .resolving, .ready, .queued, .downloading, .postProcessing]
            .contains(latestDownloadState)
    }
}

struct LocalStatusLabel: View {
    let item: LibraryItemSummary
    var iconOnly = false

    var body: some View {
        if item.hasActiveDownload, let state = item.latestDownloadState {
            styledLabel(title: state.displayName, systemImage: "arrow.down.circle", color: .secondary)
        } else if let status = item.localAssetStatus {
            styledLabel(
                title: title(status),
                systemImage: symbol(status),
                color: color(status)
            )
        } else if let state = item.latestDownloadState,
                  state != .completed {
            styledLabel(
                title: state.displayName,
                systemImage: "arrow.down.circle",
                color: .secondary
            )
        } else {
            styledLabel(
                title: "Link only",
                systemImage: "link",
                color: .secondary
            )
        }
    }

    @ViewBuilder
    private func styledLabel(title: String, systemImage: String, color: Color) -> some View {
        if iconOnly {
            Label(title, systemImage: systemImage)
                .labelStyle(.iconOnly)
                .foregroundStyle(color)
                .help(title)
        } else {
            Label(title, systemImage: systemImage)
                .labelStyle(.titleAndIcon)
                .foregroundStyle(color)
                .help(title)
        }
    }

    private func title(_ status: LocalAssetStatus) -> String {
        switch status {
        case .available: "On this Mac"
        case .missing: "File missing"
        case .removed: "Local file removed"
        default: "Checking file"
        }
    }

    private func symbol(_ status: LocalAssetStatus) -> String {
        switch status {
        case .available: "checkmark.circle.fill"
        case .missing: "questionmark.circle"
        case .removed: "minus.circle"
        default: "clock"
        }
    }

    private func color(_ status: LocalAssetStatus) -> Color {
        status == .available ? VidindirTheme.success : .secondary
    }
}

extension DownloadJobState {
    var displayName: String {
        switch self {
        case .created: "Created"
        case .resolving: "Resolving"
        case .ready: "Ready"
        case .queued: "Queued"
        case .downloading: "Downloading"
        case .postProcessing: "Finishing"
        case .completed: "Completed"
        case .paused: "Paused"
        case .failed: "Failed"
        case .cancelled: "Cancelled"
        case .interrupted: "Interrupted"
        default: rawValue.capitalized
        }
    }
}
