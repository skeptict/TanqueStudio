import AppKit
import Observation
import SwiftData

// MARK: - Compare board: one comparison
//
// What the board shows and what you've done on it: the images, the layout, the selection,
// your picks and rejects, the shared zoom and the A / B side. It lives only while the board
// is open; closing it ends it (Docs/compare-board-spec.md).

/// One image on the board.
struct CompareItem: Identifiable {
    let id: UUID
    let url: URL
    let thumbnail: NSImage?
    /// The image's own metadata, when it has any. Send and More like this project it onto
    /// Generate's settings the way Send All does.
    let metadata: PNGMetadata?
    /// The settings it was made with, as the layout compares them.
    let state: RecipeState
    let prompt: String
    /// Set for an image in Generate's gallery: Delete rejected removes it there.
    let galleryID: UUID?
    /// What tells this image apart that its settings don't: its style, or its source image.
    let tag: CompareTag?

    var entry: CompareEntry { CompareEntry(id: id, state: state, prompt: prompt, tag: tag) }

    /// The settings every image is projected against, so they compare fairly whatever
    /// Generate happens to hold.
    static let neutral = RecipeState(config: DrawThingsGenerationConfig(), randomizeSeed: false)

    init(id: UUID, url: URL, thumbnail: NSImage?, metadata: PNGMetadata?, galleryID: UUID?,
         tag: CompareTag? = nil) {
        self.id = id
        self.url = url
        self.thumbnail = thumbnail
        self.metadata = metadata
        self.galleryID = galleryID
        self.tag = tag
        if let metadata {
            state = RecipeState.fromImage(metadata, current: Self.neutral)
            prompt = metadata.prompt ?? ""
        } else {
            state = Self.neutral
            prompt = ""
        }
    }

    /// An image from Generate's gallery.
    init(gallery image: TSImage, tag: CompareTag? = nil) {
        let url = URL(fileURLWithPath: image.filePath)
        let meta: PNGMetadata?
        if let json = image.configJSON, let decoded = ImageStorageManager.decodeConfigJSON(json) {
            meta = decoded
        } else if image.source == .imported {
            meta = PNGMetadataParser.parse(url: url)
        } else {
            meta = nil
        }
        self.init(id: image.id, url: url,
                  thumbnail: image.thumbnailData.flatMap { NSImage(data: $0) },
                  metadata: meta, galleryID: image.id, tag: tag)
    }

    /// What Send writes into Generate: the image's settings with its seed locked, so
    /// Generate reproduces this render. Size and model fall back to Generate's own when
    /// the image doesn't say.
    func sendState(current: RecipeState) -> RecipeState {
        guard let metadata else { return RecipeState(config: state.config, randomizeSeed: false) }
        return RecipeState.fromImage(metadata, current: RecipeState(config: current.config, randomizeSeed: false))
    }
}

@MainActor @Observable
final class CompareSession: Identifiable {
    enum Mode: String, CaseIterable, Identifiable {
        case grid = "Grid", pinned = "Pinned", ab = "A / B"
        var id: String { rawValue }
    }

    enum Mark { case pick, reject }

    enum Move { case left, right, up, down }

    let id = UUID()
    /// Where the images came from, e.g. "filmstrip".
    let source: String
    private(set) var items: [CompareItem]
    private(set) var layout: CompareLayout
    var mode: Mode = .grid {
        didSet { if mode == .ab, oldValue != .ab { modeBeforeAB = oldValue } }
    }
    /// The layout A / B was opened from, where Esc goes back to.
    private(set) var modeBeforeAB: Mode = .grid
    var selection: UUID?
    private(set) var marks: [UUID: Mark] = [:]
    /// Shown instead of B in A / B; flips with Space.
    var showingB = false
    /// Shared by every image: zoom one and they all zoom.
    var scale: CGFloat = 1
    var offset: CGSize = .zero
    /// Full-size images as they load; the thumbnail stands in until then.
    var images: [UUID: NSImage] = [:]

    static let maxImages = 16

    init(items: [CompareItem], source: String) {
        self.items = items
        self.source = source
        layout = CompareLayout(items.map(\.entry))
        selection = layout.order.first
    }

    func item(_ id: UUID) -> CompareItem? { items.first { $0.id == id } }

    /// Reading order for the current mode: Grid lays out by what differs, Pinned keeps the
    /// order they were sent.
    var order: [UUID] { mode == .grid ? layout.order : items.map(\.id) }

    var columns: Int {
        switch mode {
        case .grid: return layout.columns
        case .pinned, .ab: return items.isEmpty ? 0 : Int(Double(items.count).squareRoot().rounded(.up))
        }
    }

    /// Grid only, and only when the rule found rows and columns: the setting heads.
    var columnHeads: [String] {
        guard mode == .grid else { return [] }
        switch layout.shape {
        case .grid, .row: return layout.columnHeads
        case .free: return []
        }
    }
    var rowHeads: [String] { mode == .grid ? layout.rowHeads : [] }

    // MARK: Selection

    func move(_ direction: Move) {
        let order = self.order
        guard !order.isEmpty else { return }
        let i = selection.flatMap { order.firstIndex(of: $0) } ?? 0
        let step: Int
        switch direction {
        case .left: step = -1
        case .right: step = 1
        case .up: step = -max(columns, 1)
        case .down: step = max(columns, 1)
        }
        let j = i + step
        guard order.indices.contains(j) else { return }
        selection = order[j]
    }

    // MARK: Marks

    func mark(_ id: UUID?, _ mark: Mark) {
        guard let id else { return }
        marks[id] = marks[id] == mark ? nil : mark
    }

    var picks: [UUID] { order.filter { marks[$0] == .pick } }
    var rejects: [UUID] { order.filter { marks[$0] == .reject } }

    // MARK: A / B

    /// The two images A / B flips between: your first two picks, or with fewer than two,
    /// the selected image and the one after it (before it, for the last).
    var abPair: (a: UUID, b: UUID)? {
        let picks = self.picks
        if picks.count >= 2 { return (picks[0], picks[1]) }
        let order = self.order
        guard order.count >= 2 else { return nil }
        let i = selection.flatMap { order.firstIndex(of: $0) } ?? 0
        return i + 1 < order.count ? (order[i], order[i + 1]) : (order[i - 1], order[i])
    }

    /// The image A / B is showing now.
    var abShown: UUID? {
        guard let pair = abPair else { return nil }
        return showingB ? pair.b : pair.a
    }

    /// A / B's labels: what differs between those two alone, not across the board.
    var abLabels: [UUID: String] {
        guard let pair = abPair, let a = item(pair.a), let b = item(pair.b) else { return [:] }
        return CompareLayout([a.entry, b.entry]).labels
    }

    /// What Send and More like this act on: the image A / B is showing, otherwise the
    /// selected one.
    var target: UUID? { mode == .ab ? abShown : selection }

    /// Back to the layout A / B was opened from. False when it isn't showing.
    @discardableResult
    func leaveAB() -> Bool {
        guard mode == .ab else { return false }
        mode = modeBeforeAB
        showingB = false
        return true
    }

    // MARK: Removing

    /// The gallery images behind the rejects: what Delete rejected deletes.
    func rejectedImages(in context: ModelContext) -> [TSImage] {
        let ids = Set(rejects.compactMap { item($0)?.galleryID })
        guard !ids.isEmpty else { return [] }
        return ((try? context.fetch(FetchDescriptor<TSImage>())) ?? []).filter { ids.contains($0.id) }
    }

    /// Takes images no longer in the gallery off the board. One whose file couldn't be
    /// moved to the Trash is still in the gallery, so it stays.
    func removeDeleted(in context: ModelContext) {
        guard let images = try? context.fetch(FetchDescriptor<TSImage>()) else { return }
        let left = Set(images.map(\.id))
        remove(Set(items.filter { $0.galleryID.map { !left.contains($0) } ?? false }.map(\.id)))
    }

    /// Takes images off the board (after Delete rejected) and lays the rest out again.
    func remove(_ ids: Set<UUID>) {
        items.removeAll { ids.contains($0.id) }
        for id in ids { marks[id] = nil; images[id] = nil }
        layout = CompareLayout(items.map(\.entry))
        if let s = selection, ids.contains(s) { selection = order.first }
        showingB = false
    }
}
