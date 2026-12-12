import AppKit

extension Notification.Name {
    /// Post with an NSImage as the object: DashboardRootView opens the Palettes
    /// screen and extracts a palette from it. Lets any image view offer
    /// "Extract Palette" without holding the Palette Browser.
    static let tanqueExtractPalette = Notification.Name("tanqueExtractPalette")
}

/// Pulls a palette out of an image: k-means over the pixels in CIE LAB, so the
/// clusters follow how different colours look rather than their RGB numbers.
enum PaletteExtractor {
    typealias Lab = (l: Double, a: Double, b: Double)

    /// The image's main colours, most common first. Deterministic: the same image
    /// and count give the same palette.
    static func extract(from image: NSImage, count k: Int, maxSide: Int = 128) -> [PaletteColor] {
        let pixels = samples(from: image, maxSide: maxSide)
        return cluster(pixels, k: k)
    }

    /// sRGB pixels of a downscaled copy, skipping mostly transparent ones.
    static func samples(from image: NSImage, maxSide: Int) -> [Lab] {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return [] }
        let scale = min(1, Double(maxSide) / Double(max(cg.width, cg.height)))
        let w = max(1, Int(Double(cg.width) * scale)), h = max(1, Int(Double(cg.height) * scale))
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var out: [Lab] = []
        out.reserveCapacity(w * h)
        for i in stride(from: 0, to: buf.count, by: 4) {
            let a = Double(buf[i + 3])
            guard a >= 128 else { continue }
            // Un-premultiply.
            let f = 255 / a
            out.append(ColorMath.lab(Double(buf[i]) * f, Double(buf[i + 1]) * f, Double(buf[i + 2]) * f))
        }
        return out
    }

    /// k-means with farthest-point seeding (from the mean), so no randomness.
    static func cluster(_ pixels: [Lab], k: Int, iterations: Int = 20) -> [PaletteColor] {
        guard !pixels.isEmpty, k > 0 else { return [] }
        let n = Double(pixels.count)
        let mean: Lab = (pixels.reduce(0) { $0 + $1.l } / n, pixels.reduce(0) { $0 + $1.a } / n, pixels.reduce(0) { $0 + $1.b } / n)
        // First centre: the pixel nearest the mean; then each next one is the pixel
        // farthest from every centre so far.
        var centres: [Lab] = [pixels.min { d2($0, mean) < d2($1, mean) }!]
        var nearest = pixels.map { d2($0, centres[0]) }
        while centres.count < k {
            guard let i = nearest.indices.max(by: { nearest[$0] < nearest[$1] }), nearest[i] > 0 else { break }
            centres.append(pixels[i])
            for j in pixels.indices { nearest[j] = min(nearest[j], d2(pixels[j], pixels[i])) }
        }
        var assignment = [Int](repeating: 0, count: pixels.count)
        for _ in 0..<iterations {
            var moved = false
            for (j, p) in pixels.enumerated() {
                var best = 0, bestD = Double.infinity
                for (c, centre) in centres.enumerated() {
                    let d = d2(p, centre)
                    if d < bestD { bestD = d; best = c }
                }
                if assignment[j] != best { assignment[j] = best; moved = true }
            }
            var sums = [(Double, Double, Double, Int)](repeating: (0, 0, 0, 0), count: centres.count)
            for (j, p) in pixels.enumerated() {
                let c = assignment[j]
                sums[c] = (sums[c].0 + p.l, sums[c].1 + p.a, sums[c].2 + p.b, sums[c].3 + 1)
            }
            for c in centres.indices where sums[c].3 > 0 {
                let m = Double(sums[c].3)
                centres[c] = (sums[c].0 / m, sums[c].1 / m, sums[c].2 / m)
            }
            if !moved { break }
        }
        var sizes = [Int](repeating: 0, count: centres.count)
        for c in assignment { sizes[c] += 1 }
        return centres.indices
            .filter { sizes[$0] > 0 }
            .sorted { sizes[$0] > sizes[$1] }
            .map { i in
                let rgb = ColorMath.rgb(fromLab: centres[i].l, centres[i].a, centres[i].b)
                return PaletteColor(r: rgb.0.rounded(), g: rgb.1.rounded(), b: rgb.2.rounded())
            }
    }

    private static func d2(_ p: Lab, _ q: Lab) -> Double {
        let dl = p.l - q.l, da = p.a - q.a, db = p.b - q.b
        return dl * dl + da * da + db * db
    }

    // MARK: - Nearest Wada palette

    /// The palette whose colours best match these. Distance is symmetric: the
    /// mean ΔE from each of your colours to its nearest in the palette, averaged
    /// with the same the other way round, so a palette that covers only some of
    /// your colours (or brings colours you don't have) scores worse.
    static func nearest(to colors: [PaletteColor], in palettes: [Palette]) -> (palette: Palette, distance: Double)? {
        let mine = colors.map(\.lab)
        guard !mine.isEmpty else { return nil }
        var best: (palette: Palette, distance: Double)?
        for p in palettes where !p.colors.isEmpty {
            let d = symmetricDistance(mine, p.colors.map(\.lab))
            if best == nil || d < best!.distance { best = (p, d) }
        }
        return best
    }

    static func symmetricDistance(_ x: [Lab], _ y: [Lab]) -> Double {
        func oneWay(_ from: [Lab], _ to: [Lab]) -> Double {
            from.reduce(0) { acc, p in acc + to.map { ColorMath.deltaE(p, $0) }.min()! } / Double(from.count)
        }
        return (oneWay(x, y) + oneWay(y, x)) / 2
    }
}
