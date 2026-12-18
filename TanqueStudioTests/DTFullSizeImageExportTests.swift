//
//  DTFullSizeImageExportTests.swift
//  TanqueStudioTests
//
//  Full-size PNG export, against a synthetic project built in the real schema:
//  `tensors`, `tensordata` and its `tensordata__f20` index table, exactly as
//  Draw Things creates them. The tensors are a few raw (codec 0) Float16 pixels,
//  so no real image is needed — and none is checked in.
//

import AppKit
import SQLite3
import XCTest
@testable import Tanque_Studio

final class DTFullSizeImageExportTests: XCTestCase {

    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("dt-fullsize-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - Float16 values in Draw Things' -1…1 range

    private static let black: UInt16 = 0xBC00   // -1.0 → 0
    private static let white: UInt16 = 0x3C00   //  1.0 → 255
    private static let mid: UInt16 = 0x0000     //  0.0 → ~128

    // MARK: - Building a project

    private struct Tensor {
        var id: Int64
        var width: Int32
        var height: Int32
        var channels: Int32 = 3
        var format: Int64 = 2             // NHWC
        var datatype: Int64 = 0x20000     // Float16
        /// NHWC, row-major from the top-left.
        var pixels: [UInt16]
    }

    private struct Piece {
        var lineage: Int64
        var logicalTime: Int64
        var index: Int64
        var tensorId: Int64
    }

    private func makeProject(tensors: [Tensor], pieces: [Piece]?) throws -> URL {
        let url = folder.appendingPathComponent("project-\(UUID().uuidString).sqlite3")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }

        func exec(_ sql: String) {
            XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, sql)
        }
        exec("CREATE TABLE tensors (name TEXT, type INTEGER, format INTEGER, datatype INTEGER, dim BLOB, data BLOB, PRIMARY KEY (name))")
        if let pieces {
            exec("CREATE TABLE tensordata (rowid INTEGER PRIMARY KEY AUTOINCREMENT, __pk0 INTEGER, __pk1 INTEGER, __pk2 INTEGER, p BLOB, UNIQUE(__pk0, __pk1, __pk2))")
            exec("CREATE TABLE tensordata__f20 (rowid INTEGER PRIMARY KEY, f20 INTEGER)")
            for (n, piece) in pieces.enumerated() {
                let rowid = n + 1
                exec("INSERT INTO tensordata (rowid, __pk0, __pk1, __pk2, p) VALUES (\(rowid), \(piece.lineage), \(piece.logicalTime), \(piece.index), x'00')")
                exec("INSERT INTO tensordata__f20 (rowid, f20) VALUES (\(rowid), \(piece.tensorId))")
            }
        }

        for tensor in tensors {
            var dims = [Int32](repeating: 0, count: 12)
            dims[0] = 1; dims[1] = tensor.height; dims[2] = tensor.width; dims[3] = tensor.channels
            let dimData = dims.withUnsafeBufferPointer { Data(buffer: $0) }
            let pixelData = tensor.pixels.withUnsafeBufferPointer { Data(buffer: $0) }
            var stmt: OpaquePointer?
            XCTAssertEqual(sqlite3_prepare_v2(db, "INSERT INTO tensors VALUES (?, ?, ?, ?, ?, ?)", -1, &stmt, nil), SQLITE_OK)
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            sqlite3_bind_text(stmt, 1, "tensor_history_\(tensor.id)", -1, transient)
            sqlite3_bind_int64(stmt, 2, 0)                    // codec 0: raw
            sqlite3_bind_int64(stmt, 3, tensor.format)
            sqlite3_bind_int64(stmt, 4, tensor.datatype)
            _ = dimData.withUnsafeBytes { sqlite3_bind_blob(stmt, 5, $0.baseAddress, Int32($0.count), transient) }
            _ = pixelData.withUnsafeBytes { sqlite3_bind_blob(stmt, 6, $0.baseAddress, Int32($0.count), transient) }
            XCTAssertEqual(sqlite3_step(stmt), SQLITE_DONE)
            sqlite3_finalize(stmt)
        }
        return url
    }

    private func entry(lineage: Int64 = 1, logicalTime: Int64 = 5, tensorId: Int64 = 0,
                       prompt: String = "", seed: UInt32 = 0) -> DTGenerationEntry {
        DTGenerationEntry(id: 1, lineage: lineage, logicalTime: logicalTime, previewId: 0,
                          tensorId: tensorId, scaleFactor: 1, prompt: prompt,
                          negativePrompt: "blurry", model: "test_model_q6p.ckpt",
                          width: 1024, height: 576, steps: 8, guidanceScale: 1.0, seed: seed,
                          strength: 1, sampler: "UniPC Trailing", seedMode: "Scale Alike",
                          shift: 1, resolutionDependentShift: true, stochasticSamplingGamma: 0.3,
                          wallClock: Date(timeIntervalSince1970: 0), loras: [],
                          clipId: nil, indexInClip: 0, thumbnail: nil)
    }

    /// RGBA8 in sRGB, row-major from the top-left.
    private func rgba(_ image: NSImage) throws -> (width: Int, height: Int, bytes: [UInt8]) {
        var rect = CGRect(origin: .zero, size: image.size)
        let cg = try XCTUnwrap(image.cgImage(forProposedRect: &rect, context: nil, hints: nil))
        let w = cg.width, h = cg.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = try XCTUnwrap(CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8,
                                          bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return (w, h, bytes)
    }

    private func solid(_ value: UInt16, width: Int32, height: Int32) -> [UInt16] {
        Array(repeating: value, count: Int(width * height * 3))
    }

    // MARK: - Decoding

    /// Width and height not swapped, rows not flipped, -1…1 mapped to 0…255.
    func testDecodesAFloat16TensorAtItsOwnSizeTheRightWayUp() throws {
        // 3 wide, 2 high. Top row: black, white, mid grey. Bottom row: red, green, blue.
        let b = Self.black, w = Self.white, m = Self.mid
        let pixels: [UInt16] = [b, b, b,  w, w, w,  m, m, m,
                                w, b, b,  b, w, b,  b, b, w]
        let url = try makeProject(tensors: [Tensor(id: 7, width: 3, height: 2, pixels: pixels)],
                                  pieces: [Piece(lineage: 1, logicalTime: 5, index: 0, tensorId: 7)])
        let db = try XCTUnwrap(DTProjectDatabase(fileURL: url))
        let image = try XCTUnwrap(DTFullSizeImage.image(for: entry(), in: db))
        let px = try rgba(image)

        XCTAssertEqual(px.width, 3)
        XCTAssertEqual(px.height, 2)
        func at(_ x: Int, _ y: Int) -> [UInt8] { Array(px.bytes[(y * 3 + x) * 4 ..< (y * 3 + x) * 4 + 3]) }
        XCTAssertEqual(at(0, 0), [0, 0, 0])
        XCTAssertEqual(at(1, 0), [255, 255, 255])
        for channel in at(2, 0) { XCTAssert((127...128).contains(channel), "mid grey was \(channel)") }
        XCTAssertEqual(at(0, 1), [255, 0, 0])
        XCTAssertEqual(at(1, 1), [0, 255, 0])
        XCTAssertEqual(at(2, 1), [0, 0, 255])
    }

    // MARK: - Which tensor

    /// An earlier canvas piece, the new image, then a piece with no tensor: the
    /// image this generation made is the last piece that has one.
    func testUsesTheLastPieceThatHasATensor() throws {
        let url = try makeProject(
            tensors: [Tensor(id: 11, width: 2, height: 2, pixels: solid(Self.black, width: 2, height: 2)),
                      Tensor(id: 22, width: 4, height: 2, pixels: solid(Self.white, width: 4, height: 2))],
            pieces: [Piece(lineage: 1, logicalTime: 5, index: 0, tensorId: 11),
                     Piece(lineage: 1, logicalTime: 5, index: 1, tensorId: 22),
                     Piece(lineage: 1, logicalTime: 5, index: 2, tensorId: 0),
                     // Another generation's piece must not leak in.
                     Piece(lineage: 1, logicalTime: 6, index: 0, tensorId: 11)])
        let db = try XCTUnwrap(DTProjectDatabase(fileURL: url))
        let px = try rgba(try XCTUnwrap(DTFullSizeImage.image(for: entry(), in: db)))
        XCTAssertEqual(px.width, 4)
        XCTAssertEqual(px.height, 2)
        XCTAssertEqual(px.bytes[0], 255)
    }

    /// `TensorHistoryNode.tensor_id` is 0 on every real row measured, so it is only
    /// a fallback — for a project without `tensordata` at all.
    func testFallsBackToTheNodesOwnTensorIdWithoutTensorData() throws {
        let url = try makeProject(tensors: [Tensor(id: 33, width: 2, height: 3,
                                                   pixels: solid(Self.white, width: 2, height: 3))],
                                  pieces: nil)
        let db = try XCTUnwrap(DTProjectDatabase(fileURL: url))
        let image = try XCTUnwrap(DTFullSizeImage.image(for: entry(tensorId: 33), in: db))
        XCTAssertEqual(try rgba(image).height, 3)
        XCTAssertNil(DTFullSizeImage.image(for: entry(tensorId: 0), in: db))
    }

    /// Anything that is not NHWC Float16 [1, H, W, 3] is not an image to export —
    /// a latent, a mask, audio — and must be refused, not decoded into noise.
    func testRefusesTensorsThatAreNotRGBImages() throws {
        let url = try makeProject(
            tensors: [Tensor(id: 1, width: 2, height: 2, channels: 4, pixels: Array(repeating: Self.white, count: 16)),
                      Tensor(id: 2, width: 2, height: 2, datatype: 0x4000, pixels: solid(Self.white, width: 2, height: 4)),
                      Tensor(id: 3, width: 2, height: 2, format: 1, pixels: solid(Self.white, width: 2, height: 2))],
            pieces: [Piece(lineage: 1, logicalTime: 1, index: 0, tensorId: 1),
                     Piece(lineage: 1, logicalTime: 2, index: 0, tensorId: 2),
                     Piece(lineage: 1, logicalTime: 3, index: 0, tensorId: 3)])
        let db = try XCTUnwrap(DTProjectDatabase(fileURL: url))
        for time in Int64(1)...3 {
            XCTAssertNil(DTFullSizeImage.image(for: entry(logicalTime: time), in: db), "logical time \(time)")
        }
    }

    // MARK: - Writing

    func testPNGIsFullSizeAndCarriesTheGenerationSettings() throws {
        let url = try makeProject(tensors: [Tensor(id: 9, width: 5, height: 3,
                                                   pixels: solid(Self.mid, width: 5, height: 3))],
                                  pieces: [Piece(lineage: 1, logicalTime: 5, index: 0, tensorId: 9)])
        let db = try XCTUnwrap(DTProjectDatabase(fileURL: url))
        let out = folder.appendingPathComponent("out.png")

        let outcome = DTFullSizeImage.writePNG(entry(prompt: "a lighthouse at dusk", seed: 4_000_000_000),
                                               from: db, to: out)
        XCTAssertEqual(outcome, .fullSize)

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(out as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, "public.png")
        let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        XCTAssertEqual(props[kCGImagePropertyPixelWidth as String] as? Int, 5)
        XCTAssertEqual(props[kCGImagePropertyPixelHeight as String] as? Int, 3)

        let meta = try XCTUnwrap(PNGMetadataParser.parse(url: out))
        XCTAssertEqual(meta.prompt, "a lighthouse at dusk")
        XCTAssertEqual(meta.negativePrompt, "blurry")
        XCTAssertEqual(meta.seed, 4_000_000_000)      // above Int32: must not wrap
        XCTAssertEqual(meta.steps, 8)
        XCTAssertEqual(meta.model, "test_model_q6p.ckpt")
        // The generation size, not the file's: the file is the tensor.
        XCTAssertEqual(meta.width, 1024)
        XCTAssertEqual(meta.height, 576)
    }

    func testNothingToReadIsAFailureNotAnEmptyFile() throws {
        let url = try makeProject(tensors: [], pieces: [])
        let db = try XCTUnwrap(DTProjectDatabase(fileURL: url))
        let out = folder.appendingPathComponent("missing.png")
        XCTAssertEqual(DTFullSizeImage.writePNG(entry(), from: db, to: out), .failed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path))
    }

    /// The project is only read. Its bytes are the same after an export.
    func testExportLeavesTheProjectUntouched() throws {
        let url = try makeProject(tensors: [Tensor(id: 9, width: 2, height: 2,
                                                   pixels: solid(Self.white, width: 2, height: 2))],
                                  pieces: [Piece(lineage: 1, logicalTime: 5, index: 0, tensorId: 9)])
        let before = try Data(contentsOf: url)
        do {
            let db = try XCTUnwrap(DTProjectDatabase(fileURL: url))
            XCTAssertEqual(DTFullSizeImage.writePNG(entry(), from: db,
                                                    to: folder.appendingPathComponent("a.png")), .fullSize)
        }
        XCTAssertEqual(try Data(contentsOf: url), before)
    }

    // MARK: - Reporting

    func testSummarySaysWhenFullSizeFellBackToThePreview() {
        let tally = DTProjectBrowserViewModel.ExportTally(images: 12, previewFallbacks: 2)
        let text = DTProjectBrowserViewModel.summarise(tally, cancelled: false)
        XCTAssertEqual(text, "Exported 12 images. 2 had no full-size data in the project and were written from Draw Things' smaller stored preview.")

        let plain = DTProjectBrowserViewModel.summarise(.init(images: 1), cancelled: false)
        XCTAssertEqual(plain, "Exported 1 image.")
    }
}
