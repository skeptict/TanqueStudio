//
//  DTProjectBrowserViewModel.swift
//  TanqueStudio
//
//  State management for the Draw Things project database browser.
//  Adapted from v0.9.x: converted to @Observable, removed video/bulk/export features.
//

import Foundation
import AppKit

// MARK: - Project Info

struct DTProjectInfo: Identifiable, Hashable {
    var id: URL { url }
    let url: URL
    let name: String
    let fileSize: Int64
    let modifiedDate: Date
    let folderName: String
    /// Path of the bookmarked folder it was listed from. Labels can repeat; paths can't.
    let folderPath: String
}

// MARK: - Bookmarked Folder

struct DTBookmarkedFolder: Identifiable {
    let id: UUID
    let url: URL
    let label: String
    let isAvailable: Bool
    let bookmarkData: Data?

    /// The folder's own name, which a long path would otherwise truncate away.
    var displayName: String { url.lastPathComponent }

    /// Where the folder lives, shortened for the line under its name.
    var parentDisplayPath: String? {
        // NSHomeDirectory() is the app's container when sandboxed.
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        return Self.parentDisplayPath(for: url, home: home)
    }

    /// `~` for home, no `/Volumes/` prefix; nil for the root of a drive.
    static func parentDisplayPath(for url: URL, home: String) -> String? {
        let parent = url.deletingLastPathComponent().path
        if parent == "/Volumes" { return nil }
        if parent.hasPrefix("/Volumes/") { return String(parent.dropFirst("/Volumes/".count)) }
        if parent == home { return "~" }
        if parent.hasPrefix(home + "/") { return "~" + parent.dropFirst(home.count) }
        return parent
    }
}

// MARK: - ViewModel

@MainActor
@Observable
final class DTProjectBrowserViewModel {

    var projects: [DTProjectInfo] = []
    var selectedProject: DTProjectInfo?
    var entries: [DTGenerationEntry] = []

    /// Every browser slot in the project, computed once when it opens.
    ///
    /// Grouping has to happen before pagination: a clip's frames are contiguous in
    /// the table but a page boundary can fall anywhere inside one, so collapsing
    /// per page would group the same clip differently depending on where you
    /// stopped scrolling. See `DTProjectDatabase.collapseIntoSlots`.
    private var slots: [DTBrowserSlot] = []
    /// Draw Things' own clip records — frame count and fps, no counting required.
    private var clips: [Int64: DTClip] = [:]
    /// Representative rowid → its slot, so the grid can ask what a cell is.
    private var slotByRowid: [Int64: DTBrowserSlot] = [:]

    /// Frame count for a cell, or nil when it is a plain still.
    func frameCount(for entry: DTGenerationEntry) -> Int? {
        guard case .clip(_, _, let frameRowids)? = slotByRowid[entry.id] else { return nil }
        return frameRowids.count
    }

    /// Every frame rowid behind a cell — the whole clip, or just the one still.
    func frameRowids(for entry: DTGenerationEntry) -> [Int64] {
        switch slotByRowid[entry.id] {
        case .clip(_, _, let frameRowids)?: return frameRowids
        default:                            return [entry.id]
        }
    }

    /// Frames per second, when Draw Things recorded it for this clip.
    func framesPerSecond(for entry: DTGenerationEntry) -> Double? {
        guard case .clip(let clipId, _, _)? = slotByRowid[entry.id] else { return nil }
        return clips[clipId]?.framesPerSecond
    }

    /// The full-resolution image for one row, for handing to Generate or writing
    /// to disk.
    ///
    /// **Not the same picture as `entry.thumbnail`.** Draw Things keeps two preview
    /// tables and `fetchThumbnail` prefers the *half*-size one, which is right for a
    /// grid cell and wrong for anything that leaves the browser — an img2img source
    /// or an exported file. `fetchThumbnailJPEGData` prefers the full-size table,
    /// the same bytes Export writes, so this and Export agree.
    ///
    /// Off the main actor: this reads and decodes a JPEG.
    func fullImage(rowid: Int64) async -> NSImage? {
        await fullImageData(rowid: rowid).flatMap(NSImage.init(data:))
    }

    /// The stored JPEG bytes for one row, unmodified.
    ///
    /// Exporting hands these straight to disk rather than re-encoding an `NSImage`,
    /// so a saved frame is byte-for-byte what Draw Things stored — the same
    /// guarantee the project-wide export already makes.
    func fullImageData(rowid: Int64) async -> Data? {
        guard let url = selectedProject?.url else { return nil }
        return await Task.detached(priority: .userInitiated) { () -> Data? in
            // Keyed by rowid, not an array — subscript rather than `.first`.
            guard let db = DTProjectDatabase(fileURL: url),
                  let entry = db.fetchEntries(rowids: [rowid])[rowid]
            else { return nil }
            return db.fetchThumbnailJPEGData(previewId: entry.previewId)
        }.value
    }

    /// Writes one row to a file the user named, in `format`, and says what happened.
    ///
    /// `url` already carries the right extension: the save panel sets it from the
    /// format. JPEG is the stored preview byte for byte, PNG the full-size image.
    func exportFrame(rowid: Int64, label: String, format: DTImageExportFormat, to url: URL) async -> String {
        guard let projectURL = selectedProject?.url else { return "No project is open." }
        let tally = await Task.detached(priority: .userInitiated) { () -> ExportTally in
            guard let db = DTProjectDatabase(fileURL: projectURL) else {
                return ExportTally(error: Self.cannotOpenDatabase)
            }
            guard let entry = db.fetchEntries(rowids: [rowid])[rowid] else {
                return ExportTally(skipped: 1)
            }
            var tally = ExportTally()
            Self.writeImage(entry, db: db, format: format,
                            to: url.deletingPathExtension(), tally: &tally)
            return tally
        }.value

        if let error = tally.error { return error }
        if tally.images == 0 { return "Could not write \(label) to \(url.lastPathComponent)." }
        if tally.previewFallbacks > 0 {
            return "Wrote \(label) to \(url.lastPathComponent) from Draw Things' stored preview — the project has no full-size data for it."
        }
        return "Wrote \(label) to \(url.lastPathComponent)."
    }

    /// The rowid of one frame of a clip, or of the still itself.
    ///
    /// Clamped rather than trapping: the scrubber's index and the loaded frame list
    /// are separate pieces of state, and a clip whose frames are still loading can
    /// legitimately be asked for an index it does not have yet.
    func rowid(for entry: DTGenerationEntry, frameIndex: Int) -> Int64 {
        let rowids = frameRowids(for: entry)
        guard !rowids.isEmpty else { return entry.id }
        return rowids[min(max(frameIndex, 0), rowids.count - 1)]
    }

    /// This clip's soundtrack tensor id, when Draw Things recorded one.
    func audioId(for entry: DTGenerationEntry) -> Int64? {
        guard case .clip(let clipId, _, _)? = slotByRowid[entry.id] else { return nil }
        return clips[clipId]?.audioId
    }
    var selectedEntry: DTGenerationEntry?
    var searchText = ""
    var isLoading = false
    var entryCount = 0
    var hasMoreEntries = false
    var hasFolderAccess = false
    var folders: [DTBookmarkedFolder] = []
    var errorMessage: String?
    /// Keyed by `DTProjectInfo.folderPath`.
    var projectsByFolder: [String: [DTProjectInfo]] = [:]

    var filteredEntries: [DTGenerationEntry] {
        guard !searchText.isEmpty else { return entries }
        let lc = searchText.lowercased()
        return entries.filter {
            $0.prompt.lowercased().contains(lc) ||
            $0.negativePrompt.lowercased().contains(lc) ||
            $0.model.lowercased().contains(lc)
        }
    }

    private let bookmarksKey = "dt.folderBookmarks"
    // nonisolated(unsafe) so deinit can read these without main actor context
    private nonisolated(unsafe) var accessedURLs: [URL] = []
    private var loadedOffset = 0
    /// Pages are counted in **slots**, not rows. A clip occupies one slot however
    /// many frames it holds, so a 369-frame render no longer eats seven pages.
    private let pageSize = 50
    private nonisolated(unsafe) var loadTask: Task<Void, Never>?

    init() {
        restoreBookmarks()
    }

    deinit {
        loadTask?.cancel()
        for url in accessedURLs { url.stopAccessingSecurityScopedResource() }
    }

    // MARK: - Folder Access

    func addFolder() {
        let panel = NSOpenPanel()
        panel.title = "Select Folder with Draw Things Projects"
        panel.message = "Select a folder containing Draw Things project databases (.sqlite3)."
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false

        if folders.isEmpty {
            let dtDocsPath = NSHomeDirectory() + "/Library/Containers/com.liuliu.draw-things/Data/Documents"
            if FileManager.default.fileExists(atPath: dtDocsPath) {
                panel.directoryURL = URL(fileURLWithPath: dtDocsPath)
            }
        }

        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor [weak self] in
                self?.processNewFolder(url)
            }
        }
    }

    private func processNewFolder(_ url: URL) {
        if folders.contains(where: { $0.url.standardizedFileURL == url.standardizedFileURL }) {
            reloadAllProjects()
            return
        }
        let bookmarkURL = URL(fileURLWithPath: url.path, isDirectory: true)
        do {
            // `.withSecurityScope` is required here — `restoreBookmarks()` resolves
            // with `.withSecurityScope` (via `AppSettings.resolveBookmarkData`), and a
            // bookmark created without it fails that resolution silently on next
            // launch: `restoreBookmarks()` just drops the folder from `folders` with
            // no error, which reads exactly like "adding a location doesn't save".
            let bookmarkData = try bookmarkURL.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
            appendBookmark(bookmarkData)
            folders.append(DTBookmarkedFolder(id: UUID(), url: url, label: folderLabel(for: url), isAvailable: true, bookmarkData: bookmarkData))
        } catch {
            folders.append(DTBookmarkedFolder(id: UUID(), url: url, label: folderLabel(for: url), isAvailable: true, bookmarkData: nil))
        }
        hasFolderAccess = true
        errorMessage = nil
        reloadAllProjects()
    }

    func removeFolder(_ folder: DTBookmarkedFolder) {
        if let idx = accessedURLs.firstIndex(of: folder.url) {
            folder.url.stopAccessingSecurityScopedResource()
            accessedURLs.remove(at: idx)
        }
        folders.removeAll { $0.id == folder.id }

        var bookmarks = loadPersistedBookmarks()
        if let stored = folder.bookmarkData {
            bookmarks.removeAll { $0 == stored }
        } else {
            bookmarks.removeAll { data in
                if let resolved = resolveBookmark(data) {
                    return resolved.standardizedFileURL == folder.url.standardizedFileURL
                }
                return false
            }
        }
        UserDefaults.standard.set(bookmarks, forKey: bookmarksKey)

        if let selected = selectedProject, selected.folderPath == folder.url.path {
            selectedProject = nil
            selectedEntry = nil
            // Same reason as in selectProject: the database these rowids belong to
            // is no longer reachable, so keeping them only offers an export of
            // whatever the next project happens to number the same way.
            selectedEntryIDs.removeAll()
            entries = []
            entryCount = 0
            hasMoreEntries = false
        }

        if folders.isEmpty {
            hasFolderAccess = false
            projects = []
        } else {
            reloadAllProjects()
        }
    }

    // MARK: - Bookmark Persistence

    private func appendBookmark(_ data: Data) {
        var bookmarks = loadPersistedBookmarks()
        bookmarks.append(data)
        UserDefaults.standard.set(bookmarks, forKey: bookmarksKey)
    }

    private func loadPersistedBookmarks() -> [Data] {
        UserDefaults.standard.array(forKey: bookmarksKey) as? [Data] ?? []
    }

    private func resolveBookmark(_ data: Data) -> URL? {
        AppSettings.shared.resolveBookmarkData(data)
    }

    private func restoreBookmarks() {
        // Migrate legacy single-bookmark key
        if let legacyData = UserDefaults.standard.data(forKey: "dt.documentsBookmark") {
            var bookmarks = loadPersistedBookmarks()
            bookmarks.append(legacyData)
            UserDefaults.standard.set(bookmarks, forKey: bookmarksKey)
            UserDefaults.standard.removeObject(forKey: "dt.documentsBookmark")
        }

        let bookmarks = loadPersistedBookmarks()
        guard !bookmarks.isEmpty else { return }

        var updatedBookmarks: [Data] = []
        var hasAny = false

        for bookmarkData in bookmarks {
            guard let url = AppSettings.shared.resolveBookmarkData(bookmarkData) else {
                updatedBookmarks.append(bookmarkData)
                continue
            }
            let accessible = url.startAccessingSecurityScopedResource()
            if accessible { accessedURLs.append(url) }

            let newData = bookmarkData
            updatedBookmarks.append(newData)

            let available = FileManager.default.fileExists(atPath: url.path)
            folders.append(DTBookmarkedFolder(id: UUID(), url: url, label: folderLabel(for: url), isAvailable: available, bookmarkData: newData))
            if available { hasAny = true }
        }

        UserDefaults.standard.set(updatedBookmarks, forKey: bookmarksKey)

        if hasAny {
            hasFolderAccess = true
            reloadAllProjects()
        } else if !folders.isEmpty {
            hasFolderAccess = true
            errorMessage = "Previously bookmarked folders are not available. Reconnect the drive or add a new folder."
        }
    }

    // MARK: - Project Listing

    func reloadAllProjects() {
        let fm = FileManager.default
        var allProjects: [DTProjectInfo] = []

        for folder in folders where folder.isAvailable {
            guard let contents = try? fm.contentsOfDirectory(
                at: folder.url,
                includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            let folderProjects = contents
                .filter { $0.pathExtension == "sqlite3" }
                .compactMap { url -> DTProjectInfo? in
                    let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                    return DTProjectInfo(
                        url: url,
                        name: url.deletingPathExtension().lastPathComponent,
                        fileSize: Int64(values?.fileSize ?? 0),
                        modifiedDate: values?.contentModificationDate ?? Date.distantPast,
                        folderName: folder.label,
                        folderPath: folder.url.path
                    )
                }
            allProjects.append(contentsOf: folderProjects)
        }

        projects = allProjects.sorted { $0.modifiedDate > $1.modifiedDate }
        projectsByFolder = Dictionary(grouping: projects, by: \.folderPath)
        selectedProjectIDs.formIntersection(projects.map(\.id))
    }

    // MARK: - Entry Loading

    func selectProject(_ project: DTProjectInfo) {
        selectedProject = project
        selectedEntry = nil
        // Rowids are per-database, so a selection carried across a project switch
        // does not fail loudly — `startExport` filters the NEW project's entries
        // by those ids, and small sequential rowids collide freely between
        // databases. The result is a silent export of the wrong images, with a
        // toolbar count that no longer matches what would be written.
        selectedEntryIDs.removeAll()
        entries = []
        loadedOffset = 0
        hasMoreEntries = false
        entryCount = 0
        errorMessage = nil
        loadNextPage()
    }

    /// `prefetch: true` marks the automatic one-page-ahead load that chains off
    /// a completed page; it must not chain again or every selection would
    /// silently page through the entire database.
    func loadNextPage(prefetch: Bool = false) {
        guard let project = selectedProject, !isLoading else { return }
        loadTask?.cancel()
        isLoading = true
        errorMessage = nil
        let url = project.url
        let offset = loadedOffset
        let limit = pageSize

        loadTask = Task {
            let existingSlots: [DTBrowserSlot]? = offset == 0 ? nil : self.slots
            let result = await Task.detached(priority: .userInitiated) { () -> (entries: [DTGenerationEntry], totalCount: Int, error: String?, slots: [DTBrowserSlot], clips: [Int64: DTClip]) in
                guard let db = DTProjectDatabase(fileURL: url) else {
                    return ([], 0, "Could not open database. The drive may have been ejected or the file may be corrupted.", [], [:])
                }
                // Build the slot index once, on the first page. Reading only the two
                // grouping fields off every row is a vtable lookup each and no string
                // decoding, so scanning the table costs far less than it sounds — and
                // it is paid once per project rather than once per page.
                let slots = existingSlots ?? DTProjectDatabase.collapseIntoSlots(db.fetchRowRefs())
                let clips = existingSlots == nil ? db.fetchClips() : [:]

                let page = Array(slots.dropFirst(offset).prefix(limit))
                let byRowid = db.fetchEntries(rowids: page.map(\.representativeRowid))
                // Keep the slot order; `fetchEntries` returns a dictionary.
                var entries = page.compactMap { byRowid[$0.representativeRowid] }
                for i in entries.indices {
                    if Task.isCancelled { return ([], slots.count, nil, slots, clips) }
                    entries[i].thumbnail = db.fetchThumbnail(previewId: entries[i].previewId)
                }
                return (entries, slots.count, nil, slots, clips)
            }.value

            if Task.isCancelled { return }

            if let error = result.error { self.errorMessage = error }
            if offset == 0 {
                self.entries = result.entries
                // `entryCount` is now a count of *slots* — what the grid shows — so a
                // project of five videos reads as five entries, not 1285.
                self.entryCount = result.totalCount
                self.slots = result.slots
                self.clips = result.clips
                self.slotByRowid = Dictionary(
                    uniqueKeysWithValues: result.slots.map { ($0.representativeRowid, $0) }
                )
            } else {
                self.entries.append(contentsOf: result.entries)
            }
            self.loadedOffset = offset + result.entries.count
            self.hasMoreEntries = self.loadedOffset < result.totalCount
            self.isLoading = false
            if !prefetch && self.hasMoreEntries && result.error == nil {
                self.loadNextPage(prefetch: true)
            }
        }
    }

    func loadMore() {
        guard !isLoading, hasMoreEntries else { return }
        loadNextPage()
    }

    // MARK: - Project Selection & Export

    /// Projects picked for export. Separate from `selectedProject`, which is the one
    /// open in the grid: ⌘-click adds to this set without opening anything.
    var selectedProjectIDs: Set<URL> = []
    private var projectSelectionAnchor: URL?

    /// Finder-style click handling. `visibleOrder` is the list as drawn (collapsed
    /// folders left out), which is what a shift-click range means.
    func clickProject(_ project: DTProjectInfo, command: Bool, shift: Bool, visibleOrder: [DTProjectInfo]) {
        if shift, let anchor = projectSelectionAnchor,
           let a = visibleOrder.firstIndex(where: { $0.id == anchor }),
           let b = visibleOrder.firstIndex(where: { $0.id == project.id }) {
            let range = Set(visibleOrder[min(a, b)...max(a, b)].map(\.id))
            selectedProjectIDs = command ? selectedProjectIDs.union(range) : range
            return
        }
        if command {
            // The open project counts as selected until the user says otherwise.
            if selectedProjectIDs.isEmpty, let open = selectedProject { selectedProjectIDs = [open.id] }
            if selectedProjectIDs.contains(project.id) { selectedProjectIDs.remove(project.id) }
            else { selectedProjectIDs.insert(project.id) }
            projectSelectionAnchor = project.id
            return
        }
        selectedProjectIDs = [project.id]
        projectSelectionAnchor = project.id
        if selectedProject != project { selectProject(project) }
    }

    func selectAllProjects(visibleOrder: [DTProjectInfo]) {
        selectedProjectIDs = Set(visibleOrder.map(\.id))
    }

    /// Selected projects in list order.
    func projectsForExport(visibleOrder: [DTProjectInfo]) -> [DTProjectInfo] {
        visibleOrder.filter { selectedProjectIDs.contains($0.id) }
    }

    struct ProjectExportRun {
        let folder: URL
        let total: Int
        var index = 0
        var currentName = ""
        var results: [DTProjectExportResult] = []
        var finished = false
        var cancelRequested = false
    }

    var projectExportRun: ProjectExportRun?
    private nonisolated(unsafe) var projectExportTask: Task<Void, Never>?
    /// The folder the user picked, held open for the run and its summary.
    private var projectExportScope: URL?

    /// Creates `DT-export-YYYY-MM-DD` (or `… (2)`) inside `parent` and copies each
    /// project there, one at a time, off the main actor.
    func startProjectExport(_ projects: [DTProjectInfo], into parent: URL) {
        guard projectExportRun == nil, !projects.isEmpty else { return }
        if parent.startAccessingSecurityScopedResource() { projectExportScope = parent }

        let folder = DTProjectExporter.uniqueURL(named: DTProjectExporter.exportFolderName(), in: parent)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        } catch {
            exportSummary = "Could not create \(folder.lastPathComponent): \(error.localizedDescription)"
            endProjectExportAccess()
            return
        }

        projectExportRun = ProjectExportRun(folder: folder, total: projects.count)
        projectExportTask = Task {
            for (i, project) in projects.enumerated() {
                if Task.isCancelled {
                    for rest in projects[i...] {
                        var r = DTProjectExportResult(projectName: rest.name,
                                                      originalBytes: DTProjectExporter.fileSize(rest.url)
                                                        + DTProjectExporter.fileSize(URL(fileURLWithPath: rest.url.path + "-wal")))
                        r.error = "Cancelled — not exported"
                        self.projectExportRun?.results.append(r)
                    }
                    break
                }
                self.projectExportRun?.index = i + 1
                self.projectExportRun?.currentName = project.name
                // Detached work is not cancelled with this task, so Cancel lets the
                // current file finish rather than leaving half a database behind.
                let source = project.url
                let result = await Task.detached(priority: .userInitiated) {
                    DTProjectExporter.export(source: source, into: folder)
                }.value
                self.projectExportRun?.results.append(result)
            }
            self.projectExportRun?.finished = true
        }
    }

    func cancelProjectExport() {
        projectExportRun?.cancelRequested = true
        projectExportTask?.cancel()
    }

    /// Closes the summary and drops the folder grant.
    func dismissProjectExport() {
        projectExportRun = nil
        projectExportTask = nil
        endProjectExportAccess()
    }

    private func endProjectExportAccess() {
        projectExportScope?.stopAccessingSecurityScopedResource()
        projectExportScope = nil
    }

    // MARK: - Selection & Bulk Export

    var selectedEntryIDs: Set<Int64> = []
    var isExporting = false
    var exportSummary: String?
    private nonisolated(unsafe) var exportTask: Task<Void, Never>?

    enum ExportScope { case selected, all }

    func toggleEntrySelection(_ entry: DTGenerationEntry) {
        if selectedEntryIDs.contains(entry.id) {
            selectedEntryIDs.remove(entry.id)
        } else {
            selectedEntryIDs.insert(entry.id)
        }
    }

    func clearEntrySelection() {
        selectedEntryIDs.removeAll()
    }

    /// What one clip needs in order to be written as a movie, read on the main actor
    /// while the slot map is in reach and carried into the detached export.
    struct ClipExportInfo: Sendable {
        let clipId: Int64
        let representativeRowid: Int64
        let rowids: [Int64]
        let fps: Double
        let audioId: Int64?
    }

    /// Writes one clip as an `.mp4`, frames and soundtrack included.
    ///
    /// `nonisolated static` so both export paths share it: the per-clip
    /// "Export Series…" and the project-wide Export All. They used to be separate
    /// enough that only one of them knew about audio.
    nonisolated static func writeMovie(db: DTProjectDatabase,
                                       clip: ClipExportInfo,
                                       baseName: String,
                                       soundtrack: ScoredSoundtrack? = nil,
                                       to folder: URL) async -> (ok: Bool, silent: Bool, skipped: Int, error: String?) {
        // A movie's frames are scratch: written to a temp directory, handed to the
        // assembler, then removed. Only the .mp4 lands in the folder the user chose.
        let frameDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tanque-clip-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: frameDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: frameDir) }

        let entries = db.fetchEntries(rowids: clip.rowids)
        var frameURLs: [URL] = []
        var skipped = 0
        for (index, rowid) in clip.rowids.enumerated() {
            if Task.isCancelled { return (false, false, skipped, nil) }
            guard let frame = entries[rowid],
                  let data = db.fetchThumbnailJPEGData(previewId: frame.previewId) else {
                skipped += 1
                continue
            }
            let url = frameDir.appendingPathComponent(
                String(format: "%@_%lld_%04d.jpg", baseName, clip.representativeRowid, index))
            do {
                try data.write(to: url)
                frameURLs.append(url)
            } catch {
                skipped += 1
            }
        }

        guard !frameURLs.isEmpty else {
            return (false, false, skipped, "No frames could be read for this render.")
        }

        // Draw Things generates a soundtrack per clip and every clip measured here
        // carries one. Silence is a fallback, not the intent — but a clip whose audio
        // will not decode still exports as a silent movie rather than failing.
        // A score (Score this clip) replaces it: the sheet has already mixed Draw
        // Things' audio in when asked, and its record joins the metadata.
        let audio = soundtrack?.audio
            ?? clipAudio(db: db, audioId: clip.audioId, frameCount: frameURLs.count, fps: clip.fps)

        var comment = entries[clip.representativeRowid].map(movieMetadataComment(for:))
        if let soundtrack { comment = ScoreFitter.comment(comment, adding: soundtrack.record) }

        let suffix = soundtrack == nil ? "" : "_scored"
        let output = folder.appendingPathComponent("\(baseName)_\(clip.representativeRowid)\(suffix).mp4")
        do {
            try await VideoAssembler.assemble(frameURLs: frameURLs,
                                              fps: Int32(clip.fps.rounded()),
                                              audio: audio,
                                              metadataComment: comment,
                                              to: output)
        } catch {
            return (false, false, skipped, "Could not assemble the movie: \(error.localizedDescription)")
        }
        return (true, audio == nil, skipped, nil)
    }

    /// A clip's own Draw Things soundtrack as a WAV track, or nil when it has none
    /// or it won't decode. The rate is derived from the clip's length, never assumed.
    nonisolated static func clipAudio(db: DTProjectDatabase, audioId: Int64?,
                                      frameCount: Int, fps: Double) -> VideoAssembler.Audio? {
        guard let audioId, audioId > 0, fps > 0, frameCount > 0,
              let track = db.fetchAudio(audioId: audioId) else { return nil }
        let rate = DTClipAudio.sampleRate(framesPerChannel: track.framesPerChannel,
                                          clipDuration: Double(frameCount) / fps)
        guard let wav = DTClipAudio.wav(from: track, sampleRate: rate) else { return nil }
        return .init(wav: wav, channels: track.channels, sampleRate: rate)
    }

    /// The score sheet's model for one clip: its length, its own audio (read off
    /// the main actor) and the names its YuE2 take is filed under.
    func scoreClipModel(for entry: DTGenerationEntry) async -> ScoreClipModel? {
        guard let project = selectedProject, let frameCount = frameCount(for: entry) else { return nil }
        let url = project.url
        let fps = framesPerSecond(for: entry) ?? 25
        let audioId = audioId(for: entry)
        let audio = await Task.detached(priority: .userInitiated) { () -> VideoAssembler.Audio? in
            guard let db = DTProjectDatabase(fileURL: url) else { return nil }
            return Self.clipAudio(db: db, audioId: audioId, frameCount: frameCount, fps: fps)
        }.value
        let baseName = project.name.replacingOccurrences(of: ".sqlite3", with: "")
        // One YuE2 track per clip: project and cover rowid keep two clips with the
        // same prompt apart, and the same clip on the same track next time.
        return ScoreClipModel(frameCount: frameCount,
                              fps: Int32(fps.rounded()),
                              drawThingsAudio: audio,
                              clipPrompt: entry.prompt,
                              trackName: GenerateViewModel.promptSlug(entry.prompt)
                                + " (\(baseName) #\(entry.id))")
    }

    /// DT-compatible metadata JSON for a clip's representative frame, embedded as the
    /// exported movie's metadata comment — the same idea as a still PNG's embedded
    /// config (ImageStorageManager.buildDTMetadataJSON), so a movie's generation
    /// settings travel with the file too. Mirrors DTProjectBrowserView.configJSON(for:),
    /// the "Copy Config" helper — kept separate because that one is a View method and
    /// this needs to be reachable from writeMovie's `nonisolated static` context.
    private nonisolated static func movieMetadataComment(for entry: DTGenerationEntry) -> String {
        var dict: [String: Any] = [
            "prompt": entry.prompt,
            "negativePrompt": entry.negativePrompt,
            "model": entry.model,
            "width": entry.width,
            "height": entry.height,
            "steps": entry.steps,
            "guidanceScale": entry.guidanceScale,
            "seed": entry.seed,
            "sampler": entry.sampler,
            "seedMode": entry.seedMode
        ]
        if entry.strength > 0 { dict["strength"] = entry.strength }
        if abs(entry.shift - 1.0) > 0.001 { dict["shift"] = entry.shift }
        if !entry.loras.isEmpty {
            dict["loras"] = entry.loras.map { ["file": $0.file, "weight": $0.weight] }
        }
        let data = try? JSONSerialization.data(withJSONObject: dict, options: .prettyPrinted)
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    /// Every slot this export covers, in grid order.
    ///
    /// **Slots, not rows.** Export All used to page raw database rows, which for a
    /// project containing clips meant one file per *frame* — a five-clip project wrote
    /// ~1,285 loose JPEGs named by rowid. The grid has always shown grouped slots;
    /// export now walks the same grouping, so what you get matches what you saw.
    private func slotsForExport(_ scope: ExportScope) -> [DTBrowserSlot] {
        switch scope {
        case .all:      return slots
        case .selected: return slots.filter { selectedEntryIDs.contains($0.representativeRowid) }
        }
    }

    /// What `mode` would write for `scope`, for the confirmation sheet.
    func exportPlan(_ scope: ExportScope, mode: DTSeriesExportMode) -> DTExportPlan {
        DTExportPlan.plan(slots: slotsForExport(scope), mode: mode)
    }

    /// True when this export would touch at least one clip — i.e. when the mode
    /// chooser makes any difference at all.
    func exportTouchesClips(_ scope: ExportScope) -> Bool {
        slotsForExport(scope).contains { if case .clip = $0 { return true } else { return false } }
    }

    /// Writes the project to `folder` in the shape `mode` describes. `.selected`
    /// exports the checked cells; `.all` exports every cell in the project.
    func startExport(_ scope: ExportScope, mode: DTSeriesExportMode,
                     format: DTImageExportFormat = .jpeg, to folder: URL) {
        guard let project = selectedProject, !isExporting else { return }
        let url = project.url
        let baseName = project.name.replacingOccurrences(of: ".sqlite3", with: "")
        let plan = exportPlan(scope, mode: mode)
        // Clip metadata has to be read here, while the slot map and clip table are on
        // the main actor, and carried into the detached work.
        let clipInfo: [ClipExportInfo] = (plan.movies + plan.frameSequences).map { entry in
            ClipExportInfo(clipId: entry.clipId,
                           representativeRowid: entry.rowids.first ?? 0,
                           rowids: entry.rowids,
                           fps: clips[entry.clipId]?.framesPerSecond ?? 25,
                           audioId: clips[entry.clipId]?.audioId)
        }
        isExporting = true
        exportSummary = nil

        exportTask = Task {
            let result = await Task.detached(priority: .userInitiated) { () -> ExportTally in
                guard let db = DTProjectDatabase(fileURL: url) else {
                    return ExportTally(error: Self.cannotOpenDatabase)
                }
                var tally = ExportTally()

                // Stills and clip cover frames — one file each.
                let stillEntries = db.fetchEntries(rowids: plan.images)
                for rowid in plan.images {
                    if Task.isCancelled { break }
                    guard let entry = stillEntries[rowid] else { tally.skipped += 1; continue }
                    Self.writeImage(entry, db: db, format: format,
                                    to: folder.appendingPathComponent("\(baseName)_\(entry.id)_seed\(entry.seed)"),
                                    tally: &tally)
                }

                // Clips, as whole movies or as numbered frame sequences.
                for clip in clipInfo {
                    if Task.isCancelled { break }
                    if mode == .movie {
                        let result = await Self.writeMovie(db: db, clip: clip,
                                                           baseName: baseName, to: folder)
                        tally.skipped += result.skipped
                        if result.ok {
                            tally.movies += 1
                            if result.silent { tally.silent += 1 }
                        }
                        // One clip failing does not abandon the rest of the project.
                    } else {
                        let entries = db.fetchEntries(rowids: clip.rowids)
                        for (index, rowid) in clip.rowids.enumerated() {
                            if Task.isCancelled { break }
                            guard let frame = entries[rowid] else { tally.skipped += 1; continue }
                            let stem = String(format: "%@_%lld_%04d", baseName, clip.representativeRowid, index)
                            Self.writeImage(frame, db: db, format: format,
                                            to: folder.appendingPathComponent(stem), tally: &tally)
                        }
                    }
                }
                return tally
            }.value

            self.isExporting = false
            self.exportSummary = Self.summarise(result, cancelled: Task.isCancelled)
        }
    }

    /// What one export wrote, counted as it goes.
    nonisolated struct ExportTally: Sendable, Equatable {
        var images = 0
        var movies = 0
        var silent = 0
        var skipped = 0
        /// Full-size PNGs that fell back to Draw Things' stored preview.
        var previewFallbacks = 0
        var error: String?
    }

    nonisolated static let cannotOpenDatabase =
        "Could not open database. The drive may have been ejected or the file may be corrupted."

    /// Writes one image to `stem` plus the format's extension, and counts it.
    ///
    /// JPEG copies Draw Things' stored preview byte for byte, as every export did
    /// before. PNG decodes the full-resolution image from the project.
    nonisolated static func writeImage(_ entry: DTGenerationEntry,
                                       db: DTProjectDatabase,
                                       format: DTImageExportFormat,
                                       to stem: URL,
                                       tally: inout ExportTally) {
        let url = stem.appendingPathExtension(format.fileExtension)
        switch format {
        case .jpeg:
            guard let data = db.fetchThumbnailJPEGData(previewId: entry.previewId),
                  (try? data.write(to: url)) != nil else {
                tally.skipped += 1
                return
            }
            tally.images += 1
        case .png:
            switch DTFullSizeImage.writePNG(entry, from: db, to: url) {
            case .fullSize: tally.images += 1
            case .preview:  tally.images += 1; tally.previewFallbacks += 1
            case .failed:   tally.skipped += 1
            }
        }
    }

    /// One sentence describing what actually landed on disk.
    ///
    /// Counts movies and images separately, and says when a movie came out silent —
    /// Draw Things generates a soundtrack per clip, so silence means we could not read
    /// one, which is worth saying rather than letting it be discovered in a player.
    nonisolated static func summarise(_ r: ExportTally, cancelled: Bool) -> String {
        if let error = r.error { return error }

        var parts: [String] = []
        if r.movies > 0 {
            var movies = "\(r.movies) movie\(r.movies == 1 ? "" : "s")"
            if r.silent == 0 {
                movies += " with sound"
            } else if r.silent == r.movies {
                movies += " — no soundtrack found, so \(r.movies == 1 ? "it is" : "they are") silent"
            } else {
                movies += " (\(r.silent) silent — no soundtrack found)"
            }
            parts.append(movies)
        }
        if r.images > 0 { parts.append("\(r.images) image\(r.images == 1 ? "" : "s")") }

        let what = parts.isEmpty ? "nothing" : parts.joined(separator: " and ")
        let prefix = cancelled ? "Export cancelled — wrote" : "Exported"
        let skipped = r.skipped > 0 ? "; \(r.skipped) skipped (nothing readable)" : ""
        // A full-size export that had to settle for the smaller stored preview says
        // so: the file is fine, but it is not what was asked for.
        let previews = r.previewFallbacks > 0
            ? " \(r.previewFallbacks) had no full-size data in the project and \(r.previewFallbacks == 1 ? "was" : "were") written from Draw Things' smaller stored preview."
            : ""
        return "\(prefix) \(what)\(skipped).\(previews)"
    }

    func cancelExport() {
        exportTask?.cancel()
    }

    /// Exports one clip in the shape the user picked.
    ///
    /// Separate from `startExport` on purpose: that one is scoped to *entries in
    /// the grid*, and a clip's frames are deliberately not in the grid — the
    /// whole point of collapsing them. Frames are read straight from the database
    /// by rowid, in clip order, the same way `deleteSeries` reaches them.
    func exportSeries(_ mode: DTSeriesExportMode,
                      representative entry: DTGenerationEntry,
                      format: DTImageExportFormat = .jpeg,
                      soundtrack: ScoredSoundtrack? = nil,
                      to folder: URL) {
        guard let project = selectedProject, !isExporting else { return }
        let url = project.url
        let baseName = project.name.replacingOccurrences(of: ".sqlite3", with: "")
        let rowids = mode == .coverFrame ? [entry.id] : frameRowids(for: entry)
        // 25 is what every clip measured on this machine carries; the fallback
        // only matters for a clip whose Clip row is missing.
        let fps = framesPerSecond(for: entry) ?? 25
        let coverRowid = entry.id
        // Read on the main actor while the slot map is here; decoded off it below.
        let audioId = (mode == .movie) ? audioId(for: entry) : nil
        isExporting = true
        exportSummary = nil

        let clip = ClipExportInfo(clipId: 0,
                                  representativeRowid: coverRowid,
                                  rowids: rowids,
                                  fps: fps,
                                  audioId: audioId)

        exportTask = Task {
            let result = await Task.detached(priority: .userInitiated) { () -> ExportTally in
                guard let db = DTProjectDatabase(fileURL: url) else {
                    return ExportTally(error: Self.cannotOpenDatabase)
                }

                // Movies go through the same writer Export All uses, so audio, naming
                // and failure handling cannot drift between the two paths.
                if mode == .movie {
                    let r = await Self.writeMovie(db: db, clip: clip, baseName: baseName,
                                                  soundtrack: soundtrack, to: folder)
                    return ExportTally(movies: r.ok ? 1 : 0, silent: r.silent ? 1 : 0,
                                       skipped: r.skipped, error: r.error)
                }

                let entries = db.fetchEntries(rowids: rowids)
                var tally = ExportTally()
                for (index, rowid) in rowids.enumerated() {
                    if Task.isCancelled { break }
                    guard let frame = entries[rowid] else { tally.skipped += 1; continue }
                    // A single frame keeps the seed-bearing name the grid export uses;
                    // a series is numbered so the order survives sorting.
                    let stem = mode == .coverFrame
                        ? "\(baseName)_\(frame.id)_seed\(frame.seed)"
                        : String(format: "%@_%lld_%04d", baseName, coverRowid, index)
                    Self.writeImage(frame, db: db, format: format,
                                    to: folder.appendingPathComponent(stem), tally: &tally)
                }
                return tally
            }.value

            self.isExporting = false
            // A scored movie says which score it got, so a wrong soundtrack is
            // never found later in a player.
            if let soundtrack, result.error == nil, result.movies == 1, !Task.isCancelled {
                self.exportSummary = "Exported 1 movie with \(soundtrack.label)."
                    + (result.skipped > 0 ? " \(result.skipped) frames skipped (nothing readable)." : "")
            } else {
                self.exportSummary = Self.summarise(result, cancelled: Task.isCancelled)
            }
        }
    }

    // MARK: - Delete

    func deleteEntry(_ entry: DTGenerationEntry) async {
        guard let project = selectedProject else { return }
        let url = project.url
        do {
            try await Task.detached(priority: .userInitiated) {
                try DTProjectDatabase.deleteEntry(rowid: entry.id, previewId: entry.previewId, from: url)
            }.value
            entries.removeAll { $0.id == entry.id }
            if selectedEntry?.id == entry.id { selectedEntry = nil }
            entryCount = max(0, entryCount - 1)
            loadedOffset = max(0, loadedOffset - 1)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Delete every frame behind a cell — the whole clip, or the single still.
    ///
    /// Done as one detached task rather than awaiting per frame. The salvaged draft
    /// looped `await deleteEntry(frame)`, which for the 369-frame clip in `z - del`
    /// means 369 sequential hops to the main actor with no way to tell how far it had
    /// got. One task, one pass, one UI update.
    func deleteSeries(representative entry: DTGenerationEntry) async {
        guard let project = selectedProject else { return }
        let url = project.url
        let rowids = frameRowids(for: entry)

        do {
            try await Task.detached(priority: .userInitiated) {
                guard let db = DTProjectDatabase(fileURL: url) else {
                    throw DTProjectDatabaseError.cannotOpen(url.lastPathComponent)
                }
                // Frames other than the representative were never loaded into the grid,
                // so their previewIds have to be read before the rows are removed.
                let frames = db.fetchEntries(rowids: rowids)
                for rowid in rowids {
                    let previewId = frames[rowid]?.previewId ?? 0
                    try DTProjectDatabase.deleteEntry(rowid: rowid, previewId: previewId, from: url)
                }
            }.value

            let removed = Set(rowids)
            entries.removeAll { removed.contains($0.id) }
            slots.removeAll { slot in removed.contains(slot.representativeRowid) }
            slotByRowid[entry.id] = nil
            if let selected = selectedEntry, removed.contains(selected.id) { selectedEntry = nil }
            entryCount = max(0, entryCount - 1)   // one *slot* left the grid
            loadedOffset = max(0, loadedOffset - 1)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Helpers

    private func folderLabel(for url: URL) -> String {
        let path = url.path
        if path.hasPrefix("/Volumes/") {
            let components = path.dropFirst("/Volumes/".count).split(separator: "/")
            if let volumeName = components.first {
                let rest = components.dropFirst().joined(separator: "/")
                return rest.isEmpty ? String(volumeName) : "\(volumeName)/\(rest)"
            }
        }
        return url.lastPathComponent
    }

    static func formatFileSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    static func formatDate(_ date: Date) -> String {
        guard date != Date.distantPast else { return "Unknown" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}
