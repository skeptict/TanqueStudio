//
//  LetteringRenderer.swift
//  TanqueStudio
//
//  Draws balloons with CoreGraphics and Core Text. The Pages canvas and the
//  PNG/PDF export both call this, so what you see is what exports. Text goes
//  through CTLineDraw, which keeps it real, selectable text in a PDF.
//
//  Shapes are laid out in points around the balloon's centre, y down, then
//  scaled into canvas units (inches, or pixels for scroll).
//

import Foundation
import CoreGraphics
import CoreText

/// One balloon ready to draw: a value snapshot in canvas units.
nonisolated struct ComposedLettering: Sendable, Equatable {
    var id: UUID
    var kind: LetteringKind
    /// As shown: uppercasing already applied.
    var text: String
    var fontName: String
    var fontSize: CGFloat
    var alignment: LetteringAlignment
    var fillHex: String
    var strokeHex: String
    var textHex: String
    var outlineWidth: CGFloat
    /// Points.
    var width: CGFloat
    /// Degrees, clockwise.
    var rotation: CGFloat
    /// Canvas units.
    var center: CGPoint
    var tail: CGPoint
    var unitsPerPoint: CGFloat
    /// The `ComposedPanel.name` this is anchored to; nil = the page.
    var panelName: String?

    func offsetBy(dx: CGFloat, dy: CGFloat) -> ComposedLettering {
        var out = self
        out.center = CGPoint(x: center.x + dx, y: center.y + dy)
        out.tail = CGPoint(x: tail.x + dx, y: tail.y + dy)
        return out
    }
}

nonisolated enum LetteringRenderer {

    /// Text and body size, in points, centred on the origin.
    struct Layout {
        struct Line {
            let line: CTLine
            let origin: CGPoint
        }
        var size: CGSize
        var lines: [Line]
    }

    // MARK: Fonts

    /// The named font, or a stand-in when it isn't installed. Core Text would
    /// silently hand back Helvetica.
    static func font(_ name: String, size: CGFloat, kind: LetteringKind) -> CTFont {
        let standIns = kind == .soundEffect ? ["Impact", "MarkerFelt-Wide"] : ["ChalkboardSE-Bold", "ComicSansMS-Bold"]
        for candidate in [name] + standIns {
            let font = CTFontCreateWithName(candidate as CFString, size, nil)
            if isMatch(font, candidate) { return font }
        }
        return CTFontCreateWithName(name as CFString, size, nil)
    }

    static func isInstalled(_ name: String) -> Bool {
        isMatch(CTFontCreateWithName(name as CFString, 12, nil), name)
    }

    private static func isMatch(_ font: CTFont, _ name: String) -> Bool {
        (CTFontCopyPostScriptName(font) as String).caseInsensitiveCompare(name) == .orderedSame
    }

    // MARK: Layout

    /// Share of an oval's width given to text; the height share follows from
    /// keeping the text box's corners on the ellipse.
    private static let ovalTextWidth: CGFloat = 0.76
    private static let captionPadding: CGFloat = 5

    static func layout(_ item: ComposedLettering) -> Layout {
        let font = font(item.fontName, size: item.fontSize, kind: item.kind)
        let width = max(item.width, 20)
        let textWidth: CGFloat
        switch item.kind {
        case .speech, .thought: textWidth = width * ovalTextWidth
        case .caption: textWidth = width - captionPadding * 2
        case .soundEffect: textWidth = width
        }

        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]
        let string = NSAttributedString(string: item.text, attributes: attributes)
        let typesetter = CTTypesetterCreateWithAttributedString(string)
        var lines: [CTLine] = []
        var start = 0
        while start < string.length {
            let count = max(1, CTTypesetterSuggestLineBreak(typesetter, start, Double(textWidth)))
            lines.append(CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count)))
            start += count
        }

        let ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font)
        let lineHeight = (ascent + descent) * 1.02
        let textHeight = lineHeight * CGFloat(max(1, lines.count))

        let height: CGFloat
        switch item.kind {
        case .speech, .thought:
            height = textHeight / (1 - ovalTextWidth * ovalTextWidth).squareRoot() + item.fontSize * 0.4
        case .caption: height = textHeight + captionPadding * 2
        case .soundEffect: height = textHeight
        }

        let placed = lines.enumerated().map { index, line in
            let visible = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line))
            let x: CGFloat
            switch item.alignment {
            case .leading: x = -textWidth / 2
            case .center: x = -visible / 2
            case .trailing: x = textWidth / 2 - visible
            }
            return Layout.Line(line: line, origin: CGPoint(x: x, y: -textHeight / 2 + CGFloat(index) * lineHeight + ascent))
        }
        return Layout(size: CGSize(width: width, height: height), lines: placed)
    }

    /// The body's rectangle in canvas units, rotation included, tail excluded.
    static func bodyRect(_ item: ComposedLettering) -> CGRect {
        let size = layout(item).size
        let s = item.unitsPerPoint
        return CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
            .applying(CGAffineTransform(rotationAngle: item.rotation * .pi / 180))
            .applying(CGAffineTransform(a: s, b: 0, c: 0, d: s, tx: item.center.x, ty: item.center.y))
    }

    /// Everything the item paints: body, outline and tail.
    static func paintedRect(_ item: ComposedLettering) -> CGRect {
        var rect = bodyRect(item)
        if item.kind.hasTail { rect = rect.union(CGRect(origin: item.tail, size: .zero)) }
        let bump = item.kind == .thought ? item.fontSize : 0
        let margin = -(item.outlineWidth + bump) * item.unitsPerPoint
        return rect.insetBy(dx: margin, dy: margin)
    }

    // MARK: Drawing

    /// Draw into a context whose user space is canvas units, top-left origin, y down.
    static func draw(_ items: [ComposedLettering], in ctx: CGContext) {
        for item in items { draw(item, in: ctx) }
    }

    private static func draw(_ item: ComposedLettering, in ctx: CGContext) {
        guard item.unitsPerPoint > 0 else { return }
        let layout = layout(item)
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.translateBy(x: item.center.x, y: item.center.y)
        ctx.scaleBy(x: item.unitsPerPoint, y: item.unitsPerPoint)
        ctx.rotate(by: item.rotation * .pi / 180)
        ctx.setLineJoin(.round)
        ctx.setFillColor(color(item.fillHex))
        ctx.setStrokeColor(color(item.strokeHex))

        // The tip, seen from the balloon's own rotated space.
        let tip = CGPoint(x: (item.tail.x - item.center.x) / item.unitsPerPoint,
                          y: (item.tail.y - item.center.y) / item.unitsPerPoint)
            .applying(CGAffineTransform(rotationAngle: -item.rotation * .pi / 180))

        if item.kind != .soundEffect {
            for path in shapes(item.kind, size: layout.size, tip: tip, fontSize: item.fontSize) {
                ctx.addPath(path)
                if item.outlineWidth > 0 {
                    ctx.setLineWidth(item.outlineWidth)
                    ctx.drawPath(using: .fillStroke)
                } else {
                    ctx.fillPath()
                }
            }
            ctx.setFillColor(color(item.textHex))
            drawText(layout, mode: .fill, in: ctx)
        } else {
            // Outline first at double width, so the letters sit on top of it.
            if item.outlineWidth > 0 {
                ctx.setLineWidth(item.outlineWidth * 2)
                drawText(layout, mode: .stroke, in: ctx)
            }
            drawText(layout, mode: .fill, in: ctx)
        }
    }

    private static func drawText(_ layout: Layout, mode: CGTextDrawingMode, in ctx: CGContext) {
        ctx.setTextDrawingMode(mode)
        for line in layout.lines {
            // User space is y down; glyphs are y up.
            ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            ctx.textPosition = line.origin
            CTLineDraw(line.line, ctx)
        }
    }

    // MARK: Shapes

    /// The balloon's outlines in points around its centre, back to front.
    static func shapes(_ kind: LetteringKind, size: CGSize, tip: CGPoint, fontSize: CGFloat) -> [CGPath] {
        let rect = CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
        switch kind {
        case .soundEffect: return []
        case .caption: return [CGPath(rect: rect, transform: nil)]
        case .speech:
            let oval = CGPath(ellipseIn: rect, transform: nil)
            guard let tail = tailPath(size: size, tip: tip) else { return [oval] }
            return [oval.union(tail)]
        case .thought:
            return trail(size: size, tip: tip, fontSize: fontSize) + [cloud(size: size, fontSize: fontSize)]
        }
    }

    /// Where the line from the centre to `tip` leaves the ellipse; nil if `tip` is inside it.
    private static func edgePoint(size: CGSize, toward tip: CGPoint) -> CGPoint? {
        let a = size.width / 2, b = size.height / 2
        let reach = ((tip.x / a) * (tip.x / a) + (tip.y / b) * (tip.y / b)).squareRoot()
        guard reach > 1.02 else { return nil }
        return CGPoint(x: tip.x / reach, y: tip.y / reach)
    }

    private static func tailPath(size: CGSize, tip: CGPoint) -> CGPath? {
        guard let edge = edgePoint(size: size, toward: tip) else { return nil }
        let length = hypot(tip.x, tip.y)
        let normal = CGPoint(x: -tip.y / length, y: tip.x / length)
        let half = min(size.width, size.height) * 0.13
        let root = CGPoint(x: edge.x * 0.75, y: edge.y * 0.75)
        // Both sides bow the same way, which gives the tail its curve.
        let bow = hypot(tip.x - edge.x, tip.y - edge.y) * 0.12
        let mid = CGPoint(x: (edge.x + tip.x) / 2 + normal.x * bow, y: (edge.y + tip.y) / 2 + normal.y * bow)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: root.x + normal.x * half, y: root.y + normal.y * half))
        path.addQuadCurve(to: tip, control: CGPoint(x: mid.x + normal.x * half * 0.5, y: mid.y + normal.y * half * 0.5))
        path.addQuadCurve(to: CGPoint(x: root.x - normal.x * half, y: root.y - normal.y * half),
                          control: CGPoint(x: mid.x - normal.x * half * 0.5, y: mid.y - normal.y * half * 0.5))
        path.closeSubpath()
        return path
    }

    private static func cloud(size: CGSize, fontSize: CGFloat) -> CGPath {
        let a = size.width / 2, b = size.height / 2
        let perimeter = CGFloat.pi * (3 * (a + b) - ((3 * a + b) * (a + 3 * b)).squareRoot())
        // An even count puts a puff at both ends.
        let count = max(8, min(24, Int((perimeter / (fontSize * 4.4)).rounded()) * 2))
        let radius = perimeter / CGFloat(count) * 0.56
        // The filling stays behind the puffs, or its ends show between two of them.
        let fill = CGSize(width: max(a - radius * 0.45, a * 0.5), height: max(b - radius * 0.45, b * 0.5))
        var path = CGPath(ellipseIn: CGRect(x: -fill.width, y: -fill.height, width: fill.width * 2, height: fill.height * 2),
                          transform: nil)

        // Even steps along the edge; even steps of angle would bunch at the ends.
        let samples = 720
        var travelled: CGFloat = 0
        var next: CGFloat = 0
        var previous = CGPoint(x: a, y: 0)
        for i in 0..<samples {
            let angle = CGFloat(i) / CGFloat(samples) * 2 * .pi
            let point = CGPoint(x: a * cos(angle), y: b * sin(angle))
            travelled += hypot(point.x - previous.x, point.y - previous.y)
            previous = point
            guard travelled >= next else { continue }
            next += perimeter / CGFloat(count)
            let inset = 1 - radius * 0.45 / max(hypot(point.x, point.y), 1)
            let c = CGPoint(x: point.x * inset, y: point.y * inset)
            path = path.union(CGPath(ellipseIn: CGRect(x: c.x - radius, y: c.y - radius,
                                                       width: radius * 2, height: radius * 2), transform: nil))
        }
        return path
    }

    /// Circles shrinking toward the thinker.
    private static func trail(size: CGSize, tip: CGPoint, fontSize: CGFloat) -> [CGPath] {
        guard let edge = edgePoint(size: size, toward: tip) else { return [] }
        return [(0.35, 0.42), (0.7, 0.28), (1.0, 0.17)].map { along, scale in
            let r = fontSize * scale
            let c = CGPoint(x: edge.x + (tip.x - edge.x) * along, y: edge.y + (tip.y - edge.y) * along)
            return CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2), transform: nil)
        }
    }

    // MARK: Colour

    static func color(_ hex: String) -> CGColor {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let v = UInt32(digits, radix: 16) else { return CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1) }
        return CGColor(srgbRed: CGFloat(v >> 16 & 0xFF) / 255, green: CGFloat(v >> 8 & 0xFF) / 255,
                       blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
}
