import AppKit
import ImageIO
import Observation
import UniformTypeIdentifiers

/// Serialises all access to the index's single SQLite connection.
actor LibraryDatabase {
    let index: LibraryIndex
    init(url: URL, hidesSensitive: Bool = false) throws { index = try LibraryIndex(url: url, hidesSensitive: hidesSensitive) }
    func perform<T>(_ body: (LibraryIndex) throws -> T) rethrows -> T { try body(index) }
}

/// Labs → Library state: the indexed folders, the background scan, the current
/// filter and its results.
///
/// A shared instance, not view state: the Labs page is rebuilt on every visit, and
/// a 100,000-file scan has to keep running while you're in Generate.
@MainActor
@Observable
final class LibraryStore {
    static let shared = LibraryStore()

    struct RootState: Identifiable, Equatable {
        let id: Int64
        let path: String
        var name: String { (path as NSString).lastPathComponent }
        var online: Bool
        var imageCount: Int
    }

    /// Built and updated by the scan in the background; `LibraryStore` gets copies.
    nonisolated struct ScanProgress: Equatable {
        let rootID: Int64
        var phase: String
        var found = 0          // image files seen so far
        var read = 0           // new or changed files read
        var skipped = 0        // unchanged since the last scan
        var startedAt = Date()
    }

    private(set) var roots: [RootState] = []
    private(set) var scan: ScanProgress?
    private(set) var items: [LibraryIndex.Item] = []
    private(set) var total = 0
    private(set) var models: [LibraryIndex.Facet] = []
    private(set) var loras: [LibraryIndex.Facet] = []
    private(set) var detail: LibraryIndex.Detail?
    private(set) var rejectedCount = 0
    /// Images the current search matches that are out of sight because they're tagged
    /// NSFW or maybe.
    private(set) var hiddenCount = 0
    /// The last hand tag, for Undo: with NSFW hidden, a mistyped tag takes the image
    /// straight out of sight.
    private(set) var lastRatingChange: [LibraryIndex.RatingRecord] = []
    /// The Library-wide switch: hide everything tagged NSFW or maybe. On until turned off.
    var hidesSensitive: Bool {
        didSet {
            guard hidesSensitive != oldValue else { return }
            defaults.set(hidesSensitive, forKey: Self.hidesSensitiveKey)
            guard let db else { return }
            let hide = hidesSensitive
            Task {
                await db.perform { $0.hidesSensitive = hide }
                reload()
            }
        }
    }
    static let hidesSensitiveKey = "tanqueStudio.library.hidesSensitive"
    private let defaults: UserDefaults
    /// Images that need a rescan before they can be matched as copies (indexed by an
    /// earlier build that didn't record their settings).
    private(set) var copiesNeedRescan = 0
    /// Cull batches per Library folder (online folders only), newest first.
    private(set) var cullBatches: [Int64: [LibraryCull.Batch]] = [:]
    /// A cull or restore is moving files.
    private(set) var moving = false
    var lastMessage: String?
    /// The image the detail panel shows: the last one clicked.
    var selectedID: Int64? {
        didSet {
            // Setting it directly (arrow keys, Escape, "show the kept copy") makes it the
            // whole selection; the click handlers put it in `selectedIDs` first.
            if let id = selectedID { if !selectedIDs.contains(id) { selectedIDs = [id]; anchorID = id } }
            else { selectedIDs = [] }
            if selectedID != oldValue { loadDetail() }
        }
    }
    /// Every selected image (Cmd- and Shift-click).
    private(set) var selectedIDs: Set<Int64> = []
    private var anchorID: Int64?
    private(set) var projects: [LibraryIndex.Project] = []
    /// A name being asked for (new project, smart project, rename): shown as an alert
    /// by `LibraryView`.
    enum NamePrompt: Equatable {
        case newProject(adding: [Int64])
        case smartProject
        case rename(Int64, current: String)
    }
    var namePrompt: NamePrompt?
    /// A project waiting for "Delete project?" confirmation.
    var projectToDelete: LibraryIndex.Project?
    var query = LibraryIndex.Query() { didSet { if query != oldValue { reload(fromTop: true) } } }

    let pageSize = 240
    private(set) var db: LibraryDatabase?
    private var accessURLs: [Int64: URL] = [:]
    private var scanTask: Task<Void, Never>?
    private var reloadTask: Task<Void, Never>?
    private var loadingMore = false
    private var lastScanReload = Date.distantPast
    let thumbnails: LibraryThumbnails

    init(directory: URL? = nil, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let hide = defaults.object(forKey: Self.hidesSensitiveKey) as? Bool ?? true
        hidesSensitive = hide
        let dir = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TanqueStudio/Library", isDirectory: true)
        thumbnails = LibraryThumbnails(directory: dir.appendingPathComponent("Thumbs", isDirectory: true))
        do { db = try LibraryDatabase(url: dir.appendingPathComponent("library.sqlite"), hidesSensitive: hide) }
        catch { lastMessage = "Couldn't open the library index: \(error)" }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshRoots() }
            }
        }
        refreshRoots()
        // Thumbnails orphaned by builds that didn't delete them with their rows (see
        // `LibraryIndex.maxImageID`): clear them once at launch.
        if let db {
            let thumbs = thumbnails
            Task.detached(priority: .utility) {
                guard let maxID = try? await db.perform({ try $0.maxImageID() }) else { return }
                thumbs.removeAll(above: maxID)
            }
        }
    }

    // MARK: Roots

    /// Resolves each root's bookmark (keeping its security scope open for the session)
    /// and checks whether it's reachable. A root on an unplugged drive stays listed
    /// as offline: its index rows and cached thumbnails remain browsable.
    func refreshRoots() {
        Task { await refreshRootsNow() }
    }

    func refreshRootsNow() async {
        guard let db else { return }
        do {
            let stored = (try? await db.perform { try $0.roots() }) ?? []
            var states: [RootState] = []
            for r in stored {
                if accessURLs[r.id] == nil, let bm = r.bookmark {
                    var stale = false
                    if let url = try? URL(resolvingBookmarkData: bm, options: .withSecurityScope, relativeTo: nil,
                                          bookmarkDataIsStale: &stale), url.startAccessingSecurityScopedResource() {
                        accessURLs[r.id] = url
                        if stale, let fresh = try? url.bookmarkData(options: .withSecurityScope) {
                            try? await db.perform { try $0.updateBookmark(rootID: r.id, bookmark: fresh) }
                        }
                    }
                }
                let online = FileManager.default.fileExists(atPath: r.path)
                let count = (try? await db.perform { try $0.totalCount(rootID: r.id) }) ?? 0
                states.append(RootState(id: r.id, path: r.path, online: online, imageCount: count))
            }
            roots = states
            reload()
            loadCullBatches()
        }
    }

    func addRootViaPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Add to Library"
        panel.message = "Choose a folder of images to index. Files stay where they are; nothing in the folder is changed."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        addRoot(url)
    }

    func addRoot(_ url: URL) {
        guard let db else { return }
        let path = url.standardizedFileURL.path
        if let clash = roots.first(where: { path.hasPrefix($0.path + "/") || $0.path.hasPrefix(path + "/") }) {
            lastMessage = "“\(url.lastPathComponent)” overlaps “\(clash.name)”, which is already in the Library."
            return
        }
        let bookmark = try? url.bookmarkData(options: .withSecurityScope)
        Task {
            do {
                let id = try await db.perform { try $0.addRoot(path: path, bookmark: bookmark) }
                if url.startAccessingSecurityScopedResource() { accessURLs[id] = url }
                // Await the refresh: `startScan` looks the root up in `roots`, and an
                // unawaited refresh left it empty, so the first scan silently never ran.
                await refreshRootsNow()
                startScan(rootID: id)
            } catch { lastMessage = "Couldn't add the folder: \(error)" }
        }
    }

    func removeRoot(_ id: Int64) {
        guard let db else { return }
        if scan?.rootID == id { cancelScan() }
        accessURLs[id]?.stopAccessingSecurityScopedResource()
        accessURLs[id] = nil
        if query.rootID == id { query.rootID = nil }
        Task {
            let (gone, maxID) = (try? await db.perform { idx in (try idx.removeRoot(id), try idx.maxImageID()) }) ?? ([], 0)
            thumbnails.remove(ids: gone)
            await Task.detached(priority: .utility) { [thumbnails] in thumbnails.removeAll(above: maxID) }.value
            refreshRoots()
        }
    }

    func fileURL(for item: LibraryIndex.Item) -> URL? {
        guard let root = roots.first(where: { $0.id == item.rootID }) else { return nil }
        return URL(fileURLWithPath: root.path).appendingPathComponent(item.relativePath)
    }

    func isOnline(_ item: LibraryIndex.Item) -> Bool {
        roots.first(where: { $0.id == item.rootID })?.online ?? false
    }

    // MARK: Scanning

    func startScan(rootID: Int64) {
        guard scan == nil else { lastMessage = "A scan is already running."; return }
        guard let db, let root = roots.first(where: { $0.id == rootID }) else {
            lastMessage = "Couldn't start the scan: that folder isn't in the Library."
            return
        }
        guard FileManager.default.fileExists(atPath: root.path) else {
            lastMessage = "“\(root.name)” is offline. Connect the drive and try again."
            return
        }
        scan = ScanProgress(rootID: rootID, phase: "Looking for images…")
        let rootURL = URL(fileURLWithPath: root.path)
        let thumbs = thumbnails
        scanTask = Task.detached(priority: .utility) { [weak self] in
            let outcome = await LibraryScanner.run(rootID: rootID, rootURL: rootURL, db: db,
                                                   thumbnails: thumbs) { progress in
                await MainActor.run {
                    guard let self else { return }
                    self.scan = progress
                    // Show images as they arrive instead of only when the scan ends. Only
                    // while the grid is on its first page: a reload resets to page one,
                    // which would yank someone who has scrolled deep back to the top.
                    if Date().timeIntervalSince(self.lastScanReload) > 4, self.items.count <= self.pageSize {
                        self.lastScanReload = Date()
                        self.reload()
                    }
                }
            }
            await MainActor.run {
                guard let self else { return }
                self.scan = nil
                self.scanTask = nil
                self.lastMessage = outcome
                self.refreshRoots()
            }
        }
    }

    func cancelScan() { scanTask?.cancel() }

    // MARK: Querying

    /// `fromTop` for a new search. Otherwise it refreshes what's already loaded, as deep
    /// as it goes: dropping back to page one would deselect an image further down and
    /// close the large view on it (a drive mounting is enough to trigger a refresh).
    func reload(fromTop: Bool = false) {
        guard let db else { return }
        reloadTask?.cancel()
        let q = query, limit = fromTop ? pageSize : max(pageSize, items.count)
        reloadTask = Task {
            // Debounce typing in the search field.
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            do {
                let (n, page, m, l, r, stale, hidden) = try await db.perform { idx in
                    (try idx.count(q), try idx.items(q, limit: limit, offset: 0),
                     try idx.modelFacets(rootID: q.rootID), try idx.loraFacets(rootID: q.rootID),
                     try idx.flagCount(.rejected), q.onlyCopies ? try idx.needsRereadForCopies() : 0,
                     try idx.hiddenCount(q))
                }
                guard !Task.isCancelled else { return }
                total = n; items = page; models = m; loras = l; rejectedCount = r; copiesNeedRescan = stale; hiddenCount = hidden
                if let sel = selectedID, !page.contains(where: { $0.id == sel }) { selectedID = nil }
                let shown = Set(page.map(\.id))
                if !selectedIDs.isSubset(of: shown) { selectedIDs.formIntersection(shown) }
                reloadProjects()
            } catch {
                lastMessage = "Search failed: \(error)"
            }
        }
    }

    /// Called as the grid nears its end.
    func loadMoreIfNeeded(current item: LibraryIndex.Item) {
        guard let db, !loadingMore, items.count < total,
              let idx = items.firstIndex(of: item), idx >= items.count - 40 else { return }
        loadingMore = true
        // Images marked or tagged out of the current filter stay in the grid but no longer
        // match, so they don't count towards the offset: counting them skipped as many
        // images further down as you'd just worked through.
        let q = query, offset = items.count { stillMatches($0) }, limit = pageSize
        Task {
            defer { loadingMore = false }
            guard let more = try? await db.perform({ try $0.items(q, limit: limit, offset: offset) }), q == query else { return }
            let loaded = Set(items.map(\.id))
            items.append(contentsOf: more.filter { !loaded.contains($0.id) })
        }
    }

    private func stillMatches(_ item: LibraryIndex.Item) -> Bool {
        if let rating = query.rating, item.rating != rating { return false }
        switch query.flag {
        case .any: return true
        case .picked: return item.flag == .picked
        case .rejected: return item.flag == .rejected
        case .unflagged: return item.flag == .none
        }
    }

    private func loadDetail() {
        guard let db, let id = selectedID else { detail = nil; return }
        Task {
            let d = try? await db.perform { try $0.detail(id: id) }
            if selectedID == id { detail = d }
        }
    }

    // MARK: Selection

    /// A click on a grid cell. Cmd toggles it in the selection, Shift selects the
    /// range from the last plain or Cmd click.
    func click(_ id: Int64, modifiers: NSEvent.ModifierFlags) {
        if modifiers.contains(.shift), let anchor = anchorID,
           let a = items.firstIndex(where: { $0.id == anchor }), let b = items.firstIndex(where: { $0.id == id }) {
            let range = Set(items[min(a, b)...max(a, b)].map(\.id))
            selectedIDs = modifiers.contains(.command) ? selectedIDs.union(range) : range
            selectedID = id
        } else if modifiers.contains(.command) {
            anchorID = id
            if selectedIDs.contains(id) {
                selectedIDs.remove(id)
                if selectedID == id { selectedID = items.first { selectedIDs.contains($0.id) }?.id }
            } else {
                selectedIDs.insert(id)
                selectedID = id
            }
        } else {
            selectedIDs = [id]
            anchorID = id
            selectedID = id
        }
    }

    func selectAllLoaded() {
        selectedIDs = Set(items.map(\.id))
        if selectedID == nil { anchorID = items.first?.id; selectedID = items.first?.id }
    }

    /// An arrow key, in the grid and in the large view alike: ↑ and ↓ by a grid row,
    /// stopping at the ends.
    func moveSelection(_ move: StyleGridNavigation.Move, columns: Int) {
        guard let target = StyleGridNavigation.move(move, from: selectedID, in: items.map(\.id), columns: columns) else { return }
        selectedID = target
        if let item = items.first(where: { $0.id == target }) { loadMoreIfNeeded(current: item) }
    }

    /// The review keys. X, P, U mark (delete, keep, clear); N, M, S tag (NSFW, maybe,
    /// safe). One image moves on to the next (Lightroom-style); a batch stays selected.
    /// False if nothing is selected.
    func markSelection(key: String) -> Bool {
        guard let selectedID else { return false }
        let batch = selectedIDs.count > 1
        let ids = batch ? orderedSelection : [selectedID]
        switch key.lowercased() {
        case "x": setFlag(.rejected, ids: ids)
        case "p": setFlag(.picked, ids: ids)
        case "u": setFlag(.none, ids: ids)
        case "n": if setRating(.nsfw, ids: ids) { return true }
        case "m": if setRating(.maybe, ids: ids) { return true }
        case "s": if setRating(.safe, ids: ids) { return true }
        default: return false
        }
        // An image opened from outside the loaded grid (a kept copy) has no next one.
        if !batch, items.contains(where: { $0.id == selectedID }) { moveSelection(.right, columns: 1) }
        return true
    }

    /// The selection in grid order.
    var orderedSelection: [Int64] { items.map(\.id).filter { selectedIDs.contains($0) } }

    /// How many selected images carry each NSFW tag, strongest first. Tags nobody has are left out.
    var selectionRatings: [(rating: LibraryIndex.Rating, count: Int)] {
        Self.tally(items.filter { selectedIDs.contains($0.id) }.map(\.rating))
    }

    nonisolated static func tally(_ ratings: [LibraryIndex.Rating]) -> [(rating: LibraryIndex.Rating, count: Int)] {
        [LibraryIndex.Rating.nsfw, .maybe, .safe, .unchecked].compactMap { r in
            let n = ratings.count { $0 == r }
            return n > 0 ? (r, n) : nil
        }
    }

    // MARK: Flags

    /// Flags one image. The grid keeps it in place even if the current filter would
    /// now exclude it, so a fast review pass doesn't jump around; the next search
    /// or filter change applies the filter again.
    func setFlag(_ flag: LibraryIndex.Flag, id: Int64) { setFlag(flag, ids: [id]) }

    func setFlag(_ flag: LibraryIndex.Flag, ids: [Int64]) {
        guard let db else { return }
        let set = Set(ids)
        for i in items.indices where set.contains(items[i].id) { items[i].flag = flag }
        if let d = detail?.item.id, set.contains(d) { detail?.item.flag = flag }
        Task {
            do {
                let r = try await db.perform { idx in try idx.setFlag(flag, ids: ids); return try idx.flagCount(.rejected) }
                rejectedCount = r
            } catch { lastMessage = "Couldn't save the flag: \(error)" }
        }
    }

    /// Flags everything the current search and filters match (all `total`, not just
    /// the loaded page).
    func setFlagOnAllShown(_ flag: LibraryIndex.Flag) {
        guard let db else { return }
        let q = query
        Task {
            do {
                let n = try await db.perform { try $0.setFlag(flag, matching: q) }
                lastMessage = flag == .rejected ? "Marked \(n.formatted()) images for deletion."
                    : flag == .picked ? "Marked \(n.formatted()) images to keep." : "Cleared flags on \(n.formatted()) images."
                reload()
                loadDetail()
            } catch { lastMessage = "Couldn't save the flags: \(error)" }
        }
    }

    // MARK: NSFW tags

    /// Tags images by hand (`.unchecked` clears). With NSFW hidden, images tagged NSFW or
    /// maybe leave the grid at once and the selection moves to the next one still shown.
    /// Returns whether that happened.
    @discardableResult
    func setRating(_ rating: LibraryIndex.Rating, ids: [Int64]) -> Bool {
        guard let db, !ids.isEmpty else { return false }
        let set = Set(ids)
        for i in items.indices where set.contains(items[i].id) { items[i].rating = rating }
        if let d = detail?.item.id, set.contains(d) { detail?.item.rating = rating; detail?.ratingSource = .you }
        let hides = hidesSensitive && rating.isSensitive
        if hides {
            let first = items.firstIndex { set.contains($0.id) } ?? 0
            let shown = items.count
            items.removeAll { set.contains($0.id) }
            let gone = shown - items.count
            total -= gone
            hiddenCount += gone
            if selectedID.map(set.contains) ?? false || !selectedIDs.isDisjoint(with: set) {
                selectedIDs = []
                selectedID = items.isEmpty ? nil : items[min(first, items.count - 1)].id
            }
        }
        Task {
            do {
                lastRatingChange = try await db.perform { try $0.setRating(rating, ids: ids) }
                reloadProjects()   // covers and counts
                if hides, let last = items.last { loadMoreIfNeeded(current: last) }
            } catch { lastMessage = "Couldn't save the tag: \(error)" }
        }
        return hides
    }

    func undoRating() {
        guard let db, !lastRatingChange.isEmpty else { return }
        let records = lastRatingChange
        lastRatingChange = []
        Task {
            do {
                try await db.perform { try $0.restoreRatings(records) }
                reload()
                loadDetail()
            } catch { lastMessage = "Couldn't undo the tag: \(error)" }
        }
    }

    /// Tags everything the current search and filters show.
    func setRatingOnAllShown(_ rating: LibraryIndex.Rating) {
        guard let db else { return }
        let q = query
        Task {
            do {
                let n = try await db.perform { try $0.setRating(rating, matching: q) }
                lastRatingChange = []
                lastMessage = rating == .unchecked ? "Cleared the NSFW tag on \(n.formatted()) images."
                    : "Tagged \(n.formatted()) images “\(rating.title)”."
                reload()
                loadDetail()
            } catch { lastMessage = "Couldn't save the tags: \(error)" }
        }
    }

    // MARK: Culling

    struct CullPlan: Equatable {
        var count = 0
        var bytes: Int64 = 0
        var folders = 0
        var roots = 0
        /// Marked images on drives that aren't connected: left alone this time.
        var offlineCount = 0
        /// Marked images the "Hide NSFW" switch keeps out of sight. They move too.
        var hiddenCount = 0
    }

    /// What "Move to Cull" would do right now.
    func cullPlan() async -> CullPlan {
        guard let db, let tallies = try? await db.perform({ try $0.rejectedTally() }) else { return CullPlan() }
        var plan = CullPlan()
        plan.hiddenCount = (try? await db.perform { try $0.hiddenRejectedCount() }) ?? 0
        for t in tallies {
            if roots.first(where: { $0.id == t.rootID })?.online == true {
                plan.count += t.count; plan.bytes += t.bytes; plan.folders += t.folders; plan.roots += 1
            } else {
                plan.offlineCount += t.count
            }
        }
        return plan
    }

    /// Moves every image marked for deletion, on every connected folder, into that
    /// folder's `Tanque Cull/<date>/`. See `LibraryCull`.
    func cullRejected() {
        guard let db, !moving, scan == nil else {
            lastMessage = scan != nil ? "Wait for the scan to finish before moving files." : lastMessage
            return
        }
        let online = roots.filter(\.online)
        moving = true
        Task {
            var moved = 0, bytes: Int64 = 0, failed: [(String, String)] = []
            let date = Date()
            for root in online {
                guard let candidates = try? await db.perform({ try $0.rejectedCandidates(rootID: root.id) }),
                      !candidates.isEmpty else { continue }
                let rootURL = URL(fileURLWithPath: root.path)
                do {
                    let r = try await Task.detached(priority: .userInitiated) {
                        try LibraryCull.move(candidates, rootURL: rootURL, date: date)
                    }.value
                    try await db.perform { try $0.deleteImages(ids: r.movedIDs) }
                    thumbnails.remove(ids: r.movedIDs)
                    moved += r.movedIDs.count; bytes += r.bytes
                    failed += r.failures.map { ("\(root.name)/\($0.path)", $0.reason) }
                } catch {
                    failed.append((root.name, error.localizedDescription))
                }
            }
            moving = false
            var msg = "Moved \(moved.formatted()) \(moved == 1 ? "image" : "images") (\(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))) to Tanque Cull. Nothing is deleted until you delete that folder in Finder."
            if let first = failed.first {
                msg += " \(failed.count.formatted()) couldn't be moved and are still marked — first: \(first.0): \(first.1)"
            }
            lastMessage = msg
            await refreshRootsNow()
        }
    }

    func loadCullBatches() {
        let online = roots.filter(\.online)
        Task {
            let found = await Task.detached(priority: .utility) {
                var out: [Int64: [LibraryCull.Batch]] = [:]
                for r in online {
                    let b = LibraryCull.batches(rootURL: URL(fileURLWithPath: r.path))
                    if !b.isEmpty { out[r.id] = b }
                }
                return out
            }.value
            cullBatches = found
        }
    }

    /// Puts a batch back and indexes the restored files again (unmarked).
    func restore(_ batch: LibraryCull.Batch, rootID: Int64) {
        guard let db, !moving, let root = roots.first(where: { $0.id == rootID }), root.online else { return }
        let rootURL = URL(fileURLWithPath: root.path)
        moving = true
        Task {
            let r = await Task.detached(priority: .userInitiated) {
                LibraryCull.restore(batchURL: batch.url, rootURL: rootURL)
            }.value
            let records = await LibraryScanner.readFiles(r.restored, rootURL: rootURL)
            // The restored rows take fresh ids; clear any stale thumbnail above the
            // current top id first so none of them inherits another image's picture.
            if let maxID = try? await db.perform({ try $0.maxImageID() }) {
                await Task.detached(priority: .utility) { [thumbnails] in thumbnails.removeAll(above: maxID) }.value
            }
            try? await db.perform { try $0.upsert(rootID: rootID, records: records) }
            moving = false
            var msg = "Restored \(r.restored.count.formatted()) \(r.restored.count == 1 ? "image" : "images") to “\(root.name)”."
            if !r.blocked.isEmpty {
                msg += " \(r.blocked.count.formatted()) left in the Cull folder because a file with the same name is back in its place."
            }
            if r.missing > 0 { msg += " \(r.missing.formatted()) were no longer in the Cull folder." }
            if let f = r.failures.first { msg += " \(r.failures.count.formatted()) failed — first: \(f.path): \(f.reason)" }
            lastMessage = msg
            await refreshRootsNow()
        }
    }

    func revealInFinder(_ batch: LibraryCull.Batch) {
        NSWorkspace.shared.activateFileViewerSelecting([batch.url])
    }

    // MARK: Projects

    func reloadProjects() {
        guard let db else { return }
        Task {
            if let p = try? await db.perform({ try $0.projects() }) { projects = p }
        }
    }

    var currentProject: LibraryIndex.Project? {
        if let id = query.projectID { return projects.first { $0.id == id } }
        return projects.first { isShowing($0) && $0.isSmart }
    }

    /// Whether the grid is showing this project: a manual one by id, a smart one when
    /// the filters are exactly its saved search.
    func isShowing(_ p: LibraryIndex.Project) -> Bool {
        guard var rule = p.rule else { return query.projectID == p.id }
        rule.sort = query.sort
        return rule == query
    }

    func show(_ p: LibraryIndex.Project) {
        if var rule = p.rule {
            rule.sort = query.sort
            query = rule
        } else {
            query = LibraryIndex.Query(sort: query.sort, projectID: p.id)
        }
    }

    /// Runs a project change, then refreshes the list (and the grid if it shows a project).
    private func projectChange(_ failure: String, _ body: @escaping (LibraryIndex) throws -> String?) {
        guard let db else { return }
        Task {
            do {
                if let msg = try await db.perform(body) { lastMessage = msg }
                reloadProjects()
                if query.projectID != nil { reload() }
                loadDetail()
            } catch { lastMessage = "\(failure): \(error)" }
        }
    }

    /// Creates a manual project, optionally with the current selection in it, and shows it.
    func createProject(named name: String, adding ids: [Int64] = []) {
        guard let db else { return }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        Task {
            do {
                let id = try await db.perform { idx in
                    let id = try idx.createProject(name: name)
                    try idx.addToProject(id, imageIDs: ids)
                    return id
                }
                lastMessage = ids.isEmpty ? "Created “\(name)”. Select images and use Add to Project to fill it."
                    : "Created “\(name)” with \(ids.count.formatted()) \(ids.count == 1 ? "image" : "images")."
                if !ids.isEmpty { query = LibraryIndex.Query(sort: query.sort, projectID: id) }
                reloadProjects()
                loadDetail()   // the open image's "In:" line now names the new project
            } catch { lastMessage = "Couldn't create the project: \(error)" }
        }
    }

    /// Saves the current filters as a smart project.
    func saveSmartProject(named name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        var rule = query
        rule.projectID = nil
        projectChange("Couldn't save the smart project") { idx in
            try idx.createProject(name: name, rule: rule)
            return "Saved the current filters as “\(name)”."
        }
    }

    func updateSmartProject(_ id: Int64) {
        var rule = query
        rule.projectID = nil
        projectChange("Couldn't update the smart project") { idx in
            try idx.setRule(rule, projectID: id); return "Updated the smart project to the current filters."
        }
    }

    func renameProject(_ id: Int64, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        projectChange("Couldn't rename the project") { try $0.renameProject(id, to: name); return nil }
    }

    func setNotes(_ notes: String, projectID id: Int64) {
        if let i = projects.firstIndex(where: { $0.id == id }) { projects[i].notes = notes }
        guard let db else { return }
        Task { try? await db.perform { try $0.setNotes(notes, projectID: id) } }
    }

    func deleteProject(_ id: Int64) {
        if query.projectID == id { query.projectID = nil }
        projectChange("Couldn't delete the project") { try $0.deleteProject(id); return "Deleted the project. Its images weren't touched." }
    }

    func add(_ ids: [Int64], toProject id: Int64) {
        let name = projects.first { $0.id == id }?.name ?? "the project"
        projectChange("Couldn't add to the project") { idx in
            let n = try idx.addToProject(id, imageIDs: ids)
            let already = ids.count - n
            return "Added \(n.formatted()) to “\(name)”." + (already > 0 ? " \(already.formatted()) were already in it." : "")
        }
    }

    /// Adds every image the current search matches, not just the loaded page.
    func addAllShown(toProject id: Int64) {
        let q = query, name = projects.first { $0.id == id }?.name ?? "the project"
        projectChange("Couldn't add to the project") { idx in
            let n = try idx.addToProject(id, matching: q)
            return "Added \(n.formatted()) to “\(name)”."
        }
    }

    func remove(_ ids: [Int64], fromProject id: Int64) {
        if query.projectID == id {
            items.removeAll { ids.contains($0.id) }
            total -= ids.count
            selectedID = nil
        }
        projectChange("Couldn't remove from the project") { idx in
            try idx.removeFromProject(id, imageIDs: ids)
            return "Removed \(ids.count.formatted()) from the project. The files weren't touched."
        }
    }

    func setCover(projectID id: Int64, imageID: Int64) {
        projectChange("Couldn't set the cover") { try $0.setCover(projectID: id, imageID: imageID); return nil }
    }

    /// A thumbnail for any indexed image, including ones not in the loaded page (project
    /// covers): the cache first, then the file if its drive is connected.
    func thumbnail(id: Int64) async -> NSImage? {
        if let hit = thumbnails.cached(id) { return hit }
        var source: URL?
        if let db, let loc = try? await db.perform({ try $0.locations(ids: [id]) }).first,
           let root = roots.first(where: { $0.id == loc.0 }), root.online {
            source = URL(fileURLWithPath: root.path).appendingPathComponent(loc.1)
        }
        return await thumbnails.load(id: id, source: source)
    }

    // MARK: Copy out / moodboard

    /// Copies images out to a folder you pick. The originals stay where they are.
    /// Pass `ids`, or nil for everything the current search matches.
    func copyToFolder(ids: [Int64]?) {
        guard let db else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Copy Here"
        panel.message = "Choose a folder to copy the images into. The originals stay where they are."
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        let q = query
        let rootPaths = Dictionary(uniqueKeysWithValues: roots.filter(\.online).map { ($0.id, $0.path) })
        moving = true
        Task {
            let (locs, hidden) = (try? await db.perform { idx in
                (try ids.map { try idx.locations(ids: $0) } ?? idx.locations(matching: q), ids == nil ? try idx.hiddenCount(q) : 0)
            }) ?? ([], 0)
            let r = await Task.detached(priority: .userInitiated) {
                let scoped = dest.startAccessingSecurityScopedResource()
                defer { if scoped { dest.stopAccessingSecurityScopedResource() } }
                return LibraryCopyOut.copy(locs, rootPaths: rootPaths, to: dest)
            }.value
            moving = false
            var msg = "Copied \(r.copied.formatted()) \(r.copied == 1 ? "image" : "images") to “\(dest.lastPathComponent)”."
            if hidden > 0 { msg += " \(hidden.formatted()) hidden NSFW \(hidden == 1 ? "image wasn't" : "images weren't") copied." }
            if r.offline > 0 { msg += " \(r.offline.formatted()) skipped: drive not connected." }
            if let f = r.failures.first { msg += " \(r.failures.count.formatted()) failed — first: \(f)" }
            lastMessage = msg
        }
    }

    static let moodboardLimit = 8

    /// Adds images to Generate's moodboard (connected drives only, at most `moodboardLimit`).
    func addToMoodboard(_ ids: [Int64], vm: GenerateViewModel) {
        let picked = ids.compactMap { id in items.first { $0.id == id } }.filter(isOnline)
        let urls = picked.prefix(Self.moodboardLimit).compactMap(fileURL(for:))
        guard !urls.isEmpty else { lastMessage = "None of those images are on a connected drive."; return }
        Task {
            let images = await Task.detached(priority: .userInitiated) {
                urls.compactMap { url in
                    LibraryThumbnails.makeThumbnail(url, maxPixel: 1536).map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
                }
            }.value
            for img in images { vm.addToMoodboard(img) }
            var msg = "Added \(images.count) to Generate's moodboard."
            if picked.count > Self.moodboardLimit { msg += " Only the first \(Self.moodboardLimit) of \(picked.count) were added." }
            lastMessage = msg
        }
    }

    // MARK: Actions

    /// Full metadata for Generate, re-read from the file (or its sidecar) rather than
    /// rebuilt from the index, which only stores the searchable subset.
    func metadataForGenerate(_ d: LibraryIndex.Detail) -> PNGMetadata? {
        guard let url = fileURL(for: d.item) else { return nil }
        switch d.source {
        case .png:
            return LibraryPNGReader.read(url: url).flatMap { PNGMetadataParser.parse(textChunks: $0.chunks) }
        case .takeoutSidecar:
            let listing = TakeoutSidecar.sidecarListing(for: url.deletingLastPathComponent())
            guard let name = TakeoutSidecar.match(imageName: url.lastPathComponent, among: Array(listing.keys)),
                  let path = listing[name] else { return nil }
            return TakeoutSidecar.read(url: URL(fileURLWithPath: path))?.meta
        case .none:
            return nil
        }
    }

    func loadIntoGenerate(_ d: LibraryIndex.Detail, vm: GenerateViewModel) -> Bool {
        guard let url = fileURL(for: d.item), isOnline(d.item),
              let data = try? Data(contentsOf: url), let image = NSImage(data: data) else {
            lastMessage = "Couldn't read that image — is its drive connected?"
            return false
        }
        // Labs → Library is a Send to Generate like the others: a toast with Undo, which
        // puts back the settings and prompts. The image stays on the canvas, as a drop does.
        RecipeSession.shared.noteSend(from: "Library", vm: vm) {
            vm.loadLibraryImage(image, metadata: metadataForGenerate(d))
        }
        return true
    }

    func revealInFinder(_ item: LibraryIndex.Item) {
        guard let url = fileURL(for: item) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

// MARK: - Scanner

/// Nonisolated, and `run` is `@concurrent`: under the project's default MainActor
/// isolation the whole walk, the folder listings and every file read ran on the main
/// thread (the `Task.detached` that starts it just hopped back), so adding a large
/// folder froze the window until the scan ended.
nonisolated enum LibraryScanner {
    /// Folders never worth descending into.
    static let skippedFolders: Set<String> = [LibraryCull.folderName, ".Trashes", ".Spotlight-V100", ".fseventsd", ".DocumentRevisions-V100", ".TemporaryItems"]

    /// Reads specific files under a root (e.g. ones just restored from a Cull folder),
    /// pairing Takeout sidecars the same way a scan does.
    static func readFiles(_ relativePaths: [String], rootURL: URL) async -> [LibraryRecord] {
        guard !relativePaths.isEmpty else { return [] }
        return await Task.detached(priority: .userInitiated) {
            var sidecars: [String: (paths: [String: String], index: TakeoutSidecar.Index)] = [:]
            var out: [LibraryRecord] = []
            for rel in relativePaths {
                let url = rootURL.appendingPathComponent(rel)
                guard let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { continue }
                let dir = url.deletingLastPathComponent().path
                if sidecars[dir] == nil {
                    let paths = TakeoutSidecar.sidecarListing(for: URL(fileURLWithPath: dir, isDirectory: true))
                    sidecars[dir] = (paths, TakeoutSidecar.Index(Array(paths.keys)))
                }
                let side = sidecars[dir]
                out.append(LibraryRecordReader.read(fileURL: url, relativePath: rel, size: Int64(v.fileSize ?? 0),
                                                    modified: v.contentModificationDate?.timeIntervalSince1970 ?? 0,
                                                    sidecars: side?.paths ?? [:], index: side?.index))
            }
            return out
        }.value
    }

    /// Walks a root, reading only new or changed images, and returns a one-line summary.
    /// Resumable by construction: unchanged files (same size and mtime) are skipped, so a
    /// scan stopped by an unplugged drive picks up where it left off next time.
    @concurrent
    static func run(rootID: Int64, rootURL: URL, db: LibraryDatabase, thumbnails: LibraryThumbnails? = nil,
                    report: @escaping @Sendable (LibraryStore.ScanProgress) async -> Void) async -> String {
        var progress = LibraryStore.ScanProgress(rootID: rootID, phase: "Looking for images…")
        let known: [String: (Int64, Double)]
        do {
            known = try await db.perform { try $0.fingerprints(rootID: rootID) }
            try await db.perform { try $0.beginScan(rootID: rootID) }
        } catch { return "Scan failed: \(error)" }

        let rootPath = rootURL.standardizedFileURL.path
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        guard let walker = FileManager.default.enumerator(at: rootURL, includingPropertiesForKeys: keys,
                                                          options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
            return "Couldn't open “\(rootURL.lastPathComponent)”."
        }
        struct Pending { let url: URL; let rel: String; let size: Int64; let mtime: Double }
        var pending: [Pending] = []
        var unchanged: [String] = []
        var sidecarCache: [String: (paths: [String: String], index: TakeoutSidecar.Index)] = [:]
        // Raw folder listings, shared across sidecar lookups: a Takeout album exists in
        // up to 11 export parts, and each part's copy would otherwise list all 11.
        var listings: [String: [String]] = [:]
        func list(_ path: String) -> [String] {
            if let hit = listings[path] { return hit }
            if listings.count > 400 { listings.removeAll(keepingCapacity: true) }
            let names = (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
            listings[path] = names
            return names
        }
        var lastReport = Date.distantPast

        func flush() async throws {
            if !unchanged.isEmpty {
                let batch = unchanged; unchanged.removeAll(keepingCapacity: true)
                try await db.perform { try $0.markSeen(rootID: rootID, paths: batch) }
            }
            guard !pending.isEmpty else { return }
            let batch = pending; pending.removeAll(keepingCapacity: true)
            // Folder listings for sidecar pairing, once per folder.
            let dirs = Set(batch.map { $0.url.deletingLastPathComponent().path })
            if sidecarCache.count > 64 { sidecarCache = sidecarCache.filter { dirs.contains($0.key) } }
            for dir in dirs where sidecarCache[dir] == nil {
                let paths = TakeoutSidecar.sidecarListing(for: URL(fileURLWithPath: dir, isDirectory: true), list: list)
                sidecarCache[dir] = (paths, TakeoutSidecar.Index(Array(paths.keys)))
            }
            let cache = sidecarCache
            let records = await withTaskGroup(of: LibraryRecord.self) { group -> [LibraryRecord] in
                for p in batch {
                    let side = cache[p.url.deletingLastPathComponent().path]
                    group.addTask {
                        LibraryRecordReader.read(fileURL: p.url, relativePath: p.rel, size: p.size, modified: p.mtime,
                                                 sidecars: side?.paths ?? [:], index: side?.index)
                    }
                }
                var out: [LibraryRecord] = []
                for await r in group { out.append(r) }
                return out
            }
            try await db.perform { try $0.upsert(rootID: rootID, records: records) }
        }

        do {
            while let url = walker.nextObject() as? URL {
                if Task.isCancelled { break }
                let name = url.lastPathComponent
                guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
                if values.isDirectory == true {
                    if skippedFolders.contains(name) { walker.skipDescendants() }
                    continue
                }
                guard values.isRegularFile == true, !name.hasPrefix("._"),
                      LibraryRecordReader.imageExtensions.contains(url.pathExtension.lowercased()) else { continue }
                let full = url.standardizedFileURL.path
                guard full.hasPrefix(rootPath + "/") else { continue }
                let rel = String(full.dropFirst(rootPath.count + 1))
                let size = Int64(values.fileSize ?? 0)
                let mtime = values.contentModificationDate?.timeIntervalSince1970 ?? 0
                progress.found += 1
                if let k = known[rel], k.0 == size, abs(k.1 - mtime) < 1 {
                    unchanged.append(rel); progress.skipped += 1
                } else {
                    pending.append(Pending(url: url, rel: rel, size: size, mtime: mtime)); progress.read += 1
                }
                if pending.count >= 128 || unchanged.count >= 2000 { try await flush() }
                if Date().timeIntervalSince(lastReport) > 0.3 {
                    progress.phase = "Indexing…"
                    await report(progress); lastReport = Date()
                }
            }
            try await flush()
        } catch {
            return "Scan stopped: \(error). Run it again to resume."
        }

        let elapsed = Date().timeIntervalSince(progress.startedAt)
        let summary = "\(progress.found.formatted()) images (\(progress.read.formatted()) read, \(progress.skipped.formatted()) unchanged) in \(Int(elapsed)) s"
        if Task.isCancelled { return "Scan stopped after \(summary). Run it again to resume." }
        guard FileManager.default.fileExists(atPath: rootPath) else {
            return "The drive went away during the scan (\(summary)). Reconnect it and scan again to resume."
        }
        let pruned = (try? await db.perform { try $0.pruneUnseen(rootID: rootID) }) ?? []
        thumbnails?.remove(ids: pruned)
        let removed = pruned.count
        return "Indexed “\(rootURL.lastPathComponent)”: \(summary)" + (removed > 0 ? ", \(removed) missing files removed." : ".")
    }
}

// MARK: - Thumbnails

/// Thumbnails cached as JPEG files, so an offline drive's images still show in the
/// grid. Generated lazily as cells appear rather than during the scan, which keeps the
/// scan to metadata reads only. Nonisolated: the scan and detached tasks call it.
nonisolated final class LibraryThumbnails: @unchecked Sendable {
    let directory: URL
    private let memory = NSCache<NSNumber, NSImage>()
    static let maxPixel = 360

    init(directory: URL) {
        self.directory = directory
        memory.countLimit = 1500
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// Forgets thumbnails for images that left the index.
    func remove(ids: [Int64]) {
        for id in ids {
            memory.removeObject(forKey: NSNumber(value: id))
            try? FileManager.default.removeItem(at: directory.appendingPathComponent("\(id).jpg"))
        }
    }

    /// Deletes cached thumbnails for ids above `maxID`: left over from rows that were
    /// deleted, and wrong for whatever image gets that id next.
    func removeAll(above maxID: Int64) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        for name in names {
            guard name.hasSuffix(".jpg"), let id = Int64(name.dropLast(4)), id > maxID else { continue }
            memory.removeObject(forKey: NSNumber(value: id))
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    func cached(_ id: Int64) -> NSImage? { memory.object(forKey: NSNumber(value: id)) }

    /// Memory, then disk cache, then the original file (if reachable).
    func load(id: Int64, source: URL?) async -> NSImage? {
        if let m = cached(id) { return m }
        let file = directory.appendingPathComponent("\(id).jpg")
        let image: NSImage? = await Task.detached(priority: .utility) {
            if let img = NSImage(contentsOf: file) { return img }
            guard let source, let cg = Self.makeThumbnail(source, maxPixel: Self.maxPixel) else { return nil }
            Self.writeJPEG(cg, to: file)
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }.value
        if let image { memory.setObject(image, forKey: NSNumber(value: id)) }
        return image
    }

    static func makeThumbnail(_ url: URL, maxPixel: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: maxPixel]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    static func writeJPEG(_ image: CGImage, to url: URL) {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.78] as CFDictionary)
        CGImageDestinationFinalize(dest)
    }
}

// MARK: - Copy out

nonisolated enum LibraryCopyOut {
    nonisolated struct Result { var copied = 0; var offline = 0; var failures: [String] = [] }

    /// Copies each file into `dest` by its file name, adding " 2", " 3"… when a name is
    /// taken (two folders often hold the same DT file name). Never overwrites.
    static func copy(_ locations: [(Int64, String)], rootPaths: [Int64: String], to dest: URL) -> Result {
        var r = Result()
        let fm = FileManager.default
        for (rootID, rel) in locations {
            guard let root = rootPaths[rootID] else { r.offline += 1; continue }
            let src = URL(fileURLWithPath: root).appendingPathComponent(rel)
            let target = uniqueURL(for: src.lastPathComponent, in: dest)
            do { try fm.copyItem(at: src, to: target); r.copied += 1 }
            catch { r.failures.append("\(src.lastPathComponent): \(error.localizedDescription)") }
        }
        return r
    }

    static func uniqueURL(for name: String, in dir: URL) -> URL {
        let fm = FileManager.default
        var url = dir.appendingPathComponent(name)
        let stem = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var n = 2
        while fm.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent(ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)")
            n += 1
        }
        return url
    }
}
