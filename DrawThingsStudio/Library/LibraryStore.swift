import AppKit
import ImageIO
import Observation
import UniformTypeIdentifiers

/// Serialises all access to the index's single SQLite connection.
actor LibraryDatabase {
    let index: LibraryIndex
    init(url: URL) throws { index = try LibraryIndex(url: url) }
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

    struct ScanProgress: Equatable {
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
    /// Images that need a rescan before they can be matched as copies (indexed by an
    /// earlier build that didn't record their settings).
    private(set) var copiesNeedRescan = 0
    /// Cull batches per Library folder (online folders only), newest first.
    private(set) var cullBatches: [Int64: [LibraryCull.Batch]] = [:]
    /// A cull or restore is moving files.
    private(set) var moving = false
    var lastMessage: String?
    var selectedID: Int64? { didSet { if selectedID != oldValue { loadDetail() } } }
    var query = LibraryIndex.Query() { didSet { if query != oldValue { reload() } } }

    let pageSize = 240
    private(set) var db: LibraryDatabase?
    private var accessURLs: [Int64: URL] = [:]
    private var scanTask: Task<Void, Never>?
    private var reloadTask: Task<Void, Never>?
    private var loadingMore = false
    private var lastScanReload = Date.distantPast
    let thumbnails: LibraryThumbnails

    init(directory: URL? = nil) {
        let dir = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TanqueStudio/Library", isDirectory: true)
        thumbnails = LibraryThumbnails(directory: dir.appendingPathComponent("Thumbs", isDirectory: true))
        do { db = try LibraryDatabase(url: dir.appendingPathComponent("library.sqlite")) }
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

    func reload() {
        guard let db else { return }
        reloadTask?.cancel()
        let q = query, limit = pageSize
        reloadTask = Task {
            // Debounce typing in the search field.
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            do {
                let (n, page, m, l, r, stale) = try await db.perform { idx in
                    (try idx.count(q), try idx.items(q, limit: limit, offset: 0),
                     try idx.modelFacets(rootID: q.rootID), try idx.loraFacets(rootID: q.rootID),
                     try idx.flagCount(.rejected), q.onlyCopies ? try idx.needsRereadForCopies() : 0)
                }
                guard !Task.isCancelled else { return }
                total = n; items = page; models = m; loras = l; rejectedCount = r; copiesNeedRescan = stale
                if let sel = selectedID, !page.contains(where: { $0.id == sel }) { selectedID = nil }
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
        let q = query, offset = items.count, limit = pageSize
        Task {
            defer { loadingMore = false }
            guard let more = try? await db.perform({ try $0.items(q, limit: limit, offset: offset) }), q == query else { return }
            items.append(contentsOf: more)
        }
    }

    private func loadDetail() {
        guard let db, let id = selectedID else { detail = nil; return }
        Task {
            let d = try? await db.perform { try $0.detail(id: id) }
            if selectedID == id { detail = d }
        }
    }

    // MARK: Flags

    /// Flags one image. The grid keeps it in place even if the current filter would
    /// now exclude it, so a fast review pass doesn't jump around; the next search
    /// or filter change applies the filter again.
    func setFlag(_ flag: LibraryIndex.Flag, id: Int64) {
        guard let db else { return }
        if let i = items.firstIndex(where: { $0.id == id }) { items[i].flag = flag }
        if detail?.item.id == id { detail?.item.flag = flag }
        Task {
            do {
                let r = try await db.perform { idx in try idx.setFlag(flag, ids: [id]); return try idx.flagCount(.rejected) }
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

    // MARK: Culling

    struct CullPlan: Equatable {
        var count = 0
        var bytes: Int64 = 0
        var folders = 0
        var roots = 0
        /// Marked images on drives that aren't connected: left alone this time.
        var offlineCount = 0
    }

    /// What "Move to Cull" would do right now.
    func cullPlan() async -> CullPlan {
        guard let db, let tallies = try? await db.perform({ try $0.rejectedTally() }) else { return CullPlan() }
        var plan = CullPlan()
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
        vm.loadLibraryImage(image, metadata: metadataForGenerate(d))
        return true
    }

    func revealInFinder(_ item: LibraryIndex.Item) {
        guard let url = fileURL(for: item) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

// MARK: - Scanner

enum LibraryScanner {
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
/// scan to metadata reads only.
final class LibraryThumbnails: @unchecked Sendable {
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
