//
//  LetteringPaint.swift
//  TanqueStudio
//
//  The parts of Paint with Model that need no server: which part of a take to
//  send, the prompt that says what goes where, and pasting back only the
//  lettering. Rectangles are pixels of the take, top-left origin.
//

import Foundation
import CoreGraphics

nonisolated enum LetteringPaint {

    /// One typed balloon as the model should paint it.
    struct Element: Sendable, Equatable {
        var kind: LetteringKind
        /// As shown on the page: uppercasing and translation already applied.
        var text: String
        var body: CGRect
        /// The tail's tip; nil = no tail.
        var tail: CGPoint?
        /// Degrees, clockwise.
        var rotation: Double = 0
        var fillHex = "#FFFFFF"
        var strokeHex = "#000000"
        var textHex = "#000000"

        /// From just inside the balloon to the tip. Nil when the tip is under the balloon.
        var tailRect: CGRect? {
            guard let tail, body.width > 0, body.height > 0 else { return nil }
            let dx = tail.x - body.midX, dy = tail.y - body.midY
            let reach = hypot(dx / (body.width / 2), dy / (body.height / 2))
            guard reach > 1.05 else { return nil }
            let start = CGPoint(x: body.midX + dx / reach * 0.85, y: body.midY + dy / reach * 0.85)
            let pad = min(body.width, body.height) * 0.08
            return CGRect(x: min(start.x, tail.x), y: min(start.y, tail.y),
                          width: abs(start.x - tail.x), height: abs(start.y - tail.y)).insetBy(dx: -pad, dy: -pad)
        }

        var painted: [CGRect] { [body] + (tailRect.map { [$0] } ?? []) }
    }

    /// What a typed instruction does to the box it names.
    enum Edit: Sendable { case add, change }

    // MARK: Area to send

    /// `rects` with room around them, so the model sees what it is lettering;
    /// the whole take when that is most of it anyway.
    static func region(for rects: [CGRect], in take: CGSize) -> CGRect {
        let whole = CGRect(origin: .zero, size: take)
        guard let first = rects.first else { return whole }
        let union = rects.dropFirst().reduce(first) { $0.union($1) }.intersection(whole)
        guard !union.isNull, !union.isEmpty else { return whole }
        let margin = max(union.width, union.height) * 0.3
        var w = max(union.width + margin * 2, 512), h = max(union.height + margin * 2, 512)
        // Long thin strips letter badly.
        w = min(take.width, max(w, h / 2))
        h = min(take.height, max(h, w / 2))
        guard w * h < take.width * take.height * 0.6 else { return whole }
        let x = min(max(0, union.midX - w / 2), take.width - w)
        let y = min(max(0, union.midY - h / 2), take.height - h)
        return CGRect(x: x, y: y, width: w, height: h).integral.intersection(whole)
    }

    /// `rect` moved, and cut if it must be, to sit inside `bounds`.
    static func nudged(_ rect: CGRect, into bounds: CGRect) -> CGRect {
        var r = rect
        r.origin.x = max(bounds.minX, min(r.minX, bounds.maxX - r.width))
        r.origin.y = max(bounds.minY, min(r.minY, bounds.maxY - r.height))
        return r.intersection(bounds)
    }

    // MARK: Prompts

    /// FLUX.3 was trained to take boxes as JSON after the prompt. Others get plain words.
    static func followsBoxes(_ model: String) -> Bool {
        let name = model.lowercased()
        return ["flux_3", "flux.3", "flux-3", "flux3"].contains { name.contains($0) }
    }

    static func prompt(_ elements: [Element], region: CGRect, boxes: Bool) -> String {
        var counts: [String: Int] = [:]
        var phrases: [String] = [], rows: [String] = []
        for element in elements {
            let stem = stem(element.kind)
            counts[stem, default: 0] += 1
            let id = "\(stem)_\(counts[stem]!)"
            let look = look(element), words = "reading \"\(quotable(element.text))\""
            var phrase = "add \(article(look)) \(look)" + (boxes ? " <\(id)>" : "")
                + " \(place(element.body, in: region)) \(words)"
            if boxes { rows.append(row(id, element.body, in: region, "\(look), \(lettering(element)) \(words)")) }
            if let tail = element.tail, let rect = element.tailRect {
                let end = corner(from: CGPoint(x: element.body.midX, y: element.body.midY), to: tail)
                let shape = element.kind == .thought ? "a trail of small round bubbles" : "a long tapered tail"
                phrase += ", with \(shape)" + (boxes ? " <tail_\(id)>" : "") + " running \(end.way) to the speaker"
                if boxes {
                    let look = element.kind == .thought
                        ? "Small round thought bubbles getting smaller towards the \(end.corner) of the box, beside the speaker"
                        : "Long thin tapered \(colour(element.fillHex)) tail with \(article(colour(element.strokeHex))) \(colour(element.strokeHex)) outline, joined to the balloon, its point ending at the \(end.corner) of the box beside the speaker's mouth"
                    rows.append(row("tail_\(id)", rect, in: region, look))
                }
            }
            phrases.append(phrase)
        }
        let list = phrases.joined(separator: ", and ")
        guard boxes else { return "\(list.prefix(1).uppercased())\(list.dropFirst()). \(keepRest)" }
        return "In <ref_image_0>, \(list). Keep everything else in <ref_image_0> exactly the same. [\(rows.joined(separator: ", "))]"
    }

    /// A typed instruction, for `box` or the whole picture.
    static func prompt(_ instruction: String, edit: Edit, box: CGRect?, region: CGRect, boxes: Bool) -> String {
        let text = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let box else { return text }
        guard boxes else { return "\(place(box, in: region).capitalizedFirst): \(text)" }
        let what = text.replacingOccurrences(of: keepRest, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        return "In <ref_image_0>, at <lettering_1>: \(text) [\(row("lettering_1", box, in: region, what, edit: edit))]"
    }

    static let keepRest = "Keep everything else in the image exactly the same."

    private static func stem(_ kind: LetteringKind) -> String {
        switch kind {
        case .speech, .thought: return "balloon"
        case .caption: return "caption"
        case .soundEffect: return "sfx"
        }
    }

    private static func look(_ e: Element) -> String {
        let fill = colour(e.fillHex), stroke = colour(e.strokeHex)
        switch e.kind {
        case .speech: return "\(fill) oval comic speech balloon with a thin \(stroke) outline"
        case .thought: return "\(fill) cloud-shaped comic thought balloon with a thin \(stroke) outline"
        case .caption: return "\(fill) rectangular comic caption box with a thin \(stroke) border"
        case .soundEffect:
            let tilt = abs(e.rotation) < 3 ? "" : ", tilted \(e.rotation < 0 ? "upward" : "downward") to the right"
            return "large hand-painted comic sound effect in bold \(fill) letters with a thick \(stroke) outline\(tilt)"
        }
    }

    private static func lettering(_ e: Element) -> String {
        guard e.kind != .soundEffect else { return "one line of big letters" }
        let capitals = e.text == e.text.uppercased() && e.text != e.text.lowercased()
        return "containing \(e.kind == .caption ? "left-aligned" : "centred") \(colour(e.textHex)) hand-lettered comic "
            + (capitals ? "capitals" : "lettering")
    }

    /// Straight double quotes would end the quoted words early.
    private static func quotable(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ").replacingOccurrences(of: "\"", with: "”")
    }

    private static func article(_ words: String) -> String {
        words.first.map { "aeiou".contains($0.lowercased()) } == true ? "an" : "a"
    }

    private static func place(_ rect: CGRect, in region: CGRect) -> String {
        let x = (rect.midX - region.minX) / max(1, region.width), y = (rect.midY - region.minY) / max(1, region.height)
        let v = y < 0.38 ? "upper" : y > 0.62 ? "lower" : "", h = x < 0.38 ? "left" : x > 0.62 ? "right" : ""
        switch (v.isEmpty, h.isEmpty) {
        case (true, true): return "in the centre"
        case (true, false): return "on the \(h)"
        case (false, true): return v == "upper" ? "at the top" : "at the bottom"
        case (false, false): return "at the \(v) \(h)"
        }
    }

    private static func corner(from a: CGPoint, to b: CGPoint) -> (corner: String, way: String) {
        let dx = b.x - a.x, dy = b.y - a.y
        let v = abs(dy) < abs(dx) * 0.3 ? nil : (dy > 0 ? "bottom" : "top")
        let h = abs(dx) < abs(dy) * 0.3 ? nil : (dx > 0 ? "right" : "left")
        return ([v, h].compactMap { $0 }.joined(separator: " "), dy < 0 && v != nil ? "up" : v == nil ? "across" : "down")
    }

    /// `[top, left, bottom, right]` in thousandths of the picture that is sent.
    static func bbox(_ rect: CGRect, in region: CGRect) -> [Int] {
        let r = rect.intersection(region)
        guard !r.isNull, region.width > 0, region.height > 0 else { return [0, 0, 1000, 1000] }
        func y(_ v: CGFloat) -> Int { Int(((v - region.minY) / region.height * 1000).rounded()) }
        func x(_ v: CGFloat) -> Int { Int(((v - region.minX) / region.width * 1000).rounded()) }
        return [y(r.minY), x(r.minX), y(r.maxY), x(r.maxX)]
    }

    private static func row(_ id: String, _ rect: CGRect, in region: CGRect, _ desc: String, edit: Edit = .add) -> String {
        let box = "[" + bbox(rect, in: region).map(String.init).joined(separator: ", ") + "]"
        let from = edit == .add ? "null" : "\"ref_image_0\"", source = edit == .add ? "null" : box
        return "{\"id\": \"\(id)\", \"from\": \(from), \"src_bbox\": \(source), \"tgt_bbox\": \(box), \"desc\": \(json(desc.capitalizedFirst))}"
    }

    private static func json(_ text: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return (try? encoder.encode(text)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
    }

    /// Models know colours by name, not by hex.
    static func colour(_ hex: String) -> String {
        let names: [(String, Int, Int, Int)] = [
            ("white", 255, 255, 255), ("cream", 255, 246, 214), ("light grey", 205, 205, 205), ("grey", 128, 128, 128),
            ("dark grey", 64, 64, 64), ("black", 0, 0, 0), ("red", 214, 32, 32), ("dark red", 128, 0, 0),
            ("orange", 245, 135, 20), ("yellow", 255, 215, 0), ("pale yellow", 255, 248, 160), ("green", 40, 160, 60),
            ("light green", 175, 230, 175), ("dark green", 0, 85, 30), ("teal", 0, 140, 140), ("light blue", 175, 215, 250),
            ("blue", 35, 90, 215), ("navy blue", 10, 20, 90), ("purple", 125, 45, 165), ("pink", 250, 165, 200),
            ("magenta", 220, 30, 140), ("brown", 120, 70, 30), ("tan", 210, 180, 140),
        ]
        guard let value = Int(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")).prefix(6), radix: 16) else { return "white" }
        let r = value >> 16 & 255, g = value >> 8 & 255, b = value & 255
        func distance(_ c: (String, Int, Int, Int)) -> Int { (c.1 - r) * (c.1 - r) + (c.2 - g) * (c.2 - g) + (c.3 - b) * (c.3 - b) }
        return names.min { distance($0) < distance($1) }!.0
    }

    // MARK: Pixels

    /// The part of the take the model gets, at the size it paints.
    static func sent(_ take: CGImage, region: CGRect, width: Int, height: Int) -> CGImage? {
        guard let crop = take.cropping(to: region), let ctx = canvas(width, height, like: take) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }

    /// `painted` put back into the take. With `boxes`, only the boxes and whatever
    /// the model painted joined to them change, with a soft edge; the rest of the
    /// take keeps its pixels. Nil `boxes` = the whole region.
    static func pasted(_ painted: CGImage, into take: CGImage, region: CGRect, boxes: [CGRect]?) -> CGImage? {
        guard let ctx = canvas(take.width, take.height, like: take) else { return nil }
        ctx.draw(take, in: CGRect(x: 0, y: 0, width: take.width, height: take.height))
        // CGContext counts up from the bottom.
        let target = CGRect(x: region.minX, y: CGFloat(take.height) - region.maxY, width: region.width, height: region.height)
        if let boxes {
            guard let mask = mask(painted, take: take, region: region, boxes: boxes) else { return nil }
            ctx.clip(to: target, mask: mask)
        }
        ctx.draw(painted, in: target)
        return ctx.makeImage()
    }

    /// How different a cell must be, of 255, to count as painted and not as drift.
    private static let changed = 24

    /// White where the painting shows, a cell for every 8 pixels the model painted.
    private static func mask(_ painted: CGImage, take: CGImage, region: CGRect, boxes: [CGRect]) -> CGImage? {
        let w = max(8, painted.width / 8), h = max(8, painted.height / 8)
        guard let before = take.cropping(to: region).flatMap({ pixels($0, w, h) }), let after = pixels(painted, w, h) else { return nil }

        var on = [Bool](repeating: false, count: w * h)
        var queue: [Int] = []
        let pad: CGFloat = 1
        for box in boxes {
            let r = CGRect(x: (box.minX - region.minX) / region.width * CGFloat(w), y: (box.minY - region.minY) / region.height * CGFloat(h),
                           width: box.width / region.width * CGFloat(w), height: box.height / region.height * CGFloat(h))
                .insetBy(dx: -pad, dy: -pad).integral.intersection(CGRect(x: 0, y: 0, width: w, height: h))
            guard !r.isNull else { continue }
            for y in Int(r.minY)..<Int(r.maxY) {
                for x in Int(r.minX)..<Int(r.maxX) where !on[y * w + x] {
                    on[y * w + x] = true
                    queue.append(y * w + x)
                }
            }
        }
        // A balloon that ran past its box: follow it to its edge.
        func neighbours(_ i: Int) -> [Int] {
            let x = i % w, y = i / w
            return [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)].compactMap {
                (0..<w).contains($0.0) && (0..<h).contains($0.1) ? $0.1 * w + $0.0 : nil
            }
        }
        func differs(_ i: Int) -> Bool {
            (0..<3).contains { abs(Int(before[i * 4 + $0]) - Int(after[i * 4 + $0])) > changed }
        }
        var grown: [Int] = []
        while let i = queue.popLast() {
            for n in neighbours(i) where !on[n] && differs(n) {
                on[n] = true
                grown.append(n)
                queue.append(n)
            }
        }
        for i in grown { neighbours(i).forEach { on[$0] = true } }

        // Fade out before an edge of the region that is inside the picture.
        let left = region.minX > 0, top = region.minY > 0
        let right = region.maxX < CGFloat(take.width), bottom = region.maxY < CGFloat(take.height)
        for y in 0..<h {
            for x in 0..<w where (left && x < 2) || (right && x >= w - 2) || (top && y < 2) || (bottom && y >= h - 2) {
                on[y * w + x] = false
            }
        }

        var grey = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                var sum = 0, count = 0
                for ny in max(0, y - 1)...min(h - 1, y + 1) {
                    for nx in max(0, x - 1)...min(w - 1, x + 1) {
                        count += 1
                        if on[ny * w + nx] { sum += 255 }
                    }
                }
                grey[y * w + x] = UInt8(sum / count)
            }
        }
        guard let provider = CGDataProvider(data: Data(grey) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private static func canvas(_ width: Int, _ height: Int, like image: CGImage) -> CGContext? {
        let space = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil }
            ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.interpolationQuality = .high
        return ctx
    }

    private static func pixels(_ image: CGImage, _ w: Int, _ h: Int) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return drawn ? bytes : nil
    }
}

private extension String {
    nonisolated var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
