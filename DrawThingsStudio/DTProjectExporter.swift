//
//  DTProjectExporter.swift
//  TanqueStudio
//
//  Clean, compacted copies of whole Draw Things project databases.
//
//  The original is only ever opened read-only. `VACUUM INTO` writes a fresh,
//  defragmented database that already includes anything still sitting in the
//  source's -wal file, so the copy is one self-contained .sqlite3.
//

import Foundation
import SQLite3

/// One project's outcome, for the summary sheet.
struct DTProjectExportResult: Identifiable, Sendable {
    let id = UUID()
    let projectName: String
    /// The .sqlite3 plus its -wal, which is what the copy has to absorb.
    let originalBytes: Int64
    var exportedBytes: Int64?
    /// Set when a clash forced a " (2)"-style name.
    var exportedFileName: String?
    /// True when the read-only open failed and the temp-copy route was used.
    var usedTempCopy = false
    /// nil means OK.
    var error: String?
}

nonisolated enum DTProjectExporter {

    static func exportFolderName(for date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return "DT-export-\(f.string(from: date))"
    }

    /// `name`, or `name (2)`, `name (3)`… — the first that does not exist in `dir`.
    /// Extension stays on the end: `Project (2).sqlite3`.
    static func uniqueURL(named name: String, in dir: URL) -> URL {
        let fm = FileManager.default
        let first = dir.appendingPathComponent(name)
        if !fm.fileExists(atPath: first.path) { return first }
        let ext = (name as NSString).pathExtension
        let base = (name as NSString).deletingPathExtension
        var n = 2
        while true {
            let candidate = ext.isEmpty ? "\(base) (\(n))" : "\(base) (\(n)).\(ext)"
            let url = dir.appendingPathComponent(candidate)
            if !fm.fileExists(atPath: url.path) { return url }
            n += 1
        }
    }

    /// Exports one project into `folder`. Never writes to, vacuums or deletes the source.
    static func export(source: URL, into folder: URL) -> DTProjectExportResult {
        let walURL = URL(fileURLWithPath: source.path + "-wal")
        var result = DTProjectExportResult(
            projectName: source.deletingPathExtension().lastPathComponent,
            originalBytes: fileSize(source) + fileSize(walURL)
        )
        let dest = uniqueURL(named: source.lastPathComponent, in: folder)

        var outcome = vacuum(from: source, readOnly: true, into: dest)
        if case .failure(let err) = outcome, err.isFileAccess {
            // A failed VACUUM INTO can leave a partial output behind; the name was
            // unused a moment ago, so this file can only be ours.
            try? FileManager.default.removeItem(at: dest)
            result.usedTempCopy = true
            outcome = vacuumViaTempCopy(source: source, into: dest)
        }

        switch outcome {
        case .failure(let err):
            try? FileManager.default.removeItem(at: dest)
            result.error = err.message
            return result
        case .success:
            break
        }

        result.exportedBytes = fileSize(dest)
        if dest.lastPathComponent != source.lastPathComponent {
            result.exportedFileName = dest.lastPathComponent
        }
        if let problem = quickCheck(dest) {
            // The copy stays on disk so it can be inspected; the summary flags it.
            result.error = "quick_check failed: \(problem)"
        }
        return result
    }

    // MARK: - SQLite

    struct SQLiteError: Error {
        let code: Int32      // extended result code
        let message: String

        /// Errors that mean "could not get at the file or its -wal/-shm", where a
        /// private copy may succeed. Corruption and the like are not retried.
        var isFileAccess: Bool {
            switch code & 0xff {
            case SQLITE_CANTOPEN, SQLITE_READONLY, SQLITE_IOERR, SQLITE_PERM, SQLITE_BUSY:
                return true
            default:
                return false
            }
        }
    }

    private static func vacuum(from source: URL, readOnly: Bool, into dest: URL) -> Result<Void, SQLiteError> {
        var db: OpaquePointer?
        let flags = (readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE) | SQLITE_OPEN_NOMUTEX
        let openCode = sqlite3_open_v2(source.path, &db, flags, nil)
        defer { sqlite3_close(db) }
        guard openCode == SQLITE_OK, let db else {
            return .failure(error(db, fallbackCode: openCode, context: "open"))
        }
        sqlite3_extended_result_codes(db, 1)
        sqlite3_busy_timeout(db, 5_000)

        // VACUUM INTO takes an expression, so the path binds as a parameter and
        // needs no quoting — a project name with an apostrophe is fine.
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "VACUUM INTO ?", -1, &stmt, nil) == SQLITE_OK else {
            return .failure(error(db, context: "prepare"))
        }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, dest.path, -1, transient)
        let step = sqlite3_step(stmt)
        guard step == SQLITE_DONE else {
            return .failure(error(db, fallbackCode: step, context: "VACUUM INTO"))
        }
        return .success(())
    }

    /// Copies the .sqlite3 with its -wal and -shm into a private temp folder,
    /// vacuums from there, then deletes the temp folder.
    private static func vacuumViaTempCopy(source: URL, into dest: URL) -> Result<Void, SQLiteError> {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("DT-export-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }
        do {
            try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
            let tempDB = tempDir.appendingPathComponent(source.lastPathComponent)
            try fm.copyItem(at: source, to: tempDB)
            for suffix in ["-wal", "-shm"] {
                let side = URL(fileURLWithPath: source.path + suffix)
                if fm.fileExists(atPath: side.path) {
                    try fm.copyItem(at: side, to: URL(fileURLWithPath: tempDB.path + suffix))
                }
            }
            // Read-write on the private copy so SQLite can replay its WAL.
            return vacuum(from: tempDB, readOnly: false, into: dest)
        } catch {
            return .failure(SQLiteError(code: SQLITE_CANTOPEN,
                                        message: "Could not copy to a temp folder: \(error.localizedDescription)"))
        }
    }

    /// nil when the copy is healthy, otherwise what quick_check said.
    private static func quickCheck(_ url: URL) -> String? {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK, let db else {
            return "could not open the copy"
        }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "PRAGMA quick_check", -1, &stmt, nil) == SQLITE_OK else {
            return String(cString: sqlite3_errmsg(db))
        }
        var lines: [String] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW {
                if let text = sqlite3_column_text(stmt, 0) { lines.append(String(cString: text)) }
            } else if rc == SQLITE_DONE {
                break
            } else {
                return String(cString: sqlite3_errmsg(db))
            }
        }
        if lines == ["ok"] { return nil }
        let shown = lines.prefix(3).joined(separator: "; ")
        return lines.count > 3 ? "\(shown) (+\(lines.count - 3) more)" : (shown.isEmpty ? "no result" : shown)
    }

    private static func error(_ db: OpaquePointer?, fallbackCode: Int32 = SQLITE_ERROR, context: String) -> SQLiteError {
        let code = db.map { sqlite3_extended_errcode($0) } ?? fallbackCode
        let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? String(cString: sqlite3_errstr(fallbackCode))
        return SQLiteError(code: code, message: "\(context): \(msg) (\(code))")
    }

    static func fileSize(_ url: URL) -> Int64 {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs?[.size] as? NSNumber)?.int64Value ?? 0
    }
}
