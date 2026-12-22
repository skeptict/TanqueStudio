//
//  RenderLedgerStore.swift
//  TanqueStudio
//
//  The ledger's file: append-only JSONL beside request_log.txt, plus small
//  thumbnails. Deliberately NOT SwiftData — the main store is shared with the
//  installed app (same bundle ID), and `TanqueStudioApp` wipes that store when it
//  fails to open, so a schema change made by a test build could cost the user
//  their library. A file the old app never reads can't hurt it.
//

import Foundation

nonisolated struct RenderLedgerStore: Sendable {
    let folder: URL

    /// Renders kept. Older rows drop off when the file is compacted.
    static let rowCap = 1000
    /// Compact only once the file is this far past the cap, so a launch at 1,001 rows
    /// doesn't rewrite the whole file every time.
    static let compactionSlack = 200

    var fileURL: URL { folder.appendingPathComponent("ledger.jsonl") }
    var thumbsFolder: URL { folder.appendingPathComponent("thumbs", isDirectory: true) }

    static var defaultFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("TanqueStudio", isDirectory: true)
            .appendingPathComponent("RenderLedger", isDirectory: true)
    }

    // MARK: Coding

    static func makeEncoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .custom { date, encoder in
            var c = encoder.singleValueContainer()
            try c.encode(isoFormatter().string(from: date))
        }
        return e
    }

    static func makeDecoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer()
            let s = try c.decode(String.self)
            guard let date = isoFormatter().date(from: s) else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "Bad date \(s)")
            }
            return date
        }
        return d
    }

    private static func isoFormatter() -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }

    /// One line, newline-terminated.
    static func encode(_ line: LedgerLine) throws -> Data {
        var data = try makeEncoder().encode(line)
        data.append(0x0A)
        return data
    }

    /// Every line that decodes. A torn last line (a crash mid-append) or one written by
    /// a newer build is skipped rather than costing the whole ledger.
    static func decodeLines(_ data: Data) -> [LedgerLine] {
        let decoder = makeDecoder()
        return data.split(separator: 0x0A, omittingEmptySubsequences: true).compactMap {
            try? decoder.decode(LedgerLine.self, from: Data($0))
        }
    }

    /// Rows in file order (oldest first), with output lines folded onto their rows.
    static func fold(_ lines: [LedgerLine]) -> [LedgerRow] {
        var rows: [LedgerRow] = []
        var index: [UUID: Int] = [:]
        for line in lines {
            switch line {
            case .row(let row):
                if let i = index[row.id] { rows[i] = row } else {
                    index[row.id] = rows.count
                    rows.append(row)
                }
            case .output(let id, let path):
                guard let i = index[id], !rows[i].outputs.contains(path) else { continue }
                rows[i].outputs.append(path)
            }
        }
        return rows
    }

    // MARK: File

    func append(_ data: Data) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        } else {
            try data.write(to: fileURL)
        }
    }

    /// Oldest first. Empty if there's no file yet.
    func load() -> [LedgerRow] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return Self.fold(Self.decodeLines(data))
    }

    /// Keeps the newest `cap` rows, rewriting the file atomically, and removes
    /// thumbnails no kept row points at. Everything touched is inside `folder`.
    /// Returns the kept rows, oldest first.
    @discardableResult
    func compact(_ rows: [LedgerRow], cap: Int = RenderLedgerStore.rowCap) throws -> [LedgerRow] {
        let kept = Array(rows.suffix(cap))
        var data = Data()
        for row in kept { data.append(try Self.encode(.row(row))) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: fileURL, options: .atomic)

        let keep = Set(kept.compactMap(\.thumbnail))
        if let names = try? FileManager.default.contentsOfDirectory(atPath: thumbsFolder.path) {
            for name in names where !keep.contains(name) {
                try? FileManager.default.removeItem(at: thumbsFolder.appendingPathComponent(name))
            }
        }
        return kept
    }

    /// Loads, compacting first if the file has grown well past the cap.
    func loadCompactingIfNeeded() -> [LedgerRow] {
        let rows = load()
        guard rows.count > Self.rowCap + Self.compactionSlack else { return rows }
        return (try? compact(rows)) ?? Array(rows.suffix(Self.rowCap))
    }

    func writeThumbnail(_ data: Data, id: UUID) -> String? {
        let name = "\(id.uuidString).jpg"
        do {
            try FileManager.default.createDirectory(at: thumbsFolder, withIntermediateDirectories: true)
            try data.write(to: thumbsFolder.appendingPathComponent(name), options: .atomic)
            return name
        } catch {
            return nil
        }
    }

    /// Deletes every row and thumbnail. Both live in the ledger's own folder; saved
    /// images are elsewhere and only pointed at, so they stay.
    func clear() throws {
        let fm = FileManager.default
        for url in [fileURL, thumbsFolder] where fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
        }
    }

    func thumbnailURL(_ name: String) -> URL {
        thumbsFolder.appendingPathComponent(name)
    }
}
