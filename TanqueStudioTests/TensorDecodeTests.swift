import XCTest
import AppKit
@testable import Tanque_Studio

/// Qwen Image 2.1 returns finished pixels in a 4-channel tensor: alpha in [0, 1], then
/// red, green and blue in [-1, 1]. An SDXL latent has the same shape, so reading one as
/// the other gives a plausible-looking but pink picture rather than an error.
final class TensorDecodeTests: XCTestCase {

    /// A 1×2 NHWC Float16 tensor, one orange-ish pixel and one dark blue.
    private func tensor() -> Data {
        var header = [UInt32](repeating: 0, count: 17)
        header[2] = 0x02       // NHWC
        header[3] = 0x20000    // Float16
        header[5] = 1; header[6] = 1; header[7] = 2; header[8] = 4
        var data = header.withUnsafeBufferPointer { Data(buffer: $0) }
        let pixels: [Float16] = [1, 1, 0, -1,   1, -1, -1, 0]
        data.append(pixels.withUnsafeBufferPointer { Data(buffer: $0) })
        return data
    }

    private func pixels(model: String) throws -> [[Int]] {
        let image = try XCTUnwrap(DrawThingsGRPCClient.decodeFrames([tensor()], expected: 1, model: model).first)
        let cg = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let rep = NSBitmapImageRep(cgImage: cg)
        XCTAssertEqual(rep.pixelsWide, 2)
        return try (0..<2).map { x in
            let c = try XCTUnwrap(rep.colorAt(x: x, y: 0))
            return [c.redComponent, c.greenComponent, c.blueComponent].map { Int(($0 * 255).rounded()) }
        }
    }

    private func assertClose(_ got: [Int], _ want: [Int], line: UInt = #line) {
        XCTAssertTrue(zip(got, want).allSatisfy { abs($0 - $1) <= 1 }, "got \(got), want \(want)", line: line)
    }

    func testQwenImage21IsReadAsFinishedPixels() throws {
        for model in ["qwen_image_2.1_turbo_i8x.ckpt", "qwen_image_2.1_i8x.ckpt"] {
            let px = try pixels(model: model)
            assertClose(px[0], [255, 127, 0])
            assertClose(px[1], [0, 0, 127])
        }
    }

    /// SDXL's own 4-channel data really is a latent and must keep its conversion.
    func testSDXLIsStillReadAsALatent() throws {
        // 47.195 − 29.114 + 38.063 + 141.64 = 197.8, and so on per channel.
        assertClose(try pixels(model: "sd_xl_base_1.0_f16.ckpt")[0], [197, 207, 203])
    }

    // MARK: - Video frames keep every row

    /// An all-grey NHWC Float16 tensor of any shape.
    private func blank(width: Int, height: Int, channels: Int) -> Data {
        var header = [UInt32](repeating: 0, count: 17)
        header[2] = 0x02; header[3] = 0x20000
        header[5] = 1; header[6] = UInt32(height); header[7] = UInt32(width); header[8] = UInt32(channels)
        var data = header.withUnsafeBufferPointer { Data(buffer: $0) }
        data.append(Data(count: width * height * channels * 2))
        return data
    }

    private func decodedSize(_ tensor: Data, model: String) throws -> [Int] {
        let image = try XCTUnwrap(DrawThingsGRPCClient.decodeFrames([tensor], expected: 1, model: model).first)
        let cg = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        return [cg.width, cg.height]
    }

    /// LTX and H3 latents carry sound in extra rows at the bottom, which the library cuts
    /// off. A finished frame has no such rows: cutting one cost every clip its last line
    /// of picture (640×383 for a 640×384 request).
    func testFinishedVideoFramesKeepTheirBottomRow() throws {
        for model in ["ltx_2.3_22b_distilled_q8p.ckpt", "minimax_h3_fl2va_i4x.ckpt",
                      "fasth3_omni_i4x.ckpt", "wan_v2.2_a14b_hne_t2v_q8p.ckpt"] {
            XCTAssertEqual(try decodedSize(blank(width: 64, height: 32, channels: 3), model: model),
                           [64, 32], model)
        }
    }

    /// A preview really is a latent, so its sound rows must still go.
    func testPreviewLatentsStillLoseTheirSoundRows() throws {
        XCTAssertEqual(try decodedSize(blank(width: 64, height: 32, channels: 24),
                                       model: "minimax_h3_fl2va_i4x.ckpt"), [64, 31])
        XCTAssertEqual(try decodedSize(blank(width: 64, height: 32, channels: 16),
                                       model: "ltx_2.3_22b_distilled_q8p.ckpt"), [64, 31])
    }
}
