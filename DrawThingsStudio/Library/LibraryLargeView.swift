import SwiftUI

/// The selected image, fitted to all the space over the folders and grid: the same
/// large view as the Project Browser's. It shows whatever the grid has selected, so
/// paging moves the grid's selection underneath and closing lands where you were.
struct LibraryLargeView: View {
    let store: LibraryStore
    /// The decoded picture, held by `LibraryView` so the detail panel's Extract Palette
    /// can use it too. Keyed by row so a load that finishes late can't show under
    /// another image.
    @Binding var loaded: LoadedImage?
    /// The grid's column count, so ↑ and ↓ match the grid underneath.
    let columns: Int
    let onClose: () -> Void

    struct LoadedImage { let id: Int64; let image: NSImage }

    @FocusState private var focused: Bool
    @State private var unreadableID: Int64?

    /// Past this the picture is scaled down: sharp at 6× zoom, without a huge
    /// bitmap for the odd panorama.
    private nonisolated static let maxPixel = 8192

    private struct LoadKey: Equatable { let id: Int64?; let online: Bool }

    var body: some View {
        // The kept copy opened from the detail panel may not be in the loaded grid.
        let index = store.items.firstIndex { $0.id == store.selectedID }
        let item = index.map { store.items[$0] }
            ?? store.detail.flatMap { $0.item.id == store.selectedID ? $0.item : nil }
        let online = item.map(store.isOnline) ?? false

        VStack(spacing: 0) {
            header(item: item, index: index)
            content(item: item, online: online)
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(DashboardDS.bg)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            store.moveSelection(.init(press.key), columns: columns)
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: LibraryView.reviewKeys)) { press in
            guard press.modifiers.isDisjoint(with: [.command, .control, .option]) else { return .ignored }
            return store.markSelection(key: press.characters) ? .handled : .ignored
        }
        .onAppear { focused = true }
        .task(id: LoadKey(id: item?.id, online: online)) {
            if let item { await load(item, online: online) }
        }
    }

    private func header(item: LibraryIndex.Item?, index: Int?) -> some View {
        HStack(spacing: 8) {
            Button(action: onClose) { Label("Grid", systemImage: "square.grid.2x2") }
                .buttonStyle(DashboardGhostButtonStyle())
                .fixedSize()
                .keyboardShortcut(.cancelAction)
                .help("Back to the grid (Esc)")
            if let item {
                Text((item.relativePath as NSString).lastPathComponent)
                    .font(TanqueDS.Font.mono(10.5))
                    .foregroundStyle(DashboardDS.muted2)
                    .lineLimit(1).truncationMode(.middle)
                    .help(item.relativePath)
                if item.flag != .none {
                    Label(item.flag == .rejected ? "Marked to delete" : "Marked to keep",
                          systemImage: item.flag == .rejected ? "xmark" : "checkmark")
                        .font(TanqueDS.Font.mono(10.5))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(item.flag == .rejected ? DashboardDS.red : DashboardDS.green, in: Capsule())
                        .fixedSize()
                }
                LibraryRatingBadge(rating: item.rating)
            }
            Spacer()
            pageButton("chevron.left", help: "Previous (←)", enabled: (index ?? 0) > 0, move: .left)
            if let index {
                Text(verbatim: "\((index + 1).formatted()) of \(store.total.formatted())")
                    .font(TanqueDS.Font.mono(10.5))
                    .foregroundStyle(DashboardDS.muted)
                    .monospacedDigit()
                    .fixedSize()
            }
            pageButton("chevron.right", help: "Next (→)",
                       enabled: index.map { $0 < store.items.count - 1 } ?? false, move: .right)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(DashboardDS.surf2)
        .overlay(alignment: .bottom) { Rectangle().fill(DashboardDS.border).frame(height: 1) }
    }

    @ViewBuilder private func content(item: LibraryIndex.Item?, online: Bool) -> some View {
        if let item {
            // The grid's thumbnail stands in until the full picture decodes.
            if let shown = (loaded?.id == item.id ? loaded?.image : nil) ?? store.thumbnails.cached(item.id) {
                VStack(spacing: 8) {
                    ZoomableImageView(image: shown, resetKey: item.id)
                        .help("Pinch to zoom, drag to pan once zoomed, double-click to reset.")
                    if !online {
                        note("This image's drive is offline, so this is only the small saved preview.")
                    } else if unreadableID == item.id {
                        note("Couldn't read the image file, so this is only the small saved preview.")
                    }
                }
            } else if unreadableID == item.id {
                VStack(spacing: 8) {
                    Image(systemName: "photo").font(.system(size: 28)).foregroundStyle(DashboardDS.muted)
                    note(online ? "Couldn't read this image file." : "This image's drive is offline and no preview was saved.")
                }
            } else {
                ProgressView().tint(DashboardDS.brass)
            }
        } else {
            ProgressView().tint(DashboardDS.brass)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(TanqueDS.Font.mono(10.5)).foregroundStyle(DashboardDS.orange)
    }

    private func pageButton(_ symbol: String, help: String, enabled: Bool, move: StyleGridNavigation.Move) -> some View {
        Button { store.moveSelection(move, columns: columns) } label: {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
        }
        .buttonStyle(.storyFlowHeaderIcon)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .help(help)
        .accessibilityLabel(help)
    }

    private func load(_ item: LibraryIndex.Item, online: Bool) async {
        guard loaded?.id != item.id else { return }
        unreadableID = nil
        // A held arrow key runs ahead of the decoder: wait a beat, and decode only
        // where it stops.
        try? await Task.sleep(for: .milliseconds(80))
        guard !Task.isCancelled else { return }
        if online, let url = store.fileURL(for: item) {
            let full = await Task.detached(priority: .userInitiated) {
                LibraryThumbnails.makeThumbnail(url, maxPixel: Self.maxPixel)
            }.value
            guard !Task.isCancelled else { return }
            if let full {
                loaded = LoadedImage(id: item.id, image: NSImage(cgImage: full, size: NSSize(width: full.width, height: full.height)))
                return
            }
        }
        // Brings the saved preview into memory, if there is one.
        _ = await store.thumbnails.load(id: item.id, source: nil)
        guard !Task.isCancelled else { return }
        unreadableID = item.id
    }
}

extension StyleGridNavigation.Move {
    /// For a handler limited to the four arrow keys.
    init(_ arrow: KeyEquivalent) {
        switch arrow {
        case .leftArrow: self = .left
        case .rightArrow: self = .right
        case .upArrow: self = .up
        default: self = .down
        }
    }
}
