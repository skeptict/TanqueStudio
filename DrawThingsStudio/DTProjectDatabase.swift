//
//  DTProjectDatabase.swift
//  TanqueStudio
//
//  Read-only SQLite reader for Draw Things project databases (.sqlite3).
//  Parses FlatBuffer blobs to extract generation metadata and JPEG thumbnails.
//
//  Ported from v0.9.x with video-export and full-res tensor decode removed.
//

import Foundation
import SQLite3
import AppKit

// MARK: - Errors

enum DTProjectDatabaseError: LocalizedError {
    case cannotOpen(String)
    case databaseLocked
    case deleteFailed(String)

    var errorDescription: String? {
        switch self {
        case .cannotOpen(let msg): return "Could not open database: \(msg)"
        case .databaseLocked:     return "Database is locked. Close Draw Things and try again."
        case .deleteFailed(let msg): return "Delete failed: \(msg)"
        }
    }
}

// MARK: - Data Models

struct DTLoRAEntry: Hashable {
    let file: String
    let weight: Float
}

/// One edit applied to a legacy prompt's edit-history chain. See
/// `DTTextHistoryEntry` and `DTProjectDatabase.resolveLegacyPrompt`.
struct DTTextModification: Hashable {
    enum TextType: Hashable { case positive, negative }
    let type: TextType
    /// Character offset and length within the running positive/negative text.
    let location: Int
    let length: Int
    let text: String
}

/// A row of Draw Things' older prompt edit-history subsystem (`texthistorynode`),
/// which pre-`text_prompt` databases rely on exclusively. A lineage can have
/// several of these, each recording a starting point plus the edits since it.
struct DTTextHistoryEntry: Hashable {
    let lineage: Int64
    let startEdits: Int64
    let startPositiveText: String
    let startNegativeText: String
    let modifications: [DTTextModification]
}

struct DTGenerationEntry: Identifiable, Hashable {
    let id: Int64           // rowid
    let lineage: Int64      // __pk0
    let logicalTime: Int64  // __pk1
    let previewId: Int64
    let tensorId: Int64
    let scaleFactor: Float  // scale_factor_by_120 / 120.0
    let prompt: String
    let negativePrompt: String
    let model: String
    let width: Int          // start_width * 64
    let height: Int         // start_height * 64
    let steps: Int
    let guidanceScale: Float
    let seed: UInt32
    let strength: Float
    let sampler: String
    let seedMode: String
    let shift: Float
    let resolutionDependentShift: Bool
    let stochasticSamplingGamma: Float
    let wallClock: Date
    let loras: [DTLoRAEntry]
    /// The video clip this row belongs to, or nil for a still image. Draw Things
    /// writes `-1` for stills; that sentinel is normalised to nil here so callers
    /// don't have to know it.
    let clipId: Int64?
    /// Position within the clip, contiguous from zero. Zero for stills.
    let indexInClip: Int
    var thumbnail: NSImage?

    var isVideoFrame: Bool { clipId != nil }

    func hash(into hasher: inout Hasher) { hasher.combine(id) }
    static func == (lhs: DTGenerationEntry, rhs: DTGenerationEntry) -> Bool { lhs.id == rhs.id }
}

/// A video clip's own record, from Draw Things' separate `clip` table.
///
/// Frame count and fps come free here — no counting rows required, which matters
/// because the browser needs the count *before* it decides how to page.
struct DTClip: Hashable {
    let clipId: Int64
    let count: Int
    let framesPerSecond: Double
    let width: Int
    let height: Int
    /// Names this clip's soundtrack tensor (`audio_<id>`), when it has one.
    var audioId: Int64? = nil
}

/// One row in the browser's grid: a still, or a whole clip collapsed to one cell.
///
/// This exists so that grouping can happen **before** pagination. The browser used
/// to page raw rows with `LIMIT`/`OFFSET`, which cannot work for series — a
/// 369-frame clip spans several pages and would collapse differently on each one.
/// Slots are computed over the whole table once, then paged.
enum DTBrowserSlot: Hashable {
    case still(rowid: Int64)
    case clip(clipId: Int64, representativeRowid: Int64, frameRowids: [Int64])

    /// The row to parse and show. For a clip that is its first frame, matching how
    /// Draw Things itself presents a clip.
    var representativeRowid: Int64 {
        switch self {
        case .still(let rowid):                 return rowid
        case .clip(_, let representative, _):   return representative
        }
    }

    var frameCount: Int {
        switch self {
        case .still:                        return 1
        case .clip(_, _, let frameRowids):  return frameRowids.count
        }
    }
}

/// Just enough of a row to group it, without paying for prompts, LoRAs or strings.
struct DTRowRef: Hashable {
    let rowid: Int64
    let clipId: Int64?
    let indexInClip: Int
}

// MARK: - FlatBuffer Reader

private struct FBReader {
    let data: Data

    // vtable slot = 4 + 2 * fieldIndex over `table TensorHistoryNode` in tensor_history.fbs
    // declaration order; deprecated fields still occupy a slot.
    static let VT_START_WIDTH: Int = 8
    static let VT_START_HEIGHT: Int = 10
    static let VT_SEED: Int = 12
    static let VT_STEPS: Int = 14
    static let VT_GUIDANCE_SCALE: Int = 16
    static let VT_STRENGTH: Int = 18
    static let VT_MODEL: Int = 20
    static let VT_TENSOR_ID: Int = 22
    static let VT_WALL_CLOCK: Int = 26
    static let VT_SAMPLER: Int = 34
    static let VT_SEED_MODE: Int = 54
    static let VT_LORAS: Int = 64
    static let VT_PREVIEW_ID: Int = 86
    static let VT_SCALE_FACTOR_BY_120: Int = 92
    static let VT_STOCHASTIC_SAMPLING_GAMMA: Int = 152
    static let VT_SHIFT: Int = 136
    static let VT_RESOLUTION_DEPENDENT_SHIFT: Int = 182
    static let VT_TEXT_PROMPT: Int = 200
    static let VT_NEG_TEXT_PROMPT: Int = 202
    // Draw Things' own definition of "this row is a video frame" is `clip_id >= 0`
    // (ImageHistoryManager.swift:635, :1025). It writes one row per frame sharing a
    // clip id, with a sequential index (:984-985), and reads frames back by
    // `TensorHistoryNode.clipId == clip.clipId` (:510) — so the grouping the browser
    // wants is the grouping Draw Things already performs internally.
    static let VT_CLIP_ID: Int = 204
    static let VT_INDEX_IN_A_CLIP: Int = 206
    // `text_prompt`/`negative_text_prompt` above are a late addition to the schema;
    // pre-2026 databases predate them entirely and carry the real prompt only via
    // this older edit-history indirection (see DTTextHistoryEntry).
    static let VT_TEXT_EDITS: Int = 28
    static let VT_TEXT_LINEAGE: Int = 30

    // vtable slots over `table TextHistoryNode` in text_history.fbs. `lineage` and
    // `logical_time` are the table's primary keys (already available as __pk0/__pk1
    // via SQL) but still occupy slots 4/6, so the first field we read starts at 8.
    static let VT_TH_START_EDITS: Int = 8
    static let VT_TH_START_POSITIVE_TEXT: Int = 10
    static let VT_TH_START_NEGATIVE_TEXT: Int = 12
    static let VT_TH_MODIFICATIONS: Int = 14

    // vtable slot over `table TextLineageNode` in text_lineage.fbs. `lineage` is the
    // primary key (slot 4, read via SQL __pk0); `point_to` is the only other field.
    static let VT_TL_POINT_TO: Int = 6

    func rootTable() -> (tablePos: Int, vtablePos: Int, vtableSize: Int)? {
        guard data.count >= 8 else { return nil }
        let rootOffset = readUInt32(at: 0)
        let tablePos = Int(rootOffset)
        guard tablePos + 4 <= data.count else { return nil }
        let vtableRelOffset = readInt32(at: tablePos)
        let vtablePos = tablePos - Int(vtableRelOffset)
        guard vtablePos >= 0, vtablePos + 4 <= data.count else { return nil }
        let vtableSize = Int(readUInt16(at: vtablePos))
        guard vtablePos + vtableSize <= data.count else { return nil }
        return (tablePos, vtablePos, vtableSize)
    }

    func fieldOffset(vtablePos: Int, vtableSize: Int, slot: Int) -> Int? {
        guard slot >= 0, slot + 2 <= vtableSize else { return nil }
        let offset = Int(readUInt16(at: vtablePos + slot))
        return offset == 0 ? nil : offset
    }

    func readUInt8(at offset: Int) -> UInt8 {
        guard offset >= 0, offset < data.count else { return 0 }
        return data.withUnsafeBytes { $0.load(fromByteOffset: offset, as: UInt8.self) }
    }

    func readUInt16(at offset: Int) -> UInt16 {
        guard offset >= 0, offset + 2 <= data.count else { return 0 }
        return data.withUnsafeBytes { $0.load(fromByteOffset: offset, as: UInt16.self) }
    }

    func readInt32(at offset: Int) -> Int32 {
        guard offset >= 0, offset + 4 <= data.count else { return 0 }
        return data.withUnsafeBytes { $0.load(fromByteOffset: offset, as: Int32.self) }
    }

    func readUInt32(at offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= data.count else { return 0 }
        return data.withUnsafeBytes { $0.load(fromByteOffset: offset, as: UInt32.self) }
    }

    func readFloat(at offset: Int) -> Float {
        guard offset >= 0, offset + 4 <= data.count else { return 0 }
        return data.withUnsafeBytes { $0.load(fromByteOffset: offset, as: Float.self) }
    }

    func readDouble(at offset: Int) -> Double {
        guard offset >= 0, offset + 8 <= data.count else { return 0 }
        return data.withUnsafeBytes { $0.load(fromByteOffset: offset, as: Double.self) }
    }

    func readInt64(at offset: Int) -> Int64 {
        guard offset >= 0, offset + 8 <= data.count else { return 0 }
        return data.withUnsafeBytes { $0.load(fromByteOffset: offset, as: Int64.self) }
    }

    func readString(tablePos: Int, fieldRelOffset: Int) -> String? {
        let refPos = tablePos + fieldRelOffset
        guard refPos + 4 <= data.count else { return nil }
        let relOffset = Int(readUInt32(at: refPos))
        guard relOffset > 0 else { return nil }
        let stringPos = refPos + relOffset
        guard stringPos + 4 <= data.count else { return nil }
        let length = Int(readUInt32(at: stringPos))
        let start = stringPos + 4
        guard length > 0, start + length <= data.count else { return nil }
        return String(data: data[start..<(start + length)], encoding: .utf8)
    }

    func readLoRAVector(tablePos: Int, fieldRelOffset: Int) -> [DTLoRAEntry] {
        let refPos = tablePos + fieldRelOffset
        guard refPos + 4 <= data.count else { return [] }
        let relOffset = Int(readUInt32(at: refPos))
        guard relOffset > 0 else { return [] }
        let vectorPos = refPos + relOffset
        guard vectorPos + 4 <= data.count else { return [] }
        let count = Int(readUInt32(at: vectorPos))
        guard count > 0, count < 100 else { return [] }

        var loras: [DTLoRAEntry] = []
        for i in 0..<count {
            let elemRefPos = vectorPos + 4 + (i * 4)
            guard elemRefPos + 4 <= data.count else { break }
            let elemOffset = Int(readUInt32(at: elemRefPos))
            guard elemOffset > 0 else { continue }
            let elemPos = elemRefPos + elemOffset
            guard elemPos + 4 <= data.count else { break }

            let vtRelOff = readInt32(at: elemPos)
            let vtPos = elemPos - Int(vtRelOff)
            guard vtPos >= 0, vtPos + 4 <= data.count else { break }
            let vtSize = Int(readUInt16(at: vtPos))

            var file = ""
            var weight: Float = 0.6
            if 6 <= vtSize {
                let foff = Int(readUInt16(at: vtPos + 4))
                if foff > 0, let str = readString(tablePos: elemPos, fieldRelOffset: foff) { file = str }
            }
            if 8 <= vtSize {
                let foff = Int(readUInt16(at: vtPos + 6))
                if foff > 0 { weight = readFloat(at: elemPos + foff) }
            }
            if !file.isEmpty { loras.append(DTLoRAEntry(file: file, weight: weight)) }
        }
        return loras
    }

    /// `table TextModification { type: TextType; range: TextRange; text: string; }`
    /// `range` is a `struct` (`TextRange { location: int; length: int; }`), which
    /// FlatBuffers inlines directly into the table rather than through an offset
    /// indirection — unlike LoRA's `file` string, it's read straight off `elemPos`.
    func readModificationsVector(tablePos: Int, fieldRelOffset: Int) -> [DTTextModification] {
        let refPos = tablePos + fieldRelOffset
        guard refPos + 4 <= data.count else { return [] }
        let relOffset = Int(readUInt32(at: refPos))
        guard relOffset > 0 else { return [] }
        let vectorPos = refPos + relOffset
        guard vectorPos + 4 <= data.count else { return [] }
        let count = Int(readUInt32(at: vectorPos))
        guard count > 0, count < 10_000 else { return [] }

        var mods: [DTTextModification] = []
        for i in 0..<count {
            let elemRefPos = vectorPos + 4 + (i * 4)
            guard elemRefPos + 4 <= data.count else { break }
            let elemOffset = Int(readUInt32(at: elemRefPos))
            guard elemOffset > 0 else { continue }
            let elemPos = elemRefPos + elemOffset
            guard elemPos + 4 <= data.count else { break }

            let vtRelOff = readInt32(at: elemPos)
            let vtPos = elemPos - Int(vtRelOff)
            guard vtPos >= 0, vtPos + 4 <= data.count else { break }
            let vtSize = Int(readUInt16(at: vtPos))

            var typeByte: UInt8 = 0
            if 6 <= vtSize {
                let foff = Int(readUInt16(at: vtPos + 4))
                if foff > 0 { typeByte = readUInt8(at: elemPos + foff) }
            }
            var location = 0
            var length = 0
            if 8 <= vtSize {
                let foff = Int(readUInt16(at: vtPos + 6))
                if foff > 0 {
                    location = Int(readInt32(at: elemPos + foff))
                    length = Int(readInt32(at: elemPos + foff + 4))
                }
            }
            var text = ""
            if 10 <= vtSize {
                let foff = Int(readUInt16(at: vtPos + 8))
                if foff > 0, let str = readString(tablePos: elemPos, fieldRelOffset: foff) { text = str }
            }
            let type: DTTextModification.TextType = typeByte == 1 ? .negative : .positive
            mods.append(DTTextModification(type: type, location: location, length: length, text: text))
        }
        return mods
    }
}

// MARK: - Database Reader

final class DTProjectDatabase: @unchecked Sendable {
    private nonisolated(unsafe) let db: OpaquePointer?
    let fileURL: URL

    init?(fileURL: URL) {
        self.fileURL = fileURL
        var dbPtr: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX

        // `sqlite3_open_v2` opens lazily: it succeeds even when the first query
        // cannot run. The case that matters is a WAL-mode project copied without
        // its `-wal`/`-shm` files — a read-only connection may not create them, so
        // every query fails with SQLITE_CANTOPEN and the browser showed a silent
        // "0 images". Probe with a real read before trusting the connection.
        if sqlite3_open_v2(fileURL.path, &dbPtr, flags, nil) == SQLITE_OK,
           Self.canRead(dbPtr) {
            self.db = dbPtr
            return
        }
        sqlite3_close(dbPtr)
        dbPtr = nil

        // Fallback: immutable=1 URI for read-only/external/non-APFS media, and for
        // WAL projects whose sidecar files are missing. Reached only when the
        // normal open cannot read, so there is no readable WAL for it to ignore.
        let escaped = fileURL.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? fileURL.path
        let uri = "file://\(escaped)?immutable=1"
        let uriFlags = flags | SQLITE_OPEN_URI
        guard sqlite3_open_v2(uri, &dbPtr, uriFlags, nil) == SQLITE_OK, Self.canRead(dbPtr) else {
            // Returning nil lets the browser say "Could not open database" instead
            // of listing an empty project.
            sqlite3_close(dbPtr)
            return nil
        }
        self.db = dbPtr
    }

    /// Whether a query can actually run on this connection. Reading the schema
    /// forces SQLite to open the file and, in WAL mode, the `-wal`/`-shm` pair.
    private static func canRead(_ db: OpaquePointer?) -> Bool {
        guard let db else { return false }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM sqlite_master", -1, &stmt, nil) == SQLITE_OK
        else { return false }
        return sqlite3_step(stmt) == SQLITE_ROW
    }

    deinit {
        if let db = db { sqlite3_close(db) }
    }

    func entryCount() -> Int {
        guard let db = db else { return 0 }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM tensorhistorynode", -1, &stmt, nil) == SQLITE_OK else { return 0 }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    func fetchEntries(offset: Int = 0, limit: Int = 50) -> [DTGenerationEntry] {
        guard let db = db else { return [] }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }

        let sql = "SELECT rowid, __pk0, __pk1, p FROM tensorhistorynode ORDER BY rowid DESC LIMIT ? OFFSET ?"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        sqlite3_bind_int(stmt, 1, Int32(limit))
        sqlite3_bind_int(stmt, 2, Int32(offset))

        var entries: [DTGenerationEntry] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let rowid = sqlite3_column_int64(stmt, 0)
            let pk0 = sqlite3_column_int64(stmt, 1)
            let pk1 = sqlite3_column_int64(stmt, 2)
            guard let blobPtr = sqlite3_column_blob(stmt, 3) else { continue }
            let blobSize = Int(sqlite3_column_bytes(stmt, 3))
            guard blobSize > 0 else { continue }
            let blob = Data(bytes: blobPtr, count: blobSize)
            if let entry = parseEntry(rowid: rowid, lineage: pk0, logicalTime: pk1, blob: blob) {
                entries.append(entry)
            }
        }
        return entries
    }

    // MARK: - Clips

    /// True when this project has ever contained a video.
    ///
    /// The `clip` table is created **conditionally** — `ImageHistoryManager.swift:1032`
    /// only includes `Clip.self` in the schema for projects that have one — so six of
    /// eleven of Ned's real databases have no such table at all. Probe rather than
    /// assume; querying a missing table is an error, not an empty result.
    func hasClipTable() -> Bool {
        guard let db = db else { return false }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let sql = "SELECT 1 FROM sqlite_master WHERE type='table' AND name='clip' LIMIT 1"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return false }
        return sqlite3_step(stmt) == SQLITE_ROW
    }

    /// Every clip in the project, keyed by id. Empty when the project has no videos.
    func fetchClips() -> [Int64: DTClip] {
        guard let db = db, hasClipTable() else { return [:] }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT __pk0, p FROM clip", -1, &stmt, nil) == SQLITE_OK else { return [:] }

        var clips: [Int64: DTClip] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            let pk0 = sqlite3_column_int64(stmt, 0)
            guard let blobPtr = sqlite3_column_blob(stmt, 1) else { continue }
            let blobSize = Int(sqlite3_column_bytes(stmt, 1))
            guard blobSize > 0 else { continue }
            let fb = FBReader(data: Data(bytes: blobPtr, count: blobSize))
            guard let (tablePos, vtablePos, vtableSize) = fb.rootTable() else { continue }
            func foff(_ slot: Int) -> Int? {
                fb.fieldOffset(vtablePos: vtablePos, vtableSize: vtableSize, slot: slot)
            }
            // table Clip { clip_id: long; count: int; frames_per_second: double;
            //              width: int; height: int; audio_id: long }
            //              — slots 4, 6, 8, 10, 12, 14.
            //
            // audio_id was added by Draw Things after our January schema snapshot
            // and was missing here until 2026-07-27. It names an fpzip Float32
            // tensor in the `tensors` table; every clip measured on this machine
            // has one. A clip written by an older build simply has no slot 14,
            // which reads as nil.
            let clipId = foff(4).map { fb.readInt64(at: tablePos + $0) } ?? pk0
            let count  = foff(6).map { Int(fb.readInt32(at: tablePos + $0)) } ?? 0
            let fps    = foff(8).map { fb.readDouble(at: tablePos + $0) } ?? 0
            let width  = foff(10).map { Int(fb.readInt32(at: tablePos + $0)) } ?? 0
            let height = foff(12).map { Int(fb.readInt32(at: tablePos + $0)) } ?? 0
            let rawAudio = foff(14).map { fb.readInt64(at: tablePos + $0) } ?? 0
            clips[clipId] = DTClip(clipId: clipId, count: count,
                                   framesPerSecond: fps, width: width, height: height,
                                   audioId: rawAudio > 0 ? rawAudio : nil)
        }
        return clips
    }

    // MARK: - Legacy prompt fallback

    /// Databases written before Draw Things added `TensorHistoryNode.text_prompt`
    /// carry no such rows; querying a missing table is an error, not an empty
    /// result, so probe first — same pattern as `hasClipTable()`.
    private func hasTable(named name: String) -> Bool {
        guard let db = db else { return false }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let sql = "SELECT 1 FROM sqlite_master WHERE type='table' AND name=? LIMIT 1"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return false }
        sqlite3_bind_text(stmt, 1, name, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        return sqlite3_step(stmt) == SQLITE_ROW
    }

    /// Every text-history node, keyed by lineage. Loaded once per database and
    /// only consulted when a row's inline `text_prompt`/`negative_text_prompt`
    /// are both empty — see `resolveLegacyPrompt`.
    private func fetchTextHistory() -> [Int64: [DTTextHistoryEntry]] {
        guard let db = db, hasTable(named: "texthistorynode") else { return [:] }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT __pk0, p FROM texthistorynode", -1, &stmt, nil) == SQLITE_OK else { return [:] }

        var byLineage: [Int64: [DTTextHistoryEntry]] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            let lineage = sqlite3_column_int64(stmt, 0)
            guard let blobPtr = sqlite3_column_blob(stmt, 1) else { continue }
            let blobSize = Int(sqlite3_column_bytes(stmt, 1))
            guard blobSize > 0 else { continue }
            let fb = FBReader(data: Data(bytes: blobPtr, count: blobSize))
            guard let (tablePos, vtablePos, vtableSize) = fb.rootTable() else { continue }
            func foff(_ slot: Int) -> Int? {
                fb.fieldOffset(vtablePos: vtablePos, vtableSize: vtableSize, slot: slot)
            }
            let startEdits = foff(FBReader.VT_TH_START_EDITS).map { fb.readInt64(at: tablePos + $0) } ?? 0
            let startPositive = foff(FBReader.VT_TH_START_POSITIVE_TEXT)
                .flatMap { fb.readString(tablePos: tablePos, fieldRelOffset: $0) } ?? ""
            let startNegative = foff(FBReader.VT_TH_START_NEGATIVE_TEXT)
                .flatMap { fb.readString(tablePos: tablePos, fieldRelOffset: $0) } ?? ""
            let modifications = foff(FBReader.VT_TH_MODIFICATIONS)
                .map { fb.readModificationsVector(tablePos: tablePos, fieldRelOffset: $0) } ?? []
            byLineage[lineage, default: []].append(DTTextHistoryEntry(
                lineage: lineage, startEdits: startEdits,
                startPositiveText: startPositive, startNegativeText: startNegative,
                modifications: modifications))
        }
        return byLineage
    }

    /// Lineage → the lineage it forks from. Handles prompt-history branches (e.g.
    /// after an undo-then-diverge), where a lineage's edit chain actually lives
    /// under a different lineage id.
    private func fetchTextLineagePointers() -> [Int64: Int64] {
        guard let db = db, hasTable(named: "textlineagenode") else { return [:] }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT __pk0, p FROM textlineagenode", -1, &stmt, nil) == SQLITE_OK else { return [:] }

        var pointers: [Int64: Int64] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            let lineage = sqlite3_column_int64(stmt, 0)
            guard let blobPtr = sqlite3_column_blob(stmt, 1) else { continue }
            let blobSize = Int(sqlite3_column_bytes(stmt, 1))
            guard blobSize > 0 else { continue }
            let fb = FBReader(data: Data(bytes: blobPtr, count: blobSize))
            guard let (tablePos, vtablePos, vtableSize) = fb.rootTable() else { continue }
            guard let foff = fb.fieldOffset(vtablePos: vtablePos, vtableSize: vtableSize, slot: FBReader.VT_TL_POINT_TO)
            else { continue }
            pointers[lineage] = fb.readInt64(at: tablePos + foff)
        }
        return pointers
    }

    /// Loaded lazily so modern databases (the common case) never pay for it: both
    /// tables are absent there and `hasTable` short-circuits to an empty dictionary
    /// on first touch.
    private lazy var legacyTextHistory: [Int64: [DTTextHistoryEntry]] = fetchTextHistory()
    private lazy var legacyTextLineagePointers: [Int64: Int64] = fetchTextLineagePointers()

    /// Rebuilds a prompt stored as a starting text plus a list of edits.
    /// Returns empty texts when the history has no entry at or before `edits`.
    /// Written to match the results of dtm, which reads the same older projects.
    static func resolveLegacyPrompt(
        lineage: Int64, edits: Int64,
        history: [Int64: [DTTextHistoryEntry]], pointers: [Int64: Int64]
    ) -> (positive: String, negative: String) {
        let source = pointers[lineage] ?? lineage
        guard let entry = latestEntry(in: history[source] ?? [], notAfter: edits) else {
            return ("", "")
        }

        // startEdits <= edits, so the wrapped difference is exact when read as unsigned.
        let editCount = Int(clamping: UInt64(bitPattern: edits &- entry.startEdits))

        // Character arrays keep positions stable: a String could merge neighbours after an edit.
        var positive = Array(entry.startPositiveText)
        var negative = Array(entry.startNegativeText)
        for modification in entry.modifications.prefix(editCount) {
            switch modification.type {
            case .positive: apply(modification, to: &positive)
            case .negative: apply(modification, to: &negative)
            }
        }
        return (String(positive), String(negative))
    }

    /// The entry with the largest `startEdits` that is not above `edits`; the first one on a tie.
    private static func latestEntry(
        in entries: [DTTextHistoryEntry], notAfter edits: Int64
    ) -> DTTextHistoryEntry? {
        var latest: DTTextHistoryEntry?
        for entry in entries where entry.startEdits <= edits {
            if let current = latest, current.startEdits >= entry.startEdits { continue }
            latest = entry
        }
        return latest
    }

    /// Replaces the modification's range with its text, limiting the range to what exists.
    private static func apply(_ modification: DTTextModification, to text: inout [Character]) {
        let start = min(max(modification.location, 0), text.count)
        let length = min(max(modification.length, 0), text.count - start)
        text.replaceSubrange(start..<(start + length), with: modification.text)
    }

    // MARK: - Grouping

    /// Row identity and clip membership for every row, newest first — the input the
    /// grouping needs and nothing more.
    ///
    /// This parses every blob in the table, which sounds expensive and isn't: the
    /// FlatBuffer is random-access, so reading two integers costs a vtable lookup
    /// each and no string decoding. It is paid once per database rather than per page.
    func fetchRowRefs() -> [DTRowRef] {
        guard let db = db else { return [] }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let sql = "SELECT rowid, p FROM tensorhistorynode ORDER BY rowid DESC"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }

        var refs: [DTRowRef] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let rowid = sqlite3_column_int64(stmt, 0)
            guard let blobPtr = sqlite3_column_blob(stmt, 1) else { continue }
            let blobSize = Int(sqlite3_column_bytes(stmt, 1))
            guard blobSize > 0 else { continue }
            let fb = FBReader(data: Data(bytes: blobPtr, count: blobSize))
            guard let (tablePos, vtablePos, vtableSize) = fb.rootTable() else { continue }
            func foff(_ slot: Int) -> Int? {
                fb.fieldOffset(vtablePos: vtablePos, vtableSize: vtableSize, slot: slot)
            }
            let rawClipId = foff(FBReader.VT_CLIP_ID).map { fb.readInt64(at: tablePos + $0) } ?? -1
            let index = foff(FBReader.VT_INDEX_IN_A_CLIP).map { Int(fb.readInt32(at: tablePos + $0)) } ?? 0
            refs.append(DTRowRef(rowid: rowid,
                                 clipId: rawClipId >= 0 ? rawClipId : nil,
                                 indexInClip: index))
        }
        return refs
    }

    /// Collapse rows into browser slots: one per still, one per clip.
    ///
    /// Pure and static so it can be tested without a database. Two properties matter
    /// and are easy to get wrong:
    ///   - **A clip occupies the position of its first-seen row.** `refs` arrives
    ///     newest-first, so a clip lands where its newest frame was, keeping the grid
    ///     in the order the user expects rather than jumping to wherever frame 0 sits.
    ///   - **The representative is frame 0**, the lowest `indexInClip` — that is the
    ///     frame Draw Things itself shows for a clip.
    static func collapseIntoSlots(_ refs: [DTRowRef]) -> [DTBrowserSlot] {
        var slots: [DTBrowserSlot] = []
        var clipPosition: [Int64: Int] = [:]      // clipId → index into `slots`
        var clipFrames: [Int64: [DTRowRef]] = [:]

        for ref in refs {
            guard let clipId = ref.clipId else {
                slots.append(.still(rowid: ref.rowid))
                continue
            }
            clipFrames[clipId, default: []].append(ref)
            if clipPosition[clipId] == nil {
                clipPosition[clipId] = slots.count
                // Placeholder; rewritten below once every frame is known.
                slots.append(.clip(clipId: clipId, representativeRowid: ref.rowid, frameRowids: []))
            }
        }

        for (clipId, position) in clipPosition {
            let frames = (clipFrames[clipId] ?? []).sorted { $0.indexInClip < $1.indexInClip }
            guard let first = frames.first else { continue }
            slots[position] = .clip(clipId: clipId,
                                    representativeRowid: first.rowid,
                                    frameRowids: frames.map(\.rowid))
        }
        return slots
    }

    /// Fully parse the rows a page of slots needs, keyed by rowid.
    func fetchEntries(rowids: [Int64]) -> [Int64: DTGenerationEntry] {
        guard let db = db, !rowids.isEmpty else { return [:] }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }

        let placeholders = Array(repeating: "?", count: rowids.count).joined(separator: ",")
        let sql = "SELECT rowid, __pk0, __pk1, p FROM tensorhistorynode WHERE rowid IN (\(placeholders))"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [:] }
        for (i, rowid) in rowids.enumerated() {
            sqlite3_bind_int64(stmt, Int32(i + 1), rowid)
        }

        var byRowid: [Int64: DTGenerationEntry] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            let rowid = sqlite3_column_int64(stmt, 0)
            let pk0 = sqlite3_column_int64(stmt, 1)
            let pk1 = sqlite3_column_int64(stmt, 2)
            guard let blobPtr = sqlite3_column_blob(stmt, 3) else { continue }
            let blobSize = Int(sqlite3_column_bytes(stmt, 3))
            guard blobSize > 0 else { continue }
            let blob = Data(bytes: blobPtr, count: blobSize)
            if let entry = parseEntry(rowid: rowid, lineage: pk0, logicalTime: pk1, blob: blob) {
                byRowid[rowid] = entry
            }
        }
        return byRowid
    }

    private enum ThumbnailTable: String {
        case half = "thumbnailhistoryhalfnode"
        case full = "thumbnailhistorynode"
    }

    func fetchThumbnail(previewId: Int64) -> NSImage? {
        guard previewId > 0 else { return nil }
        return queryThumbnailByPk0(table: .half, pk0: previewId)
            ?? queryThumbnailByPk0(table: .full, pk0: previewId)
    }

    /// Raw JPEG bytes for export. Prefers the full-size preview table (the grid
    /// uses the half-size one) and returns the stored bytes as-is — no re-encode.
    func fetchThumbnailJPEGData(previewId: Int64) -> Data? {
        guard previewId > 0 else { return nil }
        return queryThumbnailData(table: .full, pk0: previewId)
            ?? queryThumbnailData(table: .half, pk0: previewId)
    }

    // MARK: - Private

    private func parseEntry(rowid: Int64, lineage: Int64, logicalTime: Int64, blob: Data) -> DTGenerationEntry? {
        let fb = FBReader(data: blob)
        guard let (tablePos, vtablePos, vtableSize) = fb.rootTable() else { return nil }

        func foff(_ slot: Int) -> Int? {
            fb.fieldOffset(vtablePos: vtablePos, vtableSize: vtableSize, slot: slot)
        }

        let startWidth  = foff(FBReader.VT_START_WIDTH).map  { Int(fb.readUInt16(at: tablePos + $0)) } ?? 0
        let startHeight = foff(FBReader.VT_START_HEIGHT).map { Int(fb.readUInt16(at: tablePos + $0)) } ?? 0
        let seed        = foff(FBReader.VT_SEED).map         { fb.readUInt32(at: tablePos + $0) } ?? 0
        let steps       = foff(FBReader.VT_STEPS).map        { Int(fb.readUInt32(at: tablePos + $0)) } ?? 0
        let guidanceScale = foff(FBReader.VT_GUIDANCE_SCALE).map { fb.readFloat(at: tablePos + $0) } ?? 0
        let strength    = foff(FBReader.VT_STRENGTH).map     { fb.readFloat(at: tablePos + $0) } ?? 0
        let wallClockInt = foff(FBReader.VT_WALL_CLOCK).map  { fb.readInt64(at: tablePos + $0) } ?? 0
        let samplerByte  = foff(FBReader.VT_SAMPLER).map     { fb.readUInt8(at: tablePos + $0) } ?? 0
        let seedModeByte = foff(FBReader.VT_SEED_MODE).map   { fb.readUInt8(at: tablePos + $0) } ?? 0
        let previewId   = foff(FBReader.VT_PREVIEW_ID).map   { fb.readInt64(at: tablePos + $0) } ?? 0
        let tensorId    = foff(FBReader.VT_TENSOR_ID).map    { fb.readInt64(at: tablePos + $0) } ?? 0
        let rawScaleBy120 = foff(FBReader.VT_SCALE_FACTOR_BY_120).map { Int(fb.readInt32(at: tablePos + $0)) } ?? 120
        let scaleFactorBy120 = rawScaleBy120 > 0 ? rawScaleBy120 : 120
        let shift = foff(FBReader.VT_SHIFT).map { fb.readFloat(at: tablePos + $0) } ?? 1.0
        let resolutionDependentShift = foff(FBReader.VT_RESOLUTION_DEPENDENT_SHIFT)
            .map { fb.readUInt8(at: tablePos + $0) != 0 } ?? true
        // Was hardcoded to 0.3. Measured across 2698 rows in three databases the slot
        // is absent in every one, so the hardcode happened to be right for all real
        // data seen — but it was a lie waiting for the first non-default gamma
        // (spec §7.2, "benign today").
        let stochasticSamplingGamma = foff(FBReader.VT_STOCHASTIC_SAMPLING_GAMMA)
            .map { fb.readFloat(at: tablePos + $0) } ?? 0.3
        // -1 is Draw Things' "not a video" sentinel; normalise it away at the boundary.
        let rawClipId = foff(FBReader.VT_CLIP_ID).map { fb.readInt64(at: tablePos + $0) } ?? -1
        let clipId: Int64? = rawClipId >= 0 ? rawClipId : nil
        let indexInClip = foff(FBReader.VT_INDEX_IN_A_CLIP).map { Int(fb.readInt32(at: tablePos + $0)) } ?? 0
        let model      = foff(FBReader.VT_MODEL).flatMap          { fb.readString(tablePos: tablePos, fieldRelOffset: $0) } ?? ""
        var textPrompt = foff(FBReader.VT_TEXT_PROMPT).flatMap    { fb.readString(tablePos: tablePos, fieldRelOffset: $0) } ?? ""
        var negPrompt  = foff(FBReader.VT_NEG_TEXT_PROMPT).flatMap { fb.readString(tablePos: tablePos, fieldRelOffset: $0) } ?? ""
        let loras      = foff(FBReader.VT_LORAS).map { fb.readLoRAVector(tablePos: tablePos, fieldRelOffset: $0) } ?? []

        // Pre-2026 databases predate `text_prompt` entirely (the slot doesn't exist
        // in their vtable, not just an empty string) — fall back to replaying the
        // older edit-history chain. Same guard dtm uses: only when both are empty.
        if textPrompt.isEmpty, negPrompt.isEmpty,
           let editsOffset = foff(FBReader.VT_TEXT_EDITS),
           let lineageOffset = foff(FBReader.VT_TEXT_LINEAGE) {
            let edits = fb.readInt64(at: tablePos + editsOffset)
            let legacyLineage = fb.readInt64(at: tablePos + lineageOffset)
            if edits >= 0, legacyLineage >= 0 {
                let resolved = Self.resolveLegacyPrompt(lineage: legacyLineage, edits: edits,
                                                         history: legacyTextHistory,
                                                         pointers: legacyTextLineagePointers)
                textPrompt = resolved.positive
                negPrompt = resolved.negative
            }
        }

        let wallClock = Self.date(fromWallClock: wallClockInt)

        return DTGenerationEntry(
            id: rowid,
            lineage: lineage,
            logicalTime: logicalTime,
            previewId: previewId,
            tensorId: tensorId,
            scaleFactor: Float(scaleFactorBy120) / 120.0,
            prompt: textPrompt,
            negativePrompt: negPrompt,
            model: model,
            width: startWidth * 64,
            height: startHeight * 64,
            steps: steps,
            guidanceScale: guidanceScale,
            seed: seed,
            strength: strength,
            sampler: Self.samplerName(samplerByte),
            seedMode: Self.seedModeName(seedModeByte),
            shift: shift,
            resolutionDependentShift: resolutionDependentShift,
            stochasticSamplingGamma: stochasticSamplingGamma,
            wallClock: wallClock,
            loras: loras,
            clipId: clipId,
            indexInClip: indexInClip,
            thumbnail: nil
        )
    }

    private func queryThumbnailByPk0(table: ThumbnailTable, pk0: Int64) -> NSImage? {
        queryThumbnailData(table: table, pk0: pk0).flatMap { NSImage(data: $0) }
    }

    private func queryThumbnailData(table: ThumbnailTable, pk0: Int64) -> Data? {
        guard let db = db else { return nil }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let sql = "SELECT p FROM \(table.rawValue) WHERE __pk0 = ? LIMIT 1"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        sqlite3_bind_int64(stmt, 1, pk0)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        guard let blobPtr = sqlite3_column_blob(stmt, 0) else { return nil }
        let blobSize = Int(sqlite3_column_bytes(stmt, 0))
        guard blobSize > 0 else { return nil }
        return extractJPEGData(from: Data(bytes: blobPtr, count: blobSize))
    }

    private func extractJPEGData(from data: Data) -> Data? {
        guard data.count > 4 else { return nil }
        var jpegStart: Int?
        for i in 0..<(data.count - 1) {
            if data[i] == 0xFF && data[i + 1] == 0xD8 { jpegStart = i; break }
        }
        guard let start = jpegStart else { return nil }
        var jpegEnd: Int?
        for i in stride(from: data.count - 1, through: start + 2, by: -1) {
            if data[i] == 0xD9 && data[i - 1] == 0xFF { jpegEnd = i + 1; break }
        }
        guard let end = jpegEnd, end > start else { return nil }
        return Data(data[start..<end])
    }

    // MARK: - Clip audio

    /// A clip's soundtrack, straight out of the `tensors` table.
    ///
    /// Planar, not interleaved: all of channel 0's samples, then channel 1's.
    struct AudioTrack {
        let channels: Int
        let framesPerChannel: Int
        /// `channels * framesPerChannel` Float32 values, planar.
        let samples: Data
    }

    /// Draw Things stores a clip's audio as an fpzip-compressed Float32 tensor
    /// named `audio_<audioId>`, shaped [channels, samples]. Measured across every
    /// clip on this machine: always stereo, always Float32.
    func fetchAudio(audioId: Int64) -> AudioTrack? {
        guard let db, audioId > 0 else { return nil }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }

        let sql = "SELECT type, datatype, dim, data FROM tensors WHERE name = ? LIMIT 1"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        sqlite3_bind_text(stmt, 1, "audio_\(audioId)", -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }

        let typeCol = sqlite3_column_int64(stmt, 0)
        let datatype = sqlite3_column_int64(stmt, 1)
        guard let dimPtr = sqlite3_column_blob(stmt, 2) else { return nil }
        let dim = Data(bytes: dimPtr, count: Int(sqlite3_column_bytes(stmt, 2)))
        guard let dataPtr = sqlite3_column_blob(stmt, 3) else { return nil }
        let blob = Data(bytes: dataPtr, count: Int(sqlite3_column_bytes(stmt, 3)))

        // dim is 12 little-endian Int32; [0] = channels, [1] = samples per channel.
        guard dim.count >= 8 else { return nil }
        let channels = Int(dim.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 0, as: Int32.self) })
        let frames = Int(dim.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: Int32.self) })
        guard channels > 0, channels <= 8, frames > 0 else { return nil }

        guard let samples = DTTensorDecoder.decodeFloatBlob(blob,
                                                            typeCol: typeCol,
                                                            datatype: datatype,
                                                            elementCount: UInt(channels * frames))
        else { return nil }
        return AudioTrack(channels: channels, framesPerChannel: frames, samples: samples)
    }

    // MARK: - Full-size image tensor

    /// The full-resolution image behind one generation, as a 68-byte CCV header plus
    /// payload: the shape the DT gRPC client's `ImageHelpers.dtTensorToImage` decodes.
    ///
    /// **Why not the preview.** `thumbnailhistorynode` holds a JPEG Draw Things
    /// writes for its own browser, and it is often smaller than the image: across
    /// two archived projects, 4,555 of 6,321 were downscaled (a 4096×2304 render
    /// keeps a 1024×576 preview). The pixels themselves are the `tensors` row.
    ///
    /// **Finding that row.** `TensorHistoryNode.tensor_id` is 0 on every row
    /// measured, so it is only a fallback for old projects. The link is the
    /// `tensordata` table: one row per canvas *piece* (`__pk0` lineage, `__pk1`
    /// logical time, `__pk2` piece index), with the tensor id mirrored into the
    /// index table `tensordata__f20`. About half of all generations have more than
    /// one piece (205,895 of 414,120 across 304 projects) — an earlier canvas
    /// region, a lower-resolution pass before an upscale, an outpaint band.
    /// The image *this* generation produced is the **last piece that has a
    /// tensor**: Draw Things' own stored preview matches that piece, exactly or
    /// by aspect ratio, on every multi-piece generation measured except a handful
    /// of masked canvas edits, whose preview is a composite of several pieces.
    ///
    /// Returns nil when the row is missing or is not a plain RGB image (NHWC
    /// Float16 [1, H, W, 3] — every image row measured is, video frames included),
    /// so the caller can fall back to the stored preview.
    func fetchFullSizeImageTensor(lineage: Int64, logicalTime: Int64, legacyTensorId: Int64) -> Data? {
        guard let db else { return nil }

        var key: String?
        if hasTable(named: "tensordata"), hasTable(named: "tensordata__f20") {
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            let sql = """
                SELECT f.f20 FROM tensordata t
                JOIN tensordata__f20 f ON f.rowid = t.rowid
                WHERE t.__pk0 = ? AND t.__pk1 = ? AND f.f20 > 0
                ORDER BY t.__pk2 DESC LIMIT 1
                """
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_int64(stmt, 1, lineage)
                sqlite3_bind_int64(stmt, 2, logicalTime)
                if sqlite3_step(stmt) == SQLITE_ROW {
                    key = "tensor_history_\(sqlite3_column_int64(stmt, 0))"
                }
            }
        }
        if key == nil, legacyTensorId > 0 { key = "tensor_history_\(legacyTensorId)" }
        guard let key else { return nil }

        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let sql = "SELECT type, format, datatype, dim, data FROM tensors WHERE name = ? LIMIT 1"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        sqlite3_bind_text(stmt, 1, key, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }

        let type = UInt64(bitPattern: sqlite3_column_int64(stmt, 0))
        let format = UInt32(truncatingIfNeeded: sqlite3_column_int64(stmt, 1))
        let datatype = UInt32(truncatingIfNeeded: sqlite3_column_int64(stmt, 2))
        guard let dimPtr = sqlite3_column_blob(stmt, 3), sqlite3_column_bytes(stmt, 3) >= 48,
              let dataPtr = sqlite3_column_blob(stmt, 4) else { return nil }
        let dimData = Data(bytes: dimPtr, count: 48)
        var shape = [UInt32](repeating: 0, count: 12)
        dimData.withUnsafeBytes { raw in
            for i in 0..<12 { shape[i] = UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: 4 * i, as: UInt32.self)) }
        }
        // NHWC (2), Float16 (0x20000), [1, H, W, 3] — anything else is not an image.
        guard format == 2, datatype & 0xFFFF_FFFF == 0x20000,
              shape[0] == 1, shape[1] > 0, shape[2] > 0, shape[3] == 3, shape[4] == 0 else { return nil }

        var header = Data(capacity: 68)
        for word in [UInt32(truncatingIfNeeded: type >> 32), UInt32(truncatingIfNeeded: type),
                     format, datatype, 0] + shape {
            withUnsafeBytes(of: word.littleEndian) { header.append(contentsOf: $0) }
        }
        header.append(Data(bytes: dataPtr, count: Int(sqlite3_column_bytes(stmt, 4))))
        return header
    }

    // MARK: - Wall Clock

    /// Any `wall_clock` at or above this is microseconds; below it, seconds.
    ///
    /// The two units are six orders of magnitude apart and this sits in the empty
    /// middle, so it cannot misread a real value: read as seconds it is the year
    /// 33658, and read as microseconds it is 1970-01-12. Neither is a generation.
    /// Measured range across 32 real databases and 64,452 rows: seconds top out at
    /// 1.73e9 (Oct 2024), microseconds start at 1.78e15 (Jul 2026).
    static let wallClockMicrosecondFloor: Int64 = 1_000_000_000_000

    /// Draw Things changed this field's unit in place.
    ///
    /// Up to 2025-05-16 it wrote `Int64(Date().timeIntervalSince1970)` — whole
    /// seconds. From `fbe34f8` ("Make sure wall clock has a bit more precision")
    /// it writes `Int64(Date().timeIntervalSince1970 * 1_000_000)`, and adds the
    /// batch index so images in one batch keep their order. Both units therefore
    /// exist in the wild, and reading everything as seconds put every recent
    /// render half a million years in the future.
    ///
    /// **Per row, not per database.** No database observed actually mixes the two
    /// — 9 are all-seconds, 23 all-microseconds — but one written either side of
    /// that release would, and disambiguating by magnitude costs nothing.
    static func date(fromWallClock raw: Int64) -> Date {
        guard raw > 0 else { return .distantPast }
        return raw >= wallClockMicrosecondFloor
            ? Date(timeIntervalSince1970: TimeInterval(raw) / 1_000_000)
            : Date(timeIntervalSince1970: TimeInterval(raw))
    }

    // MARK: - Enum Lookups

    static func samplerName(_ value: UInt8) -> String {
        switch value {
        case 0:  return "DPM++ 2M Karras"
        case 1:  return "Euler A"
        case 2:  return "DDIM"
        case 3:  return "PLMS"
        case 4:  return "DPM++ SDE Karras"
        case 5:  return "UniPC"
        case 6:  return "LCM"
        case 7:  return "Euler A Substep"
        case 8:  return "DPM++ SDE Substep"
        case 9:  return "TCD"
        case 10: return "Euler A Trailing"
        case 11: return "DPM++ SDE Trailing"
        case 12: return "DPM++ 2M AYS"
        case 13: return "Euler A AYS"
        case 14: return "DPM++ SDE AYS"
        case 15: return "DPM++ 2M Trailing"
        case 16: return "DDIM Trailing"
        case 17: return "UniPC Trailing"
        case 18: return "UniPC AYS"
        case 19: return "TCD Trailing"
        default: return "Unknown (\(value))"
        }
    }

    static func seedModeName(_ value: UInt8) -> String {
        switch value {
        case 0: return "Legacy"
        case 1: return "Torch CPU"
        case 2: return "Scale Alike"
        case 3: return "Nvidia GPU"
        default: return "Unknown"
        }
    }

    // MARK: - Delete

    static func deleteEntry(rowid: Int64, previewId: Int64, from fileURL: URL) throws {
        var writeDb: OpaquePointer?
        let openResult = sqlite3_open_v2(fileURL.path, &writeDb, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX, nil)
        guard openResult == SQLITE_OK, writeDb != nil else {
            let code = sqlite3_errcode(writeDb)
            sqlite3_close(writeDb)
            throw (code == SQLITE_BUSY || code == SQLITE_LOCKED)
                ? DTProjectDatabaseError.databaseLocked
                : DTProjectDatabaseError.cannotOpen("SQLite error \(openResult)")
        }
        defer { sqlite3_close(writeDb) }

        let beginResult = sqlite3_exec(writeDb, "BEGIN IMMEDIATE", nil, nil, nil)
        if beginResult == SQLITE_BUSY || beginResult == SQLITE_LOCKED {
            throw DTProjectDatabaseError.databaseLocked
        }
        guard beginResult == SQLITE_OK else {
            throw DTProjectDatabaseError.deleteFailed("Could not begin transaction (code \(beginResult))")
        }

        var deleteOk = false
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(writeDb, "DELETE FROM tensorhistorynode WHERE rowid = ?", -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_int64(stmt, 1, rowid)
            deleteOk = sqlite3_step(stmt) == SQLITE_DONE
        }
        sqlite3_finalize(stmt)

        if previewId > 0 {
            for table in ["thumbnailhistoryhalfnode", "thumbnailhistorynode"] {
                var tStmt: OpaquePointer?
                if sqlite3_prepare_v2(writeDb, "DELETE FROM \(table) WHERE __pk0 = ?", -1, &tStmt, nil) == SQLITE_OK {
                    sqlite3_bind_int64(tStmt, 1, previewId)
                    sqlite3_step(tStmt)
                }
                sqlite3_finalize(tStmt)
            }
        }

        if deleteOk {
            sqlite3_exec(writeDb, "COMMIT", nil, nil, nil)
        } else {
            sqlite3_exec(writeDb, "ROLLBACK", nil, nil, nil)
            throw DTProjectDatabaseError.deleteFailed("Row not found or could not be deleted")
        }
    }
}
