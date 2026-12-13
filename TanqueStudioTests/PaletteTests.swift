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

    // MARK: — Browser filters

    func testFiltersByCountBookAndColourName() {
        let all = WadaDictionary.shared.palettes
        XCTAssertEqual(PaletteBrowserController.filter(all, count: 4, book: nil, search: "").count, 108)
        let book6 = PaletteBrowserController.filter(all, count: nil, book: 5, search: "")
        XCTAssertFalse(book6.isEmpty)
        XCTAssertTrue(book6.allSatisfy { $0.colors.contains { $0.swatch == 5 } })
        // "Hermosa Pink" is in combinations 176, 227 and 273.
        let pink = PaletteBrowserController.filter(all, count: nil, book: nil, search: "hermosa")
        XCTAssertEqual(pink.map(\.name), ["No. 176", "No. 227", "No. 273"])
        // Every word has to match some colour in the palette.
        XCTAssertEqual(PaletteBrowserController.filter(all, count: nil, book: nil, search: "HERMOSA pink").count, 3)
        XCTAssertTrue(PaletteBrowserController.filter(all, count: nil, book: nil, search: "hermosa zzz").isEmpty)
        XCTAssertEqual(PaletteBrowserController.filter(all, count: 2, book: nil, search: "hermosa").count,
                       pink.filter { $0.colors.count == 2 }.count)
    }

    // MARK: — Send to image

    func testPaletteImageHasEqualBandsInOrder() throws {
        let p = Palette(source: .wada(0), name: "t", colors: [
            PaletteColor(r: 255, g: 0, b: 0), PaletteColor(r: 0, g: 255, b: 0), PaletteColor(r: 0, g: 0, b: 255)])
        let img = try XCTUnwrap(PaletteImage.render(p, width: 300, height: 100, bands: .across))
        let rep = try XCTUnwrap(img.representations.first as? NSBitmapImageRep)
        XCTAssertEqual(rep.pixelsWide, 300); XCTAssertEqual(rep.pixelsHigh, 100)
        func px(_ x: Int, _ y: Int) -> [Int] {
            let c = rep.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
            return [c.redComponent, c.greenComponent, c.blueComponent].map { Int(($0 * 255).rounded()) }
        }
        XCTAssertEqual(px(10, 50), [255, 0, 0]); XCTAssertEqual(px(99, 50), [255, 0, 0])
        XCTAssertEqual(px(100, 50), [0, 255, 0]); XCTAssertEqual(px(299, 0), [0, 0, 255])
        // Stacked: first colour on top, last at the bottom, whatever the shape.
        let tall = try XCTUnwrap(PaletteImage.render(p, width: 60, height: 90, bands: .stacked)?.representations.first as? NSBitmapImageRep)
        let top = tall.colorAt(x: 30, y: 1)!.usingColorSpace(.sRGB)!
        XCTAssertEqual(top.redComponent, 1, accuracy: 0.01)
        let wideStacked = try XCTUnwrap(PaletteImage.render(p, width: 300, height: 90, bands: .stacked)?.representations.first as? NSBitmapImageRep)
        XCTAssertEqual(wideStacked.colorAt(x: 290, y: 1)!.usingColorSpace(.sRGB)!.redComponent, 1, accuracy: 0.01)
        XCTAssertEqual(wideStacked.colorAt(x: 10, y: 88)!.usingColorSpace(.sRGB)!.blueComponent, 1, accuracy: 0.01)
        // Across on a portrait canvas: side by side, first colour on the left.
        let tallAcross = try XCTUnwrap(PaletteImage.render(p, width: 60, height: 90, bands: .across)?.representations.first as? NSBitmapImageRep)
        XCTAssertEqual(tallAcross.colorAt(x: 1, y: 85)!.usingColorSpace(.sRGB)!.redComponent, 1, accuracy: 0.01)
        XCTAssertEqual(tallAcross.colorAt(x: 58, y: 1)!.usingColorSpace(.sRGB)!.blueComponent, 1, accuracy: 0.01)
    }

    // MARK: — Favorites

    @MainActor
    func testStarredPalettesComeFirstAndPersist() throws {
        let suite = "PaletteTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let all = WadaDictionary.shared.palettes
        let c = PaletteBrowserController(wadaPalettes: all, defaults: defaults)
        c.toggleStar(all[200]); c.toggleStar(all[9])
        XCTAssertEqual(c.visiblePalettes.prefix(3).map(\.name), ["No. 10", "No. 201", "No. 1"])
        c.starredOnly = true
        XCTAssertEqual(c.visiblePalettes.map(\.name), ["No. 10", "No. 201"])
        // A filter still applies to starred palettes.
        c.colorCount = all[9].colors.count == 2 ? 3 : 2
        XCTAssertFalse(c.visiblePalettes.contains { $0.name == "No. 10" })
        // A fresh controller reads them back; unstarring removes one.
        let again = PaletteBrowserController(wadaPalettes: all, defaults: defaults)
        XCTAssertEqual(again.favorites, ["wada-10", "wada-201"])
        again.toggleStar(all[9])
        XCTAssertEqual(PaletteBrowserController(wadaPalettes: all, defaults: defaults).favorites, ["wada-201"])
    }

    // MARK: — Yours

    @MainActor
    func testYourPalettesSaveReloadAndDelete() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PaletteTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "PaletteTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let wada = WadaDictionary.shared.palettes
        let c = PaletteBrowserController(wadaPalettes: wada, defaults: defaults, store: PaletteStore(root: dir))
        XCTAssertTrue(c.mine.isEmpty)
        let five = MyPalette(name: "Five", colors: (0..<5).map { PaletteColor(r: Double($0 * 50), g: 10, b: 20) },
                             created: Date(timeIntervalSince1970: 100))
        let two = MyPalette(name: "Two", colors: [PaletteColor(r: 1, g: 2, b: 3), PaletteColor(r: 4, g: 5, b: 6)],
                            created: Date(timeIntervalSince1970: 200))
        XCTAssertTrue(c.save(five)); XCTAssertTrue(c.save(two))
        XCTAssertEqual(c.allPalettes.count, 350)
        XCTAssertEqual(c.extraCounts, [5])
        c.sourceFilter = .mine
        XCTAssertEqual(c.visiblePalettes.map(\.name), ["Two", "Five"])
        c.colorCount = 5
        XCTAssertEqual(c.visiblePalettes.map(\.name), ["Five"])

        // Reloads newest first; an edit replaces in place.
        let again = PaletteBrowserController(wadaPalettes: wada, defaults: defaults, store: PaletteStore(root: dir))
        XCTAssertEqual(again.mine.map(\.name), ["Two", "Five"])
        var renamed = five; renamed.name = "Five, renamed"
        XCTAssertTrue(again.save(renamed))
        XCTAssertEqual(again.mine.map(\.name), ["Two", "Five, renamed"])

        // Deleting takes its star with it.
        again.toggleStar(two.palette)
        XCTAssertTrue(again.delete(two.id))
        XCTAssertFalse(again.favorites.contains(two.palette.id))
        XCTAssertEqual(try PaletteStore(root: dir).load().map(\.name), ["Five, renamed"])
    }

    @MainActor
    func testAnUnreadablePalettesFileIsNeverSavedOver() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PaletteTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("palettes.json")
        try Data("not json".utf8).write(to: file)
        let suite = "PaletteTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let c = PaletteBrowserController(wadaPalettes: [], defaults: defaults, store: PaletteStore(root: dir))
        XCTAssertNotNil(c.storeError)
        XCTAssertFalse(c.save(MyPalette(name: "x", colors: [PaletteColor(r: 0, g: 0, b: 0), PaletteColor(r: 1, g: 1, b: 1)])))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "not json")
    }

    // MARK: — Extract

    func testExtractsTheMainColoursMostCommonFirst() throws {
        // 60% red, 30% blue, 10% white, in blocks.
        let w = 100, h = 10
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        for x in 0..<w { for y in 0..<h {
            // Device colours: setColor silently writes nothing for an sRGB NSColor
            // into a deviceRGB bitmap.
            let c: NSColor = x < 60 ? .init(deviceRed: 0.8, green: 0.1, blue: 0.1, alpha: 1)
                : x < 90 ? .init(deviceRed: 0.1, green: 0.2, blue: 0.8, alpha: 1) : .init(deviceRed: 1, green: 1, blue: 1, alpha: 1)
            rep.setColor(c, atX: x, y: y)
        } }
        let image = NSImage(size: NSSize(width: w, height: h)); image.addRepresentation(rep)
        let colors = PaletteExtractor.extract(from: image, count: 3)
        guard colors.count == 3 else { return XCTFail("got \(colors.count) colours") }
        func near(_ c: PaletteColor, _ r: Double, _ g: Double, _ b: Double) -> Bool {
            abs(c.r - r) < 12 && abs(c.g - g) < 12 && abs(c.b - b) < 12
        }
        XCTAssertTrue(near(colors[0], 204, 26, 26), colors[0].hex)
        XCTAssertTrue(near(colors[1], 26, 51, 204), colors[1].hex)
        XCTAssertTrue(near(colors[2], 255, 255, 255), colors[2].hex)
        // Same input, same answer.
        XCTAssertEqual(PaletteExtractor.extract(from: image, count: 3).map(\.hex), colors.map(\.hex))
        // Asking for more colours than the image has gives what's there.
        XCTAssertLessThanOrEqual(PaletteExtractor.extract(from: image, count: 6).count, 6)
    }

    func testNearestFindsAWadaPaletteFromItsOwnColours() throws {
        let wada = WadaDictionary.shared.palettes
        for n in [1, 150, 300] {
            let target = wada[n - 1]
            let found = try XCTUnwrap(PaletteExtractor.nearest(to: target.colors.reversed(), in: wada))
            XCTAssertEqual(found.palette.id, target.id)
            XCTAssertEqual(found.distance, 0, accuracy: 0.001)
        }
        // Covering only part of the colours costs: one of a palette's two colours
        // is not a perfect match for the pair.
        let lab = { (c: PaletteColor) in c.lab }
        let pair = wada[0].colors.map(lab)
        XCTAssertGreaterThan(PaletteExtractor.symmetricDistance([pair[0]], pair), 1)
        XCTAssertEqual(PaletteExtractor.symmetricDistance(pair, pair.reversed()), 0, accuracy: 0.001)
    }
}
