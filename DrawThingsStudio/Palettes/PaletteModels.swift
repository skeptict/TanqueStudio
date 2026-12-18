import Foundation

// MARK: - Colours and palettes

/// One colour in a palette, in sRGB 0–255. Wada colours also carry the book's
/// own name and print CMYK; colours you make carry neither unless you name them.
struct PaletteColor: Codable, Hashable {
    var name: String?
    var r: Double
    var g: Double
    var b: Double
    /// The book's print values (Wada colours only). Colours you make show a naive
    /// RGB→CMYK conversion instead; see `ColorMath.cmyk`.
    var printCMYK: [Int]?
    /// The swatch book (chapter 0–5) a Wada colour belongs to.
    var swatch: Int?

    var hex: String { ColorMath.hex(r, g, b) }
    var lab: (l: Double, a: Double, b: Double) { ColorMath.lab(r, g, b) }
    var cmyk: [Int] { printCMYK ?? ColorMath.cmyk(r, g, b) }
}

struct Palette: Identifiable, Hashable {
    enum Source: Hashable {
        /// Combination number 1–348 in Sanzo Wada's *A Dictionary of Color Combinations*.
        case wada(Int)
        /// One you made (or extracted from an image).
        case mine(UUID)
    }
    var source: Source
    var name: String
    var colors: [PaletteColor]

    var id: String {
        switch source {
        case .wada(let n): return "wada-\(n)"
        case .mine(let u): return "mine-\(u.uuidString)"
        }
    }
    var isWada: Bool { if case .wada = source { return true } else { return false } }
}

// MARK: - The Wada data

/// Sanzo Wada's 159 colours and 348 combinations, from mattdesl's
/// dictionary-of-colour-combinations (MIT), `colors.json` at commit c142bd0bc804
/// (2020-05-27), bundled byte for byte as `wada-colors.json`. Licence:
/// THIRD_PARTY_NOTICES.txt.
enum WadaDictionary {
    struct RawColor: Decodable {
        let name: String
        let combinations: [Int]
        let swatch: Int
        let cmyk: [Int]
        let lab: [Double]
        let rgb: [Int]
        let hex: String
    }

    static let shared: (colors: [PaletteColor], palettes: [Palette]) = {
        guard let url = Bundle.main.url(forResource: "wada-colors", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return ([], []) }
        return load(data)
    }()

    /// Groups the colours into palettes by their combination numbers. Each palette's
    /// colours stay in the file's order, which is the author's.
    static func load(_ data: Data) -> (colors: [PaletteColor], palettes: [Palette]) {
        guard let raw = try? JSONDecoder().decode([RawColor].self, from: data) else { return ([], []) }
        let colors = raw.map { c in
            PaletteColor(name: c.name, r: Double(c.rgb[0]), g: Double(c.rgb[1]), b: Double(c.rgb[2]),
                         printCMYK: c.cmyk, swatch: c.swatch)
        }
        var byID: [Int: [PaletteColor]] = [:]
        for (i, c) in raw.enumerated() {
            for id in c.combinations { byID[id, default: []].append(colors[i]) }
        }
        let palettes = byID.keys.sorted().map { id in
            Palette(source: .wada(id), name: "No. \(id)", colors: byID[id] ?? [])
        }
        return (colors, palettes)
    }

    static let bookCount = 6
}

// MARK: - Colour maths

/// sRGB conversions. LAB is CIE L*a*b* relative to D50, the white point the Wada
/// data uses, so a colour you make and a Wada colour are compared on the same scale.
enum ColorMath {
    static func hex(_ r: Double, _ g: Double, _ b: Double) -> String {
        String(format: "#%02x%02x%02x", clamp8(r), clamp8(g), clamp8(b))
    }

    static func rgb(fromHex s: String) -> (Double, Double, Double)? {
        var t = s.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("#") { t.removeFirst() }
        if t.count == 3 { t = t.map { "\($0)\($0)" }.joined() }
        guard t.count == 6, let v = UInt32(t, radix: 16) else { return nil }
        return (Double(v >> 16 & 0xff), Double(v >> 8 & 0xff), Double(v & 0xff))
    }

    static func clamp8(_ v: Double) -> Int { Int(min(255, max(0, v.rounded()))) }

    // sRGB <-> linear
    private static func lin(_ c: Double) -> Double {
        let v = c / 255
        return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
    }
    private static func gam(_ v: Double) -> Double {
        let c = v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
        return c * 255
    }

    // D50 white and the Bradford-adapted sRGB matrices (Lindbloom).
    private static let white = (x: 0.96422, y: 1.0, z: 0.82521)

    static func lab(_ r: Double, _ g: Double, _ b: Double) -> (l: Double, a: Double, b: Double) {
        let R = lin(r), G = lin(g), B = lin(b)
        let x = 0.4360747 * R + 0.3850649 * G + 0.1430804 * B
        let y = 0.2225045 * R + 0.7168786 * G + 0.0606169 * B
        let z = 0.0139322 * R + 0.0971045 * G + 0.7141733 * B
        func f(_ t: Double) -> Double { t > 216.0 / 24389 ? cbrt(t) : (24389.0 / 27 * t + 16) / 116 }
        let fx = f(x / white.x), fy = f(y / white.y), fz = f(z / white.z)
        return (116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz))
    }

    static func rgb(fromLab l: Double, _ a: Double, _ bb: Double) -> (Double, Double, Double) {
        let fy = (l + 16) / 116, fx = fy + a / 500, fz = fy - bb / 200
        func inv(_ t: Double) -> Double { let t3 = t * t * t; return t3 > 216.0 / 24389 ? t3 : (116 * t - 16) / (24389.0 / 27) }
        let x = inv(fx) * white.x, y = inv(fy) * white.y, z = inv(fz) * white.z
        let R =  3.1338561 * x - 1.6168667 * y - 0.4906146 * z
        let G = -0.9787684 * x + 1.9161415 * y + 0.0334540 * z
        let B =  0.0719453 * x - 0.2289914 * y + 1.4052427 * z
        return (gam(R).clamped255, gam(G).clamped255, gam(B).clamped255)
    }

    /// Hue 0–360, saturation and brightness 0–100.
    static func hsb(_ r: Double, _ g: Double, _ b: Double) -> (h: Double, s: Double, v: Double) {
        let R = r / 255, G = g / 255, B = b / 255
        let mx = max(R, G, B), mn = min(R, G, B), d = mx - mn
        var h = 0.0
        if d > 0 {
            if mx == R { h = 60 * ((G - B) / d).truncatingRemainder(dividingBy: 6) }
            else if mx == G { h = 60 * ((B - R) / d + 2) }
            else { h = 60 * ((R - G) / d + 4) }
        }
        if h < 0 { h += 360 }
        return (h, mx == 0 ? 0 : d / mx * 100, mx * 100)
    }

    static func rgb(fromHSB h: Double, _ s: Double, _ v: Double) -> (Double, Double, Double) {
        let S = s / 100, V = v / 100, c = V * S
        let hp = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
        let x = c * (1 - abs(hp.truncatingRemainder(dividingBy: 2) - 1))
        let (r1, g1, b1): (Double, Double, Double)
        switch hp {
        case ..<1: (r1, g1, b1) = (c, x, 0)
        case ..<2: (r1, g1, b1) = (x, c, 0)
        case ..<3: (r1, g1, b1) = (0, c, x)
        case ..<4: (r1, g1, b1) = (0, x, c)
        case ..<5: (r1, g1, b1) = (x, 0, c)
        default:   (r1, g1, b1) = (c, 0, x)
        }
        let m = V - c
        return ((r1 + m) * 255, (g1 + m) * 255, (b1 + m) * 255)
    }

    /// Naive (uncalibrated) RGB→CMYK in percent, for colours with no print values.
    static func cmyk(_ r: Double, _ g: Double, _ b: Double) -> [Int] {
        let R = r / 255, G = g / 255, B = b / 255
        let k = 1 - max(R, G, B)
        guard k < 1 else { return [0, 0, 0, 100] }
        return [(1 - R - k) / (1 - k), (1 - G - k) / (1 - k), (1 - B - k) / (1 - k), k].map { Int(($0 * 100).rounded()) }
    }

    /// CIE76 distance between two LAB colours.
    static func deltaE(_ p: (l: Double, a: Double, b: Double), _ q: (l: Double, a: Double, b: Double)) -> Double {
        let dl = p.l - q.l, da = p.a - q.a, db = p.b - q.b
        return (dl * dl + da * da + db * db).squareRoot()
    }
}

private extension Double {
    var clamped255: Double { Swift.min(255, Swift.max(0, self)) }
}
