import AppKit
import ConstructionKit
import GeometryKernel

/// The settings for a geometric pattern drawn as Generate's img2img source.
struct PatternSourceParams: Equatable, Sendable {
    var unit: RepeatUnitType = .square
    /// Degrees. Each unit has its own range; `unit.contactAngleRange`.
    var contactAngle: Double = RepeatUnitType.square.defaultContactAngle
    /// How many tile columns span the canvas width.
    var repeatsAcross: Int = 6
    /// Line width in pixels at the full canvas size.
    var lineWidth: Double = 6
    var ground = PatternRGB(r: 0.96, g: 0.95, b: 0.93)
    var line = PatternRGB(r: 0.45, g: 0.45, b: 0.47)
}

/// An sRGB colour with components 0…1.
struct PatternRGB: Equatable, Sendable {
    var r: Double, g: Double, b: Double
    var cgColor: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }
}

/// Draws TanquePatterns2's parametric star-and-polygon pattern edge to edge:
/// a solid ground and the finished pattern lines only (no construction guides,
/// points, axes or glow, which Draw Things would read as part of the picture).
enum PatternSourceImage {
    /// Horizontal distance between neighbouring tile columns, in engine units.
    /// Square tiles are 1 wide; hexagon columns (radius 0.5) step by 1.5 × radius.
    static func columnPitch(_ unit: RepeatUnitType) -> Double {
        switch unit {
        case .square: 1
        case .hexagon: 0.75
        }
    }

    /// Vertical distance between neighbouring tile rows, in engine units.
    static func rowPitch(_ unit: RepeatUnitType) -> Double {
        switch unit {
        case .square: 1
        case .hexagon: 0.5 * 3.0.squareRoot()
        }
    }

    /// The pattern's line segments, centred on the origin, with enough tiles to
    /// cover a canvas `repeatsAcross` columns wide at the given aspect ratio.
    static func segments(_ p: PatternSourceParams, aspect heightOverWidth: Double) -> [LineSegment2] {
        let worldW = Double(max(1, p.repeatsAcross)) * columnPitch(p.unit)
        let worldH = worldW * heightOverWidth
        // One spare tile on every side so the edges never show a gap.
        let halfX = Int((worldW / 2 / columnPitch(p.unit)).rounded(.up)) + 1
        let halfY = Int((worldH / 2 / rowPitch(p.unit)).rounded(.up)) + 1
        let halfN = max(halfX, halfY)
        let angle = min(max(p.contactAngle, p.unit.contactAngleRange.lowerBound), p.unit.contactAngleRange.upperBound)
        let result = ParametricPatternEngine.build(repeatUnit: p.unit, contactAngle: angle, tileCount: halfN * 2)
        return result.entities.compactMap { entity in
            guard entity.role == .finalPattern, case .lineSegment(let s) = entity.element else { return nil }
            return s
        }
    }

    /// The pattern at `pixelWidth`×`pixelHeight`. `canvasWidth` is the width the line
    /// weight is measured against, so a small preview draws proportionally thinner lines.
    static func render(_ p: PatternSourceParams, pixelWidth: Int, pixelHeight: Int, canvasWidth: Int? = nil) -> NSImage? {
        guard pixelWidth > 0, pixelHeight > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let cg = CGContext(data: nil, width: pixelWidth, height: pixelHeight, bitsPerComponent: 8,
                                 bytesPerRow: 0, space: space,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let w = Double(pixelWidth), h = Double(pixelHeight)
        cg.setFillColor(p.ground.cgColor)
        cg.fill(CGRect(x: 0, y: 0, width: w, height: h))

        let scale = w / (Double(max(1, p.repeatsAcross)) * columnPitch(p.unit))
        cg.translateBy(x: w / 2, y: h / 2)
        cg.scaleBy(x: scale, y: scale)
        for s in segments(p, aspect: h / w) {
            cg.move(to: CGPoint(x: s.start.x, y: s.start.y))
            cg.addLine(to: CGPoint(x: s.end.x, y: s.end.y))
        }
        let pixelsPerCanvasPixel = w / Double(canvasWidth ?? pixelWidth)
        cg.setLineWidth(max(0.5, p.lineWidth * pixelsPerCanvasPixel) / scale)
        cg.setLineCap(.round)
        cg.setLineJoin(.round)
        cg.setStrokeColor(p.line.cgColor)
        cg.strokePath()

        guard let cgImage = cg.makeImage() else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: pixelWidth, height: pixelHeight))
    }
}
