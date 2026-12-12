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
        var flag: Flag = .none
    }

    /// Lightroom-style review flags. Stored in the index only: rejecting never touches
    /// the file (moving rejects to a Cull folder is a separate step, `LibraryCull`).
    enum Flag: Int, CaseIterable { case rejected = -1, none = 0, picked = 1 }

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
        /// For a copy: the image this one duplicates (the copy the "has a copy
        /// elsewhere" filter keeps).
        var keptCopy: Item?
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
        enum FlagFilter: String, CaseIterable { case any = "Any", picked = "Picked", rejected = "Rejected", unflagged = "Unflagged" }
        var flag: FlagFilter = .any
        /// Only images with an identical copy elsewhere (see `copyCondition`).
        var onlyCopies = false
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
        try migrate()
    }

    /// Columns added after the first prototype, so an existing index keeps its rows.
    private func migrate() throws {
        // `table_xinfo`, not `table_info`: the latter hides generated columns (dupkey), so a
        // reopened index tried to add it again and failed with "duplicate column name".
        let cols = Set(try rows("PRAGMA table_xinfo(images)", []) { Self.text($0, 1) ?? "" })
        if !cols.contains("flag") {
            try exec("ALTER TABLE images ADD COLUMN flag INTEGER NOT NULL DEFAULT 0")
        }
        if !cols.contains("dupkey") {
            // The prompt text as one string, matching how each source records it. A
            // Takeout sidecar writes `prompt-negative` (no spaces, measured on the T9),
            // a DT PNG keeps the two apart, so join a PNG's the same way to compare.
            try exec("""
            ALTER TABLE images ADD COLUMN dupkey TEXT GENERATED ALWAYS AS (
                CASE WHEN prompt IS NULL THEN NULL
                     WHEN source = 2 OR COALESCE(trim(negative), '') = '' THEN trim(prompt)
                     ELSE trim(prompt) || '-' || trim(negative) END) VIRTUAL
            """)
        }
        if !cols.contains("copy_core") {
            // Copies are now also compared on their settings, which only a fresh read of
            // each file provides: clear the stored mtimes so the next scan re-reads
            // everything instead of skipping it as unchanged. Flags are kept.
            try exec("""
            ALTER TABLE images ADD COLUMN copy_core TEXT;
            ALTER TABLE images ADD COLUMN copy_params TEXT;
            ALTER TABLE images ADD COLUMN copy_extras INTEGER NOT NULL DEFAULT 0;
            UPDATE images SET mtime = -1;
            """)
        }
        try exec("""
        CREATE INDEX IF NOT EXISTS images_dup ON images(seed, model, dupkey);
        CREATE INDEX IF NOT EXISTS images_flag ON images(flag);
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

    /// Removes a root and its rows; returns the image ids that went, so their cached
    /// thumbnails can go too (see `maxImageID`).
    @discardableResult
    func removeRoot(_ id: Int64) throws -> [Int64] {
        let ids = try rows("SELECT id FROM images WHERE root_id=?", [.int(id)]) { sqlite3_column_int64($0, 0) }
        try run("DELETE FROM roots WHERE id=?", [.int(id)])
        return ids
    }

    /// The highest image id in use. `images.id` is a plain rowid, so SQLite hands a
    /// deleted top id to the next insert: a thumbnail cached under that id would then
    /// show for a different image. Anything cached above this is stale.
    func maxImageID() throws -> Int64 {
        try scalarInt("SELECT MAX(id) FROM images", []) ?? 0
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
    /// Returns the ids removed, so their thumbnails can go too.
    @discardableResult
    func pruneUnseen(rootID: Int64) throws -> [Int64] {
        let ids = try rows("SELECT id FROM images WHERE root_id=? AND seen=0", [.int(rootID)]) { sqlite3_column_int64($0, 0) }
        try run("DELETE FROM images WHERE root_id=? AND seen=0", [.int(rootID)])
        return ids
    }

    func upsert(rootID: Int64, records: [LibraryRecord]) throws {
        guard !records.isEmpty else { return }
        try transaction {
            for r in records {
                let lorasText = r.loras.joined(separator: "\n")
                try run("""
                INSERT INTO images(root_id, relpath, size, mtime, taken, width, height, prompt, negative, model, sampler,
                                   steps, seed, guidance, loras, source, copy_core, copy_params, copy_extras, seen)
                VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,1)
                ON CONFLICT(root_id, relpath) DO UPDATE SET size=excluded.size, mtime=excluded.mtime, taken=excluded.taken,
                    width=excluded.width, height=excluded.height, prompt=excluded.prompt, negative=excluded.negative,
                    model=excluded.model, sampler=excluded.sampler, steps=excluded.steps, seed=excluded.seed,
                    guidance=excluded.guidance, loras=excluded.loras, source=excluded.source,
                    copy_core=excluded.copy_core, copy_params=excluded.copy_params, copy_extras=excluded.copy_extras, seen=1
                """, [.int(rootID), .text(r.relativePath), .int(r.fileSize), .real(r.modified), .real(r.taken),
                      .optInt(r.width), .optInt(r.height), .optText(r.prompt), .optText(r.negativePrompt),
                      .optText(r.model), .optText(r.sampler), .optInt(r.steps), .optInt(r.seed),
                      r.guidance.map { .real($0) } ?? .null, .text(lorasText), .int(Int64(r.source.rawValue)),
                      .optText(r.copyCore), .optText(r.copyParams), .int(r.copyExtras ? 1 : 0)])
                let id = try scalarInt("SELECT id FROM images WHERE root_id=? AND relpath=?", [.int(rootID), .text(r.relativePath)]) ?? 0
                try run("DELETE FROM image_loras WHERE image_id=?", [.int(id)])
                for l in r.loras { try run("INSERT INTO image_loras(image_id, file) VALUES(?,?)", [.int(id), .text(l)]) }
            }
        }
    }

    // MARK: Flags

    func setFlag(_ flag: Flag, ids: [Int64]) throws {
        guard !ids.isEmpty else { return }
        try transaction {
            for id in ids { try run("UPDATE images SET flag=? WHERE id=?", [.int(Int64(flag.rawValue)), .int(id)]) }
        }
    }

    /// Flags every image the query matches, for "Reject all shown". Returns how many.
    @discardableResult
    func setFlag(_ flag: Flag, matching q: Query) throws -> Int {
        let (w, b) = whereClause(q)
        try run("UPDATE images SET flag=? WHERE id IN (SELECT i.id FROM images i \(w))", [.int(Int64(flag.rawValue))] + b)
        return Int(sqlite3_changes(db))
    }

    func flagCount(_ flag: Flag) throws -> Int {
        Int(try scalarInt("SELECT COUNT(*) FROM images WHERE flag=?", [.int(Int64(flag.rawValue))]) ?? 0)
    }

    // MARK: Culling

    struct CullTally: Equatable {
        let rootID: Int64
        let count: Int
        let bytes: Int64
        let folders: Int
    }

    /// Images marked for deletion, per Library folder, for the summary before a cull.
    func rejectedTally() throws -> [CullTally] {
        // A file's folder is its relpath up to the last "/" (the root itself if none).
        try rows("""
            SELECT root_id, COUNT(*), COALESCE(SUM(size), 0),
                   COUNT(DISTINCT rtrim(relpath, replace(relpath, '/', '')))
            FROM images WHERE flag = -1 GROUP BY root_id
            """, []) { s in
            CullTally(rootID: sqlite3_column_int64(s, 0), count: Int(sqlite3_column_int64(s, 1)),
                      bytes: sqlite3_column_int64(s, 2), folders: Int(sqlite3_column_int64(s, 3)))
        }
    }

    func rejectedCandidates(rootID: Int64) throws -> [LibraryCull.Candidate] {
        try rows("SELECT id, relpath, size FROM images WHERE flag = -1 AND root_id = ? ORDER BY relpath", [.int(rootID)]) { s in
            LibraryCull.Candidate(id: sqlite3_column_int64(s, 0), relativePath: Self.text(s, 1) ?? "", size: sqlite3_column_int64(s, 2))
        }
    }

    /// Drops rows for files that have been moved out (their LoRA rows and search text
    /// go with them).
    func deleteImages(ids: [Int64]) throws {
        guard !ids.isEmpty else { return }
        try transaction {
            for id in ids { try run("DELETE FROM images WHERE id=?", [.int(id)]) }
        }
    }

    // MARK: Queries

    /// `o` is an identical image to `i` that should be kept instead of it: same prompt
    /// text, seed, model and pixel size. Of a group of copies exactly one is never
    /// matched (the keeper), so rejecting everything this filter shows always leaves
    /// one copy: a picked copy first, then one whose own PNG carries the metadata
    /// (a DT original, not a re-encoded Takeout copy), then the earliest indexed.
    private static let betterCopy = """
        o.seed = i.seed AND o.model IS i.model AND o.dupkey = i.dupkey
        AND o.width IS i.width AND o.height IS i.height AND o.id != i.id
        AND o.copy_core = i.copy_core
        AND (o.copy_params = i.copy_params
             OR ((o.copy_params IS NULL OR i.copy_params IS NULL) AND o.copy_extras = 0 AND i.copy_extras = 0))
        AND ((o.flag = 1) > (i.flag = 1)
             OR ((o.flag = 1) = (i.flag = 1) AND ((o.source = 1) > (i.source = 1)
                 OR ((o.source = 1) = (i.source = 1) AND o.id < i.id))))
        """
    private static let copyCondition =
        "i.dupkey IS NOT NULL AND i.copy_core IS NOT NULL AND EXISTS (SELECT 1 FROM images o WHERE \(betterCopy))"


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
        switch q.flag {
        case .any: break
        case .picked: parts.append("i.flag = 1")
        case .rejected: parts.append("i.flag = -1")
        case .unflagged: parts.append("i.flag = 0")
        }
        if q.onlyCopies { parts.append(Self.copyCondition) }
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
            SELECT i.id, i.root_id, i.relpath, i.width, i.height, i.taken, i.model, i.prompt IS NOT NULL, i.flag
            FROM images i \(w) ORDER BY \(order) LIMIT ? OFFSET ?
            """, b + [.int(Int64(limit)), .int(Int64(offset))], Self.item)
    }

    private static func item(_ s: OpaquePointer?) -> Item {
        Item(id: sqlite3_column_int64(s, 0), rootID: sqlite3_column_int64(s, 1), relativePath: text(s, 2) ?? "",
             width: optInt(s, 3), height: optInt(s, 4), taken: sqlite3_column_double(s, 5),
             model: text(s, 6), hasPrompt: sqlite3_column_int(s, 7) != 0,
             flag: Flag(rawValue: Int(sqlite3_column_int(s, 8))) ?? .none)
    }

    /// The copy kept in place of `id`, if `id` is a duplicate. Follows the same
    /// ordering as the filter, so it names the group's keeper.
    func keptCopy(of id: Int64) throws -> Item? {
        var current = id
        for _ in 0..<64 {   // a chain of better copies ends at the keeper
            guard let next = try rows("""
                SELECT o.id, o.root_id, o.relpath, o.width, o.height, o.taken, o.model, o.prompt IS NOT NULL, o.flag
                FROM images i JOIN images o ON \(Self.betterCopy)
                WHERE i.id = ? AND i.dupkey IS NOT NULL AND i.copy_core IS NOT NULL
                ORDER BY (o.flag = 1) DESC, (o.source = 1) DESC, o.id LIMIT 1
                """, [.int(current)], Self.item).first else { break }
            current = next.id
        }
        guard current != id else { return nil }
        return try rows("""
            SELECT id, root_id, relpath, width, height, taken, model, prompt IS NOT NULL, flag FROM images i WHERE id=?
            """, [.int(current)], Self.item).first
    }

    func detail(id: Int64) throws -> Detail? {
        try rows("""
            SELECT id, root_id, relpath, width, height, taken, model, prompt, negative, sampler, steps, seed, guidance,
                   loras, source, size, flag FROM images WHERE id=?
            """, [.int(id)]) { s in
            let prompt = Self.text(s, 7)
            let item = Item(id: sqlite3_column_int64(s, 0), rootID: sqlite3_column_int64(s, 1), relativePath: Self.text(s, 2) ?? "",
                            width: Self.optInt(s, 3), height: Self.optInt(s, 4), taken: sqlite3_column_double(s, 5),
                            model: Self.text(s, 6), hasPrompt: prompt != nil,
                            flag: Flag(rawValue: Int(sqlite3_column_int(s, 16))) ?? .none)
            return Detail(item: item, fileSize: sqlite3_column_int64(s, 15), prompt: prompt, negativePrompt: Self.text(s, 8),
                          sampler: Self.text(s, 9), steps: Self.optInt(s, 10), seed: Self.optInt(s, 11),
                          guidance: sqlite3_column_type(s, 12) == SQLITE_NULL ? nil : sqlite3_column_double(s, 12),
                          loras: (Self.text(s, 13) ?? "").split(separator: "\n").map(String.init),
                          source: LibraryRecord.MetaSource(rawValue: Int(sqlite3_column_int(s, 14))) ?? .none)
        }.first.map { d in var d = d; d.keptCopy = try keptCopy(of: id); return d }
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

    /// Images with a prompt that were indexed before copies were compared on their
    /// settings. Until a rescan re-reads them they can't be matched as copies.
    func needsRereadForCopies() throws -> Int {
        Int(try scalarInt("SELECT COUNT(*) FROM images WHERE prompt IS NOT NULL AND copy_core IS NULL AND seed IS NOT NULL", []) ?? 0)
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
