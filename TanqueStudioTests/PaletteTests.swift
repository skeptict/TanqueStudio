import XCTest
@testable import Tanque_Studio

/// The Wada palette data and the colour maths under the Palette Browser.
final class PaletteTests: XCTestCase {

    func testBundledDictionaryGroupsInto348Palettes() {
        let (colors, palettes) = WadaDictionary.shared
        XCTAssertEqual(colors.count, 159)
        XCTAssertEqual(palettes.count, 348)
        XCTAssertEqual(palettes.map { if case .wada(let n) = $0.source { return n } else { return 0 } }, Array(1...348))
        let sizes = Dictionary(grouping: palettes, by: \.colors.count).mapValues(\.count)
        XCTAssertEqual(sizes, [2: 120, 3: 120, 4: 108])
        XCTAssertEqual(Set(colors.compactMap(\.swatch)), Set(0..<WadaDictionary.bookCount))
        // First colour in the file, unchanged.
        XCTAssertEqual(colors.first?.name, "Hermosa Pink")
        XCTAssertEqual(colors.first?.hex, "#f9c1ce")
        XCTAssertEqual(colors.first?.cmyk, [0, 30, 6, 0])
    }

    func testGroupingKeepsTheFilesColourOrder() {
        let json = #"""
        [{"name":"A","combinations":[2,1],"swatch":0,"cmyk":[0,0,0,0],"lab":[0,0,0],"rgb":[255,0,0],"hex":"#ff0000"},
         {"name":"B","combinations":[1],"swatch":1,"cmyk":[0,0,0,0],"lab":[0,0,0],"rgb":[0,255,0],"hex":"#00ff00"},
         {"name":"C","combinations":[2],"swatch":2,"cmyk":[0,0,0,0],"lab":[0,0,0],"rgb":[0,0,255],"hex":"#0000ff"}]
        """#
        let (_, palettes) = WadaDictionary.load(Data(json.utf8))
        XCTAssertEqual(palettes.map(\.name), ["No. 1", "No. 2"])
        XCTAssertEqual(palettes[0].colors.compactMap(\.name), ["A", "B"])
        XCTAssertEqual(palettes[1].colors.compactMap(\.name), ["A", "C"])
    }

    func testLabMatchesTheDictionarysOwnValues() throws {
        // The file's LAB (D50) came from the same CMYK→RGB conversion as its RGB, so
        // ours should land close. Not for all: a few vivid greens and blues (Benzol
        // Green, Peacock Blue) are outside sRGB, so the file's RGB is clipped while its
        // LAB isn't (ΔE up to ~18 there). Median was 0.26 when measured.
        let url = try XCTUnwrap(Bundle.main.url(forResource: "wada-colors", withExtension: "json"))
        let raw = try JSONDecoder().decode([WadaDictionary.RawColor].self, from: Data(contentsOf: url))
        let d = raw.map { c in
            ColorMath.deltaE(ColorMath.lab(Double(c.rgb[0]), Double(c.rgb[1]), Double(c.rgb[2])), (c.lab[0], c.lab[1], c.lab[2]))
        }.sorted()
        XCTAssertLessThan(d[d.count / 2], 1, "median ΔE between our LAB and the file's")
        XCTAssertLessThan(d[d.count * 95 / 100], 5, "95th percentile")
    }

    func testConversionsRoundTrip() {
        for (r, g, b) in [(249.0, 193.0, 206.0), (0, 0, 0), (255, 255, 255), (174, 82, 36), (12, 200, 90)] {
            let l = ColorMath.lab(r, g, b)
            let back = ColorMath.rgb(fromLab: l.l, l.a, l.b)
            XCTAssertEqual(back.0, r, accuracy: 0.6); XCTAssertEqual(back.1, g, accuracy: 0.6); XCTAssertEqual(back.2, b, accuracy: 0.6)
            let h = ColorMath.hsb(r, g, b)
            let back2 = ColorMath.rgb(fromHSB: h.h, h.s, h.v)
            XCTAssertEqual(back2.0, r, accuracy: 0.6); XCTAssertEqual(back2.1, g, accuracy: 0.6); XCTAssertEqual(back2.2, b, accuracy: 0.6)
        }
        XCTAssertEqual(ColorMath.hex(249, 193, 206), "#f9c1ce")
        XCTAssertTrue(ColorMath.rgb(fromHex: "#F9C1CE")! == (249, 193, 206))
        XCTAssertTrue(ColorMath.rgb(fromHex: "fff")! == (255, 255, 255))
        XCTAssertNil(ColorMath.rgb(fromHex: "#12345"))
        XCTAssertEqual(ColorMath.cmyk(255, 0, 0), [0, 100, 100, 0])
        XCTAssertEqual(ColorMath.cmyk(0, 0, 0), [0, 0, 0, 100])
    }
}
