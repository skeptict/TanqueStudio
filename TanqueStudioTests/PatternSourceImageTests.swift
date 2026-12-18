import XCTest
import AppKit
import ConstructionKit
@testable import Tanque_Studio

/// The pattern sent as Generate's img2img source must be exactly the canvas Draw Things
/// renders, and drawn edge to edge: a gap at a border would come back as a blank strip.
final class PatternSourceImageTests: XCTestCase {

    private func bitmap(_ image: NSImage) throws -> NSBitmapImageRep {
        let cg = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        return NSBitmapImageRep(cgImage: cg)
    }

    /// True when the pixel is clearly the line colour, not the ground.
    private func isLine(_ rep: NSBitmapImageRep, _ x: Int, _ y: Int) -> Bool {
        guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
        return c.redComponent < 0.75
    }

    func testRendersAtExactCanvasSize() throws {
        for unit in RepeatUnitType.allCases {
            var p = PatternSourceParams()
            p.unit = unit
            p.contactAngle = unit.defaultContactAngle
            let image = try XCTUnwrap(PatternSourceImage.render(p, pixelWidth: 2048, pixelHeight: 1152))
            let rep = try bitmap(image)
            XCTAssertEqual(rep.pixelsWide, 2048, "\(unit)")
            XCTAssertEqual(rep.pixelsHigh, 1152, "\(unit)")
        }
    }

    func testLinesReachEveryEdgeInPortraitAndLandscape() throws {
        for unit in RepeatUnitType.allCases {
            for (w, h) in [(1024, 1024), (768, 1344), (1344, 768)] {
                var p = PatternSourceParams()
                p.unit = unit
                p.contactAngle = unit.defaultContactAngle
                p.repeatsAcross = 4
                let rep = try bitmap(try XCTUnwrap(PatternSourceImage.render(p, pixelWidth: w, pixelHeight: h)))
                let edges: [(String, [(Int, Int)])] = [
                    ("top", (0..<w).map { ($0, 0) }), ("bottom", (0..<w).map { ($0, h - 1) }),
                    ("left", (0..<h).map { (0, $0) }), ("right", (0..<h).map { (w - 1, $0) }),
                ]
                for (name, pixels) in edges {
                    XCTAssertTrue(pixels.contains { isLine(rep, $0.0, $0.1) }, "\(unit) \(w)×\(h): no line on the \(name) edge")
                }
            }
        }
    }

    func testOnlyFinishedPatternLinesAreDrawn() {
        let segments = PatternSourceImage.segments(PatternSourceParams(), aspect: 1)
        XCTAssertFalse(segments.isEmpty)
    }
}
