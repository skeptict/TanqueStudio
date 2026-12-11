import Foundation
import SQLite3

/// The Library's own SQLite index: one row per image file, plus an FTS5 table over the
/// prompt text. It never stores or modifies the images themselves.
///
/// Plain SQLite3 rather than SwiftData: the queries are filters over 100k+ rows with
/// full-text search and grouped counts, which SwiftData can't express efficiently.
/// One connection, used from one actor (`LibraryIndexActor`), so no locking here.
final class LibraryIndex {
    struct Root: Identifiable, Equatable {
        let id: Int64
        var path: String
        var bookmark: Data?
        var name: String { (path as NSString).lastPathComponent }
    }

    struct Item: Identifiable, Equatable, Hashable {
        let id: Int64
        let rootID: Int64
        let relativePath: String
        let width: Int?
        let height: Int?
        let taken: Double
        let model: String?
        let hasPrompt: Bool
    }

    struct Detail: Equatable {
        var item: Item
        var fileSize: Int64
        var prompt: String?
        var negativePrompt: String?
        var sampler: String?
        var steps: Int?
        var seed: Int?
        var guidance: Double?
        var loras: [String]
        var source: LibraryRecord.MetaSource
    }

    struct Query: Equatable {
        enum Sort: String, CaseIterable { case newest = "Newest", oldest = "Oldest" }
        var text = ""
        var model: String?
        var lora: String?
        var rootID: Int64?
        var minSide: Int?               // smallest of width/height must be ≥ this
        var from: Date?
        var to: Date?
        var onlyWithPrompt = false
        var sort: Sort = .newest
    }

    struct Facet: Identifiable, Hashable { let name: String; let count: Int; var id: String { name } }

    enum IndexError: Error { case open(String), sql(String) }

    private var db: OpaquePointer?

    init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            throw IndexError.open(String(cString: sqlite3_errmsg(db)))
        }
        try exec("PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA foreign_keys=ON;")
        try exec("""
        CREATE TABLE IF NOT EXISTS roots(
            id INTEGER PRIMARY KEY, path TEXT NOT NULL UNIQUE, bookmark BLOB, added REAL NOT NULL);
        CREATE TABLE IF NOT EXISTS images(
            id INTEGER PRIMARY KEY, root_id INTEGER NOT NULL REFERENCES roots(id) ON DELETE CASCADE,
            relpath TEXT NOT NULL, size INTEGER NOT NULL, mtime REAL NOT NULL, taken REAL NOT NULL,
            width INTEGER, height INTEGER, prompt TEXT, negative TEXT, model TEXT, sampler TEXT,
            steps INTEGER, seed INTEGER, guidance REAL, loras TEXT, source INTEGER NOT NULL DEFAULT 0,
            seen INTEGER NOT NULL DEFAULT 0,
            UNIQUE(root_id, relpath));
        CREATE INDEX IF NOT EXISTS images_taken ON images(taken);
        CREATE INDEX IF NOT EXISTS images_model ON images(model);
        CREATE TABLE IF NOT EXISTS image_loras(
            image_id INTEGER NOT NULL REFERENCES images(id) ON DELETE CASCADE, file TEXT NOT NULL);
        CREATE INDEX IF NOT EXISTS image_loras_file ON image_loras(file);
        CREATE INDEX IF NOT EXISTS image_loras_image ON image_loras(image_id);
        CREATE VIRTUAL TABLE IF NOT EXISTS images_fts USING fts5(
            prompt, negative, model, loras, relpath, content='images', content_rowid='id',
            tokenize='unicode61 remove_diacritics 2');
        CREATE TRIGGER IF NOT EXISTS images_ai AFTER INSERT ON images BEGIN
            INSERT INTO images_fts(rowid, prompt, negative, model, loras, relpath)
            VALUES (new.id, new.prompt, new.negative, new.model, new.loras, new.relpath); END;
        CREATE TRIGGER IF NOT EXISTS images_ad AFTER DELETE ON images BEGIN
            INSERT INTO images_fts(images_fts, rowid, prompt, negative, model, loras, relpath)
            VALUES ('delete', old.id, old.prompt, old.negative, old.model, old.loras, old.relpath); END;
        CREATE TRIGGER IF NOT EXISTS images_au AFTER UPDATE OF prompt, negative, model, loras, relpath ON images BEGIN
            INSERT INTO images_fts(images_fts, rowid, prompt, negative, model, loras, relpath)
            VALUES ('delete', old.id, old.prompt, old.negative, old.model, old.loras, old.relpath);
            INSERT INTO images_fts(rowid, prompt, negative, model, loras, relpath)
            VALUES (new.id, new.prompt, new.negative, new.model, new.loras, new.relpath); END;
        """)
    }

    deinit { sqlite3_close(db) }

    // MARK: Roots

    func addRoot(path: String, bookmark: Data?) throws -> Int64 {
        try run("INSERT INTO roots(path, bookmark, added) VALUES(?,?,?) ON CONFLICT(path) DO UPDATE SET bookmark=excluded.bookmark",
                [.text(path), bookmark.map { .blob($0) } ?? .null, .real(Date().timeIntervalSince1970)])
        return try scalarInt("SELECT id FROM roots WHERE path=?", [.text(path)]) ?? 0
    }

    func updateBookmark(rootID: Int64, bookmark: Data) throws {
        try run("UPDATE roots SET bookmark=? WHERE id=?", [.blob(bookmark), .int(rootID)])
    }

    func removeRoot(_ id: Int64) throws {
        try run("DELETE FROM roots WHERE id=?", [.int(id)])
    }

    func roots() throws -> [Root] {
        try rows("SELECT id, path, bookmark FROM roots ORDER BY added", []) { s in
            Root(id: sqlite3_column_int64(s, 0), path: Self.text(s, 1) ?? "", bookmark: Self.blob(s, 2))
        }
    }

    // MARK: Scanning

    /// path → (size, mtime) for everything already indexed under a root, so a rescan
    /// (or a scan resumed after the drive was unplugged) skips unchanged files.
    func fingerprints(rootID: Int64) throws -> [String: (Int64, Double)] {
        var out: [String: (Int64, Double)] = [:]
        _ = try rows("SELECT relpath, size, mtime FROM images WHERE root_id=?", [.int(rootID)]) { s -> Void in
            out[Self.text(s, 0) ?? ""] = (sqlite3_column_int64(s, 1), sqlite3_column_double(s, 2))
        }
        return out
    }

    func beginScan(rootID: Int64) throws { try run("UPDATE images SET seen=0 WHERE root_id=?", [.int(rootID)]) }

    func markSeen(rootID: Int64, paths: [String]) throws {
        guard !paths.isEmpty else { return }
        try transaction {
            for p in paths { try run("UPDATE images SET seen=1 WHERE root_id=? AND relpath=?", [.int(rootID), .text(p)]) }
        }
    }

    /// Removes rows for files that no longer exist. Only called after a scan that ran
    /// to completion: an interrupted scan hasn't seen everything and would delete
    /// rows for files that are still there.
    @discardableResult
    func pruneUnseen(rootID: Int64) throws -> Int {
        try run("DELETE FROM images WHERE root_id=? AND seen=0", [.int(rootID)])
        return Int(sqlite3_changes(db))
    }

    func upsert(rootID: Int64, records: [LibraryRecord]) throws {
        guard !records.isEmpty else { return }
        try transaction {
            for r in records {
                let lorasText = r.loras.joined(separator: "\n")
                try run("""
                INSERT INTO images(root_id, relpath, size, mtime, taken, width, height, prompt, negative, model, sampler,
                                   steps, seed, guidance, loras, source, seen)
                VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,1)
                ON CONFLICT(root_id, relpath) DO UPDATE SET size=excluded.size, mtime=excluded.mtime, taken=excluded.taken,
                    width=excluded.width, height=excluded.height, prompt=excluded.prompt, negative=excluded.negative,
                    model=excluded.model, sampler=excluded.sampler, steps=excluded.steps, seed=excluded.seed,
                    guidance=excluded.guidance, loras=excluded.loras, source=excluded.source, seen=1
                """, [.int(rootID), .text(r.relativePath), .int(r.fileSize), .real(r.modified), .real(r.taken),
                      .optInt(r.width), .optInt(r.height), .optText(r.prompt), .optText(r.negativePrompt),
                      .optText(r.model), .optText(r.sampler), .optInt(r.steps), .optInt(r.seed),
                      r.guidance.map { .real($0) } ?? .null, .text(lorasText), .int(Int64(r.source.rawValue))])
                let id = try scalarInt("SELECT id FROM images WHERE root_id=? AND relpath=?", [.int(rootID), .text(r.relativePath)]) ?? 0
                try run("DELETE FROM image_loras WHERE image_id=?", [.int(id)])
                for l in r.loras { try run("INSERT INTO image_loras(image_id, file) VALUES(?,?)", [.int(id), .text(l)]) }
            }
        }
    }

    // MARK: Queries

    /// Turns what the user typed into an FTS5 query: each word becomes a quoted prefix
    /// term, all of which must match. Quoting keeps `-`, `:` and `"` in a prompt from
    /// being read as FTS operators.
    static func ftsQuery(_ text: String) -> String? {
        let words = text.split(whereSeparator: { $0.isWhitespace || $0 == "," })
            .map { $0.replacingOccurrences(of: "\"", with: "") }
            .filter { !$0.isEmpty }
        guard !words.isEmpty else { return nil }
        return words.map { "\"\($0)\"*" }.joined(separator: " ")
    }

    private func whereClause(_ q: Query) -> (String, [Bind]) {
        var parts: [String] = []
        var binds: [Bind] = []
        if let fts = Self.ftsQuery(q.text) {
            parts.append("i.id IN (SELECT rowid FROM images_fts WHERE images_fts MATCH ?)"); binds.append(.text(fts))
        }
        if let m = q.model { parts.append("i.model = ?"); binds.append(.text(m)) }
        if let l = q.lora { parts.append("i.id IN (SELECT image_id FROM image_loras WHERE file = ?)"); binds.append(.text(l)) }
        if let r = q.rootID { parts.append("i.root_id = ?"); binds.append(.int(r)) }
        if let s = q.minSide { parts.append("MIN(COALESCE(i.width,0), COALESCE(i.height,0)) >= ?"); binds.append(.int(Int64(s))) }
        if let f = q.from { parts.append("i.taken >= ?"); binds.append(.real(f.timeIntervalSince1970)) }
        if let t = q.to { parts.append("i.taken < ?"); binds.append(.real(t.timeIntervalSince1970)) }
        if q.onlyWithPrompt { parts.append("i.prompt IS NOT NULL") }
        return (parts.isEmpty ? "" : "WHERE " + parts.joined(separator: " AND "), binds)
    }

    func count(_ q: Query) throws -> Int {
        let (w, b) = whereClause(q)
        return Int(try scalarInt("SELECT COUNT(*) FROM images i \(w)", b) ?? 0)
    }

    func items(_ q: Query, limit: Int, offset: Int) throws -> [Item] {
        let (w, b) = whereClause(q)
        let order = q.sort == .newest ? "i.taken DESC, i.id DESC" : "i.taken ASC, i.id ASC"
        return try rows("""
            SELECT i.id, i.root_id, i.relpath, i.width, i.height, i.taken, i.model, i.prompt IS NOT NULL
            FROM images i \(w) ORDER BY \(order) LIMIT ? OFFSET ?
            """, b + [.int(Int64(limit)), .int(Int64(offset))]) { s in
            Item(id: sqlite3_column_int64(s, 0), rootID: sqlite3_column_int64(s, 1), relativePath: Self.text(s, 2) ?? "",
                 width: Self.optInt(s, 3), height: Self.optInt(s, 4), taken: sqlite3_column_double(s, 5),
                 model: Self.text(s, 6), hasPrompt: sqlite3_column_int(s, 7) != 0)
        }
    }

    func detail(id: Int64) throws -> Detail? {
        try rows("""
            SELECT id, root_id, relpath, width, height, taken, model, prompt, negative, sampler, steps, seed, guidance,
                   loras, source, size FROM images WHERE id=?
            """, [.int(id)]) { s in
            let prompt = Self.text(s, 7)
            let item = Item(id: sqlite3_column_int64(s, 0), rootID: sqlite3_column_int64(s, 1), relativePath: Self.text(s, 2) ?? "",
                            width: Self.optInt(s, 3), height: Self.optInt(s, 4), taken: sqlite3_column_double(s, 5),
                            model: Self.text(s, 6), hasPrompt: prompt != nil)
            return Detail(item: item, fileSize: sqlite3_column_int64(s, 15), prompt: prompt, negativePrompt: Self.text(s, 8),
                          sampler: Self.text(s, 9), steps: Self.optInt(s, 10), seed: Self.optInt(s, 11),
                          guidance: sqlite3_column_type(s, 12) == SQLITE_NULL ? nil : sqlite3_column_double(s, 12),
                          loras: (Self.text(s, 13) ?? "").split(separator: "\n").map(String.init),
                          source: LibraryRecord.MetaSource(rawValue: Int(sqlite3_column_int(s, 14))) ?? .none)
        }.first
    }

    /// Model and LoRA lists with counts, for the filter pickers. Counted over the
    /// whole library (or one root), not the current filter, so the list doesn't
    /// shrink as you narrow.
    func modelFacets(rootID: Int64?) throws -> [Facet] {
        let w = rootID == nil ? "" : "AND root_id = ?"
        return try rows("SELECT model, COUNT(*) c FROM images WHERE model IS NOT NULL \(w) GROUP BY model ORDER BY c DESC",
                        rootID.map { [.int($0)] } ?? []) { s in Facet(name: Self.text(s, 0) ?? "", count: Int(sqlite3_column_int64(s, 1))) }
    }

    func loraFacets(rootID: Int64?) throws -> [Facet] {
        let w = rootID == nil ? "" : "WHERE i.root_id = ?"
        return try rows("""
            SELECT l.file, COUNT(*) c FROM image_loras l JOIN images i ON i.id = l.image_id \(w)
            GROUP BY l.file ORDER BY c DESC
            """, rootID.map { [.int($0)] } ?? []) { s in Facet(name: Self.text(s, 0) ?? "", count: Int(sqlite3_column_int64(s, 1))) }
    }

    func totalCount(rootID: Int64) throws -> Int {
        Int(try scalarInt("SELECT COUNT(*) FROM images WHERE root_id=?", [.int(rootID)]) ?? 0)
    }

    // MARK: SQLite plumbing

    enum Bind { case int(Int64), real(Double), text(String), blob(Data), null
        static func optInt(_ v: Int?) -> Bind { v.map { .int(Int64($0)) } ?? .null }
        static func optText(_ v: String?) -> Bind { v.map { .text($0) } ?? .null }
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func exec(_ sql: String) throws {
        var err: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &err) != SQLITE_OK {
            let msg = err.map { String(cString: $0) } ?? "unknown"; sqlite3_free(err)
            throw IndexError.sql(msg)
        }
    }

    private func prepare(_ sql: String, _ binds: [Bind]) throws -> OpaquePointer? {
        var s: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &s, nil) == SQLITE_OK else { throw IndexError.sql(String(cString: sqlite3_errmsg(db))) }
        for (i, b) in binds.enumerated() {
            let idx = Int32(i + 1)
            switch b {
            case .int(let v): sqlite3_bind_int64(s, idx, v)
            case .real(let v): sqlite3_bind_double(s, idx, v)
            case .text(let v): sqlite3_bind_text(s, idx, v, -1, Self.transient)
            case .blob(let v): _ = v.withUnsafeBytes { sqlite3_bind_blob(s, idx, $0.baseAddress, Int32(v.count), Self.transient) }
            case .null: sqlite3_bind_null(s, idx)
            }
        }
        return s
    }

    private func run(_ sql: String, _ binds: [Bind]) throws {
        let s = try prepare(sql, binds); defer { sqlite3_finalize(s) }
        let rc = sqlite3_step(s)
        guard rc == SQLITE_DONE || rc == SQLITE_ROW else { throw IndexError.sql(String(cString: sqlite3_errmsg(db))) }
    }

    private func rows<T>(_ sql: String, _ binds: [Bind], _ map: (OpaquePointer?) -> T) throws -> [T] {
        let s = try prepare(sql, binds); defer { sqlite3_finalize(s) }
        var out: [T] = []
        while true {
            let rc = sqlite3_step(s)
            if rc == SQLITE_ROW { out.append(map(s)) } else if rc == SQLITE_DONE { break }
            else { throw IndexError.sql(String(cString: sqlite3_errmsg(db))) }
        }
        return out
    }

    private func scalarInt(_ sql: String, _ binds: [Bind]) throws -> Int64? {
        try rows(sql, binds) { s in sqlite3_column_type(s, 0) == SQLITE_NULL ? nil : sqlite3_column_int64(s, 0) }.first ?? nil
    }

    private func transaction(_ body: () throws -> Void) throws {
        try exec("BEGIN")
        do { try body(); try exec("COMMIT") } catch { try? exec("ROLLBACK"); throw error }
    }

    private static func text(_ s: OpaquePointer?, _ i: Int32) -> String? {
        guard let c = sqlite3_column_text(s, i) else { return nil }
        return String(cString: c)
    }
    private static func blob(_ s: OpaquePointer?, _ i: Int32) -> Data? {
        guard let p = sqlite3_column_blob(s, i) else { return nil }
        return Data(bytes: p, count: Int(sqlite3_column_bytes(s, i)))
    }
    private static func optInt(_ s: OpaquePointer?, _ i: Int32) -> Int? {
        sqlite3_column_type(s, i) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(s, i))
    }
}
