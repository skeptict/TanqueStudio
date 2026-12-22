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
}
