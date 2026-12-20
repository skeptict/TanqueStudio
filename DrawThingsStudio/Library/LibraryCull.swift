import Foundation

/// Moving images marked for deletion out of the way, and putting them back.
///
/// The app never deletes an image. Culling *moves* files into a dated folder inside
/// the same Library folder, `<folder>/Tanque Cull/<date>/`, keeping their relative
/// paths, with a `manifest.json` saying where each came from. You delete that folder
/// yourself in Finder once you're sure; until then nothing is freed, and Restore puts
/// everything back.
///
/// Inside the Library folder rather than at the drive's root (as first planned)
/// because the sandbox only grants access to the folder you added. It also guarantees
/// the same volume, so each move is a rename: instant and needs no free space.
nonisolated enum LibraryCull {
    static let folderName = "Tanque Cull"
    static let manifestName = "manifest.json"

    nonisolated struct Manifest: Codable, Equatable {
        var version = 1
        var created: Date
        /// The Library folder the paths are relative to, when the batch was made.
        var rootPath: String
        var entries: [Entry]

        nonisolated struct Entry: Codable, Equatable {
            /// Path relative to the Library folder, both where it was and (under the
            /// batch folder) where it is now.
            var path: String
            var size: Int64
        }
    }

    nonisolated struct Candidate: Equatable {
        let id: Int64
        let relativePath: String
        let size: Int64
    }

    nonisolated struct MoveResult {
        var batchURL: URL
        var movedIDs: [Int64] = []
        var bytes: Int64 = 0
        var failures: [(path: String, reason: String)] = []
    }

    nonisolated struct Batch: Identifiable, Equatable {
        let url: URL
        let created: Date
        let entries: [Manifest.Entry]
        /// Entries still sitting in the batch folder (the rest were restored, or
        /// removed by hand).
        let present: Int
        let presentBytes: Int64
        var id: URL { url }
    }

    nonisolated struct RestoreResult {
        var restored: [String] = []
        /// Something already sits at the original path: left in the Cull folder.
        var blocked: [String] = []
        /// Not in the Cull folder any more (already restored, or deleted by hand).
        var missing = 0
        var failures: [(path: String, reason: String)] = []
        var batchRemoved = false
    }

    nonisolated enum CullError: LocalizedError {
        case differentVolume
        var errorDescription: String? {
            switch self {
            case .differentVolume: return "That folder spans more than one drive; culling only moves files within one drive."
            }
        }
    }

    static func cullRoot(_ rootURL: URL) -> URL { rootURL.appendingPathComponent(folderName, isDirectory: true) }

    /// `2026-12-11 14.30.05`: sorts by date and is safe in a Finder name.
    static func batchName(for date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return f.string(from: date)
    }

    // MARK: Moving

    /// Moves each candidate into a new batch folder. The manifest is written before
    /// anything moves, listing every candidate, so an interrupted batch can still be
    /// restored (entries that never moved are simply skipped as missing). It is
    /// rewritten at the end with only what actually moved.
    static func move(_ candidates: [Candidate], rootURL: URL, date: Date = Date(),
                     fileManager fm: FileManager = .default) throws -> MoveResult {
        let base = cullRoot(rootURL)
        var batch = base.appendingPathComponent(batchName(for: date), isDirectory: true)
        var n = 2
        while fm.fileExists(atPath: batch.path) {
            batch = base.appendingPathComponent("\(batchName(for: date)) (\(n))", isDirectory: true); n += 1
        }
        try fm.createDirectory(at: batch, withIntermediateDirectories: true)
        guard sameVolume(rootURL, batch) else {
            try? fm.removeItem(at: batch)
            throw CullError.differentVolume
        }

        var manifest = Manifest(created: date, rootPath: rootURL.standardizedFileURL.path,
                                entries: candidates.map { .init(path: $0.relativePath, size: $0.size) })
        try write(manifest, to: batch)

        var result = MoveResult(batchURL: batch)
        var moved: [Manifest.Entry] = []
        for c in candidates {
            // Never move anything from inside a Cull folder, nor escape the root.
            guard !c.relativePath.hasPrefix(folderName + "/"), !c.relativePath.split(separator: "/").contains("..") else {
                result.failures.append((c.relativePath, "not a path inside the folder")); continue
            }
            let from = rootURL.appendingPathComponent(c.relativePath)
            let to = batch.appendingPathComponent(c.relativePath)
            do {
                try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.moveItem(at: from, to: to)
                result.movedIDs.append(c.id)
                result.bytes += c.size
                moved.append(.init(path: c.relativePath, size: c.size))
            } catch {
                result.failures.append((c.relativePath, (error as NSError).localizedDescription))
            }
        }
        manifest.entries = moved
        if moved.isEmpty {
            try? fm.removeItem(at: batch.appendingPathComponent(manifestName))
            removeEmptyDirectories(batch, fileManager: fm)
        } else {
            try write(manifest, to: batch)
        }
        return result
    }

    // MARK: Listing and restoring

    /// The batches under a Library folder, newest first.
    static func batches(rootURL: URL, fileManager fm: FileManager = .default) -> [Batch] {
        let base = cullRoot(rootURL)
        guard let names = try? fm.contentsOfDirectory(atPath: base.path) else { return [] }
        var out: [Batch] = []
        for name in names {
            let dir = base.appendingPathComponent(name, isDirectory: true)
            guard let m = readManifest(dir) else { continue }
            var present = 0, bytes: Int64 = 0
            for e in m.entries where fm.fileExists(atPath: dir.appendingPathComponent(e.path).path) {
                present += 1; bytes += e.size
            }
            out.append(Batch(url: dir, created: m.created, entries: m.entries, present: present, presentBytes: bytes))
        }
        return out.sorted { $0.created > $1.created }
    }

    /// Moves a batch's files back to where they were. Never overwrites: a file whose
    /// original path is taken stays in the Cull folder. Once nothing is left, the
    /// manifest and the empty folders go too (only empty ones — anything you put
    /// there yourself stays).
    static func restore(batchURL: URL, rootURL: URL, fileManager fm: FileManager = .default) -> RestoreResult {
        var result = RestoreResult()
        guard let m = readManifest(batchURL) else { return result }
        var remaining: [Manifest.Entry] = []
        for e in m.entries {
            let from = batchURL.appendingPathComponent(e.path)
            let to = rootURL.appendingPathComponent(e.path)
            guard fm.fileExists(atPath: from.path) else { result.missing += 1; continue }
            if fm.fileExists(atPath: to.path) { result.blocked.append(e.path); remaining.append(e); continue }
            do {
                try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.moveItem(at: from, to: to)
                result.restored.append(e.path)
            } catch {
                result.failures.append((e.path, (error as NSError).localizedDescription))
                remaining.append(e)
            }
        }
        if remaining.isEmpty {
            try? fm.removeItem(at: batchURL.appendingPathComponent(manifestName))
            removeEmptyDirectories(batchURL, fileManager: fm)
            result.batchRemoved = !fm.fileExists(atPath: batchURL.path)
            // And the Cull folder itself, if that was its last batch.
            removeEmptyDirectories(cullRoot(rootURL), fileManager: fm, recursive: false)
        } else {
            var kept = m; kept.entries = remaining
            try? write(kept, to: batchURL)
        }
        return result
    }

    // MARK: Helpers

    static func readManifest(_ batchURL: URL) -> Manifest? {
        guard let data = try? Data(contentsOf: batchURL.appendingPathComponent(manifestName)) else { return nil }
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        return try? d.decode(Manifest.self, from: data)
    }

    private static func write(_ m: Manifest, to batchURL: URL) throws {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try e.encode(m).write(to: batchURL.appendingPathComponent(manifestName), options: .atomic)
    }

    static func sameVolume(_ a: URL, _ b: URL) -> Bool {
        let key: URLResourceKey = .volumeIdentifierKey
        guard let va = (try? a.resourceValues(forKeys: [key]))?.volumeIdentifier as? NSObject,
              let vb = (try? b.resourceValues(forKeys: [key]))?.volumeIdentifier as? NSObject else { return false }
        return va.isEqual(vb)
    }

    /// Removes empty directories bottom-up with `rmdir`, which refuses a non-empty
    /// one, so this can never remove a file. Finder's `.DS_Store` keeps a folder.
    static func removeEmptyDirectories(_ dir: URL, fileManager fm: FileManager = .default, recursive: Bool = true) {
        if recursive, let kids = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey]) {
            for k in kids where (try? k.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                removeEmptyDirectories(k, fileManager: fm)
            }
        }
        rmdir(dir.path)
    }
}
