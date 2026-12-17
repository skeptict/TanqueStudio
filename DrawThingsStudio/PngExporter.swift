//
//  PngExporter.swift
//  TanqueStudio
//
//  SPIKE (feature/png-export-spike): full-size PNG export straight from a Draw Things
//  project's stored tensors. Not the finished feature.
//
//  Draw Things keeps each image in the project's `tensors` table under
//  `tensor_history_<tensorId>`:
//
//      name TEXT, type INTEGER, format INTEGER, datatype INTEGER, dim BLOB, data BLOB
//
//  `type` carries the codec in its high 32 bits (0 raw, 0x217 zip, 0xf7217 fpzip) and
//  the memory type in its low 32; `dim` is twelve little-endian Int32s; `data` is the
//  (possibly compressed) payload. Those are exactly the fields of the 68-byte CCV tensor
//  header Draw Things puts in front of tensors it sends over gRPC, so rebuilding that
//  header lets the DT gRPC client's own decoder (`ImageHelpers.dtTensorToImage`, MIT)
//  do the decompression and the -1...1 → 0...255 conversion. No new dependency.
//
//  The project is only ever opened read-only; it is never written.
//

import Foundation
import ImageIO
import SQLite3
import UniformTypeIdentifiers
import DrawThingsClient

nonisolated enum PngExporter {

    nonisolated struct TensorInfo: Sendable, CustomStringConvertible {
        let key: String
        let codec: UInt32
        let memoryType: UInt32
        let format: Int32
        let datatype: Int32
        let dims: [Int32]
        let payloadBytes: Int

        var shape: [Int32] { Array(dims.prefix { $0 != 0 }) }
        var codecName: String {
            switch codec {
            case 0: return "raw"
            case 0x217: return "zip"
            case 0xf7217: return "fpzip"
            default: return "0x" + String(codec, radix: 16)
            }
        }
        var datatypeName: String {
            switch datatype {
            case 0x20000: return "f16"
            case 0x04000: return "f32"
            case 0x10000: return "f64"
            default: return "0x" + String(datatype, radix: 16)
            }
        }
        var formatName: String { format == 2 ? "NHWC" : format == 1 ? "NCHW" : "fmt\(format)" }
        /// A still image as Draw Things stores it: NHWC (1, H, W, 3), Float16.
        var isRGBImage: Bool {
            format == 2 && datatype == 0x20000 && shape.count == 4 && shape[0] == 1 && shape[3] == 3
        }
        var description: String {
            "\(key) shape=\(shape) \(formatName) \(datatypeName) \(codecName) \(payloadBytes) bytes"
        }
    }

    nonisolated struct Report: Sendable, CustomStringConvertible {
        let info: TensorInfo
        let readSeconds: Double
        let decodeSeconds: Double
        let writeSeconds: Double
        let output: URL?
        let note: String?

        var description: String {
            let t = { (s: Double) in String(format: "%.3fs", s) }
            return "\(info) read=\(t(readSeconds)) decode=\(t(decodeSeconds)) write=\(t(writeSeconds))"
                + (output.map { " -> \($0.lastPathComponent)" } ?? "")
                + (note.map { " [\($0)]" } ?? "")
        }
    }

    nonisolated enum ExportError: LocalizedError {
        case cannotOpen(String)
        case missingTensor(String)
        case pngWriteFailed(URL)

        var errorDescription: String? {
            switch self {
            case .cannotOpen(let m): return "Could not open project: \(m)"
            case .missingTensor(let k): return "No tensor stored under \(k)"
            case .pngWriteFailed(let u): return "Could not write PNG to \(u.path)"
            }
        }
    }

    /// Exports each of `tensorIds` from `projectURL` into `outputDirectory`.
    static func export(
        projectURL: URL, tensorIds: [Int64], outputDirectory: URL, baseName: String
    ) throws -> [Report] {
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let db = try openReadOnly(projectURL)
        defer { sqlite3_close(db) }

        var reports: [Report] = []
        for (index, tensorId) in tensorIds.enumerated() {
            let key = "tensor_history_\(tensorId)"
            let readStart = CFAbsoluteTimeGetCurrent()
            guard let (info, blob) = readTensor(db, key: key) else { throw ExportError.missingTensor(key) }
            let readSeconds = CFAbsoluteTimeGetCurrent() - readStart

            guard info.isRGBImage else {
                reports.append(Report(info: info, readSeconds: readSeconds, decodeSeconds: 0,
                                      writeSeconds: 0, output: nil,
                                      note: "not an NHWC 1×H×W×3 f16 image, skipped"))
                continue
            }
            let decodeStart = CFAbsoluteTimeGetCurrent()
            let image = try ImageHelpers.dtTensorToImage(blob)
            var rect = CGRect(origin: .zero, size: image.size)
            guard let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else {
                throw ExportError.pngWriteFailed(outputDirectory)
            }
            let decodeSeconds = CFAbsoluteTimeGetCurrent() - decodeStart

            let writeStart = CFAbsoluteTimeGetCurrent()
            let name = tensorIds.count == 1 ? "\(baseName).png" : String(format: "\(baseName)-%04d.png", index)
            let url = outputDirectory.appendingPathComponent(name)
            try writePNG(cg, to: url)
            let writeSeconds = CFAbsoluteTimeGetCurrent() - writeStart

            reports.append(Report(info: info, readSeconds: readSeconds, decodeSeconds: decodeSeconds,
                                  writeSeconds: writeSeconds, output: url,
                                  note: "\(cg.width)×\(cg.height)"))
        }
        return reports
    }

    // MARK: - SQLite

    /// Read-only, never writing. `immutable=1` as a fallback, the same as
    /// `DTProjectDatabase`, for projects whose WAL/-shm can't be touched.
    private static func openReadOnly(_ url: URL) throws -> OpaquePointer {
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        if sqlite3_open_v2(url.path, &db, flags, nil) == SQLITE_OK, let db,
           sqlite3_exec(db, "SELECT 1 FROM tensors LIMIT 1", nil, nil, nil) == SQLITE_OK {
            return db
        }
        if let db { sqlite3_close(db) }
        db = nil
        let escaped = url.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? url.path
        guard sqlite3_open_v2("file://\(escaped)?immutable=1", &db, flags | SQLITE_OPEN_URI, nil) == SQLITE_OK,
              let db
        else { throw ExportError.cannotOpen(url.lastPathComponent) }
        return db
    }

    /// The row's header fields, plus the row rebuilt as a gRPC-style CCV tensor blob:
    /// [codec, memType, format, datatype, reserved, dim[12]] (17 × UInt32) + payload.
    private static func readTensor(_ db: OpaquePointer, key: String) -> (TensorInfo, Data)? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT type, format, datatype, dim, data FROM tensors WHERE name = ?",
                                 -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, key, -1, transient)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }

        let type = UInt64(bitPattern: sqlite3_column_int64(stmt, 0))
        let format = Int32(sqlite3_column_int(stmt, 1))
        let datatype = Int32(sqlite3_column_int(stmt, 2))
        var dims = [Int32](repeating: 0, count: 12)
        if let p = sqlite3_column_blob(stmt, 3) {
            let n = min(Int(sqlite3_column_bytes(stmt, 3)) / 4, 12)
            for i in 0..<n { dims[i] = Int32(littleEndian: p.loadUnaligned(fromByteOffset: i * 4, as: Int32.self)) }
        }
        let payloadCount = Int(sqlite3_column_bytes(stmt, 4))
        let info = TensorInfo(key: key, codec: UInt32(truncatingIfNeeded: type >> 32),
                              memoryType: UInt32(truncatingIfNeeded: type), format: format,
                              datatype: datatype, dims: dims, payloadBytes: payloadCount)

        var header: [UInt32] = [info.codec, info.memoryType, UInt32(bitPattern: format),
                                UInt32(bitPattern: datatype), 0]
        header += dims.map { UInt32(bitPattern: $0) }
        var blob = header.map(\.littleEndian).withUnsafeBytes { Data($0) }
        if let p = sqlite3_column_blob(stmt, 4) { blob.append(p.assumingMemoryBound(to: UInt8.self), count: payloadCount) }
        return (info, blob)
    }

    /// The image tensor ids behind one history node, in piece order.
    ///
    /// `TensorHistoryNode.tensor_id` is a legacy field — 0 on every row of the
    /// projects measured. Draw Things now links a node (lineage, logical_time) to
    /// its pixels through the `tensordata` table: one row per canvas piece
    /// (`__pk2` = index), each with x/y/width/height and its own tensor_id, which
    /// dflat also mirrors into the `tensordata__f20` index table. Every node
    /// measured had exactly one piece; more would need compositing at x/y.
    static func tensorIds(projectURL: URL, lineage: Int64, logicalTime: Int64, legacyTensorId: Int64) -> [Int64] {
        guard let db = try? openReadOnly(projectURL) else { return legacyTensorId > 0 ? [legacyTensorId] : [] }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        let sql = "SELECT f.f20 FROM tensordata t JOIN tensordata__f20 f ON f.rowid = t.rowid "
            + "WHERE t.__pk0 = ? AND t.__pk1 = ? ORDER BY t.__pk2"
        var ids: [Int64] = []
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_int64(stmt, 1, lineage)
            sqlite3_bind_int64(stmt, 2, logicalTime)
            while sqlite3_step(stmt) == SQLITE_ROW {
                let id = sqlite3_column_int64(stmt, 0)
                if id > 0 { ids.append(id) }
            }
        }
        sqlite3_finalize(stmt)
        return ids.isEmpty && legacyTensorId > 0 ? [legacyTensorId] : ids
    }

    /// The raw `tensors` columns for one key, for comparing decoders.
    static func rawColumns(projectURL: URL, key: String)
        -> (type: Int64, datatype: Int64, dim: Data, data: Data)?
    {
        guard let db = try? openReadOnly(projectURL) else { return nil }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT type, datatype, dim, data FROM tensors WHERE name = ?",
                                 -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, key, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        guard sqlite3_step(stmt) == SQLITE_ROW,
              let dimPtr = sqlite3_column_blob(stmt, 2), let dataPtr = sqlite3_column_blob(stmt, 3)
        else { return nil }
        return (sqlite3_column_int64(stmt, 0), sqlite3_column_int64(stmt, 1),
                Data(bytes: dimPtr, count: Int(sqlite3_column_bytes(stmt, 2))),
                Data(bytes: dataPtr, count: Int(sqlite3_column_bytes(stmt, 3))))
    }

    private static func writePNG(_ image: CGImage, to url: URL) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw ExportError.pngWriteFailed(url) }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw ExportError.pngWriteFailed(url) }
    }
}
