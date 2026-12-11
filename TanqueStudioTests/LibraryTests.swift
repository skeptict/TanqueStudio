import XCTest
@testable import Tanque_Studio

/// Labs → Library prototype: the metadata reading and index queries underneath the grid.
final class LibraryTests: XCTestCase {

    // MARK: — Takeout sidecar pairing

    func testSidecarPairsAcrossDifferentTruncation() {
        // Real names from the T9 Takeout: the sidecar's stem is one character shorter.
        let jsons = ["_a_cute_baby_elephant_flying_above_a_shimmerin(1).json",
                     "_a_cute_baby_elephant_flying_above_a_shimmerin.json"]
        XCTAssertEqual(TakeoutSidecar.match(imageName: "_a_cute_baby_elephant_flying_above_a_shimmering(1).png", among: jsons),
                       "_a_cute_baby_elephant_flying_above_a_shimmerin(1).json")
        XCTAssertEqual(TakeoutSidecar.match(imageName: "_a_cute_baby_elephant_flying_above_a_shimmering.png", among: jsons),
                       "_a_cute_baby_elephant_flying_above_a_shimmerin.json")
    }

    func testSidecarCounterMovesPastTrailingUnderscore() {
        // `…_bed_(1).png` pairs with `…_bed(1).json`: the underscore before the counter is dropped.
        let jsons = ["_a_cute_baby_elephant_dancing_in_a_a_messy_bed(1).json", "_a_cute_baby_elephant_dancing_in_a_a_messy_bed.json"]
        XCTAssertEqual(TakeoutSidecar.match(imageName: "_a_cute_baby_elephant_dancing_in_a_a_messy_bed_(1).png", among: jsons),
                       "_a_cute_baby_elephant_dancing_in_a_a_messy_bed(1).json")
        XCTAssertEqual(TakeoutSidecar.match(imageName: "_a_cute_baby_elephant_dancing_in_a_a_messy_bed_.png", among: jsons),
                       "_a_cute_baby_elephant_dancing_in_a_a_messy_bed.json")
    }

    func testSidecarNewerTakeoutNaming() {
        XCTAssertEqual(TakeoutSidecar.match(imageName: "IMG_1.png", among: ["IMG_1.png.supplemental-metadata.json", "IMG_10.json"]),
                       "IMG_1.png.supplemental-metadata.json")
    }

    func testSidecarNoMatchForUnrelatedNames() {
        XCTAssertNil(TakeoutSidecar.match(imageName: "ada_beach(2).png", among: ["ada_beach(3).json", "other(2).json"]))
    }

    func testSidecarFoundInSiblingTakeoutPart() throws {
        // Google split the export: the image is in "Takeout 10", its .json in "Takeout 9".
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("library-\(UUID().uuidString)")
        let imgDir = base.appendingPathComponent("Takeout 10/Google Photos/adorb")
        let jsonDir = base.appendingPathComponent("Takeout 9/Google Photos/adorb")
        try FileManager.default.createDirectory(at: imgDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: jsonDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: base.appendingPathComponent("Unrelated/Google Photos/adorb"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        try Data("{}".utf8).write(to: jsonDir.appendingPathComponent("raw_photo_analog_styl(16).json"))
        try Data("{}".utf8).write(to: base.appendingPathComponent("Unrelated/Google Photos/adorb/raw_photo_analog_styl(16).json"))

        let dirs = TakeoutSidecar.candidateDirectories(for: imgDir).map(\.standardizedFileURL.path)
        XCTAssertEqual(dirs.first, imgDir.standardizedFileURL.path)
        XCTAssertTrue(dirs.contains(jsonDir.standardizedFileURL.path))
        XCTAssertFalse(dirs.contains { $0.contains("Unrelated") }, "only Takeout parts are siblings")
        let listing = TakeoutSidecar.sidecarListing(for: imgDir)
        XCTAssertEqual(listing["raw_photo_analog_styl(16).json"].map { URL(fileURLWithPath: $0).standardizedFileURL.path },
                       jsonDir.appendingPathComponent("raw_photo_analog_styl(16).json").standardizedFileURL.path)
        XCTAssertTrue(TakeoutSidecar.isPartName("Takeout")); XCTAssertTrue(TakeoutSidecar.isPartName("Takeout 11"))
        XCTAssertFalse(TakeoutSidecar.isPartName("Takeout notes"))
    }

    // MARK: — Takeout description parsing

    /// The per-folder index must pick the same sidecar as the plain rule it replaced
    /// (same counter; stems prefix-related; longest overlap wins), and fast.
    func testSidecarIndexMatchesBruteForceOnALargeAlbum() {
        func brute(_ image: String, _ names: [String]) -> Int? {
            let im = TakeoutSidecar.stemAndCounter(image)
            var best: Int?
            for n in names {
                let sd = TakeoutSidecar.stemAndCounter(n)
                guard sd.counter == im.counter, im.stem.hasPrefix(sd.stem) || sd.stem.hasPrefix(im.stem) else { continue }
                best = max(best ?? 0, min(sd.stem.count, im.stem.count))
            }
            return best
        }
        var rng = SystemRandomNumberGenerator()
        let words = ["a_portrait", "a_portrait_of", "raw_photo", "raw_photo_analog_style", "elf", "elf_queen", "x"]
        var images: [String] = [], jsons: [String] = []
        for i in 0..<3000 {
            let stem = words[i % words.count] + "_" + String(i % 400)
            let counter = i % 3 == 0 ? "" : "(\(Int.random(in: 1...4, using: &rng)))"
            images.append(stem + counter + ".png")
            let cut = stem.prefix(max(1, stem.count - Int.random(in: 0...3, using: &rng)))
            jsons.append(cut + counter + ".json")
        }
        let start = Date()
        let index = TakeoutSidecar.Index(jsons)
        let fast = images.map { index.match(imageName: $0) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 1, "index + 3,000 lookups")
        for (image, fastHit) in zip(images.prefix(600), fast) {
            XCTAssertEqual(fastHit, index.match(imageName: image))
            let got = index.match(imageName: image)
            let want = brute(image, jsons)
            XCTAssertEqual(got == nil, want == nil, image)
            if let got {
                let a = TakeoutSidecar.stemAndCounter(image), b = TakeoutSidecar.stemAndCounter(got)
                XCTAssertEqual(min(a.stem.count, b.stem.count), want, image)
            }
        }
    }

    func testParsesDTParameterString() {
        let desc = "a cute baby elephant dancing in a a messy bed in a stylish loft apartment at duskSteps: 4, Sampler: Euler A Trailing, Guidance Scale: 1.0, Seed: 3623645019, Size: 1152x896, Model: flux_1_schnell_q5p.ckpt, Strength: 1.0, Seed Mode: NVIDIA GPU Compatible, Mask Blur Outset: -8"
        let m = TakeoutSidecar.parseDescription(desc)
        XCTAssertEqual(m.prompt, "a cute baby elephant dancing in a a messy bed in a stylish loft apartment at dusk")
        XCTAssertEqual(m.steps, 4)
        XCTAssertEqual(m.sampler, "Euler A Trailing")
        XCTAssertEqual(m.guidanceScale, 1.0)
        XCTAssertEqual(m.seed, 3623645019)
        XCTAssertEqual(m.width, 1152); XCTAssertEqual(m.height, 896)
        XCTAssertEqual(m.model, "flux_1_schnell_q5p.ckpt")
        XCTAssertEqual(m.seedMode, "NVIDIA GPU Compatible")
        XCTAssertTrue(m.loras.isEmpty)
    }

    func testParsesLoRAAndDoesNotConfuseNegativeOriginalSize() {
        let desc = "a warrior.-blurry, grainySteps: 6, Sampler: TCD, Guidance Scale: 5.0, Seed: 481050496, Size: 1408x704, Model: kwai_kolors_1.0_q6p_q8p.ckpt, Strength: 1.0, Shift: 0.5, Target Size: 1408x704, Original Size: 1408x704, Negative Original Size: 704x512, LoRA Model: hyper_sdxl_8_step_lora_f16.ckpt, LoRA Weight: 0.85"
        let m = TakeoutSidecar.parseDescription(desc)
        XCTAssertEqual(m.prompt, "a warrior.-blurry, grainy")
        XCTAssertEqual(m.width, 1408); XCTAssertEqual(m.height, 704)
        XCTAssertEqual(m.loras.map(\.file), ["hyper_sdxl_8_step_lora_f16.ckpt"])
        XCTAssertEqual(m.loras.first?.weight, 0.85)
        XCTAssertEqual(m.shift, 0.5)
    }

    // MARK: — PNG chunk reader

    private func chunk(_ type: String, _ body: [UInt8]) -> [UInt8] {
        let n = UInt32(body.count)
        return [UInt8(n >> 24), UInt8(n >> 16 & 0xff), UInt8(n >> 8 & 0xff), UInt8(n & 0xff)] + Array(type.utf8) + body + [0, 0, 0, 0]
    }

    private func makeDTPNG() -> Data {
        let json = #"{"c":"ada on a beach","uc":"blurry","model":"krea_2_turbo_q8p.ckpt","seed":42,"steps":8,"scale":4.5,"sampler":"Euler A Trailing","size":"1024x768","lora":[{"file":"hero_1000step_lora_f16.ckpt","weight":0.8}]}"#
        let escaped = json.replacingOccurrences(of: "\"", with: "&quot;")
        let xmp = "<x:xmpmeta><rdf:RDF><rdf:Description><exif:UserComment><rdf:Alt><rdf:li xml:lang=\"x-default\">\(escaped)</rdf:li></rdf:Alt></exif:UserComment></rdf:Description></rdf:RDF></x:xmpmeta>"
        let ihdr: [UInt8] = [0, 0, 4, 0, 0, 0, 3, 0, 8, 6, 0, 0, 0]          // 1024 × 768
        let itxt: [UInt8] = Array("XML:com.adobe.xmp".utf8) + [0, 0, 0, 0, 0] + Array(xmp.utf8)
        var bytes = LibraryPNGReader.signature
        bytes += chunk("IHDR", ihdr) + chunk("iTXt", itxt) + chunk("IDAT", [1, 2, 3, 4]) + chunk("IEND", [])
        return Data(bytes)
    }

    func testPNGReaderReadsSizeAndEscapedDrawThingsXMP() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("library-\(UUID().uuidString).png")
        try makeDTPNG().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let png = try XCTUnwrap(LibraryPNGReader.read(url: url))
        XCTAssertEqual(png.width, 1024); XCTAssertEqual(png.height, 768)
        let meta = try XCTUnwrap(PNGMetadataParser.parse(textChunks: png.chunks))
        XCTAssertEqual(meta.prompt, "ada on a beach")
        XCTAssertEqual(meta.negativePrompt, "blurry")
        XCTAssertEqual(meta.model, "krea_2_turbo_q8p.ckpt")
        XCTAssertEqual(meta.seed, 42)
        XCTAssertEqual(meta.loras.map(\.file), ["hero_1000step_lora_f16.ckpt"])

        let rec = LibraryRecordReader.read(fileURL: url, relativePath: "a.png", size: 1, modified: 100, sidecars: [:])
        XCTAssertEqual(rec.source, .png)
        XCTAssertEqual(rec.loras, ["hero_1000step_lora_f16.ckpt"])
        XCTAssertEqual(rec.taken, 100)
    }

    func testPNGReaderRejectsNonPNG() throws {
        // Takeout ".png" files are often JPEGs.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("library-\(UUID().uuidString).png")
        try Data([0xFF, 0xD8, 0xFF, 0xE0, 0, 0, 0, 0, 0, 0]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertNil(LibraryPNGReader.read(url: url))
    }

    func testRecordFallsBackToTakeoutSidecar() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("library-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let img = dir.appendingPathComponent("a_red_fox_in_the_snow_at_dawn(1).png")
        try Data([0xFF, 0xD8, 0xFF, 0xE0]).write(to: img)
        let side: [String: Any] = ["title": "a_red_fox_in_the_snow_at_dawn_99.png",
                                   "description": "a red fox in the snow at dawnSteps: 8, Sampler: DPM++ 2M Karras, Guidance Scale: 3.5, Seed: 99, Size: 1024x1024, Model: flux_1_dev_q5p.ckpt, Strength: 1.0",
                                   "photoTakenTime": ["timestamp": "1727630833"]]
        try JSONSerialization.data(withJSONObject: side).write(to: dir.appendingPathComponent("a_red_fox_in_the_snow_at_da(1).json"))
        let rec = LibraryRecordReader.read(fileURL: img, relativePath: img.lastPathComponent, size: 4, modified: 5,
                                           sidecars: TakeoutSidecar.sidecarListing(for: dir))
        XCTAssertEqual(rec.source, .takeoutSidecar)
        XCTAssertEqual(rec.prompt, "a red fox in the snow at dawn")
        XCTAssertEqual(rec.model, "flux_1_dev_q5p.ckpt")
        XCTAssertEqual(rec.seed, 99)
        XCTAssertEqual(rec.taken, 1727630833)
        XCTAssertEqual(rec.width, 1024)
    }

    // MARK: — Index

    private func makeIndex() throws -> (LibraryIndex, URL) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("library-\(UUID().uuidString).sqlite")
        return (try LibraryIndex(url: url), url)
    }

    private func rec(_ path: String, prompt: String?, model: String?, loras: [String] = [], w: Int = 1024, h: Int = 1024, taken: Double) -> LibraryRecord {
        LibraryRecord(relativePath: path, fileSize: 10, modified: taken, taken: taken, width: w, height: h,
                      prompt: prompt, model: model, loras: loras, source: prompt == nil ? .none : .png)
    }

    func testIndexSearchFiltersAndFacets() throws {
        let (idx, url) = try makeIndex()
        defer { try? FileManager.default.removeItem(at: url) }
        let root = try idx.addRoot(path: "/Volumes/T9/Draw Things/DT Archive", bookmark: nil)
        try idx.upsert(rootID: root, records: [
            rec("2024/ada-beach.png", prompt: "Ada laughing on a beach at sunset", model: "flux_1_dev_q5p.ckpt", loras: ["hero_1000step_lora_f16.ckpt"], taken: 300),
            rec("2024/manor.png", prompt: "Tanque Manor library, rain on the windows", model: "flux_1_dev_q5p.ckpt", w: 512, h: 768, taken: 200),
            rec("2023/milo.png", prompt: "Milo, bald, salt-and-pepper beard", model: "sd_xl_base_1.0_q6p_q8p.ckpt", taken: 100),
            rec("misc/nometa.jpg", prompt: nil, model: nil, taken: 50),
        ])
        var q = LibraryIndex.Query()
        XCTAssertEqual(try idx.count(q), 4)
        XCTAssertEqual(try idx.items(q, limit: 10, offset: 0).map(\.relativePath).first, "2024/ada-beach.png", "newest first")

        q.text = "beac"                                   // prefix match
        XCTAssertEqual(try idx.items(q, limit: 10, offset: 0).map(\.relativePath), ["2024/ada-beach.png"])
        q.text = "salt-and-pepper"                        // hyphens aren't FTS operators
        XCTAssertEqual(try idx.count(q), 1)
        q.text = "manor windows"                          // every word must match
        XCTAssertEqual(try idx.count(q), 1)
        q.text = "milo"                                   // file names are searchable too
        XCTAssertEqual(try idx.count(q), 1)

        q = LibraryIndex.Query(model: "flux_1_dev_q5p.ckpt")
        XCTAssertEqual(try idx.count(q), 2)
        q = LibraryIndex.Query(lora: "hero_1000step_lora_f16.ckpt")
        XCTAssertEqual(try idx.count(q), 1)
        q = LibraryIndex.Query(minSide: 1024)
        XCTAssertEqual(try idx.count(q), 3, "the 512×768 image is excluded")
        q = LibraryIndex.Query(onlyWithPrompt: true)
        XCTAssertEqual(try idx.count(q), 3)
        q = LibraryIndex.Query(from: Date(timeIntervalSince1970: 150), to: Date(timeIntervalSince1970: 250))
        XCTAssertEqual(try idx.items(q, limit: 10, offset: 0).map(\.relativePath), ["2024/manor.png"])
        q = LibraryIndex.Query(sort: .oldest)
        XCTAssertEqual(try idx.items(q, limit: 1, offset: 0).first?.relativePath, "misc/nometa.jpg")

        XCTAssertEqual(try idx.modelFacets(rootID: nil).first, LibraryIndex.Facet(name: "flux_1_dev_q5p.ckpt", count: 2))
        XCTAssertEqual(try idx.loraFacets(rootID: root).map(\.name), ["hero_1000step_lora_f16.ckpt"])
    }

    func testRescanUpdatesSearchAndPrunesMissingFiles() throws {
        let (idx, url) = try makeIndex()
        defer { try? FileManager.default.removeItem(at: url) }
        let root = try idx.addRoot(path: "/tmp/x", bookmark: nil)
        try idx.upsert(rootID: root, records: [rec("a.png", prompt: "an owl", model: "m", taken: 1),
                                               rec("b.png", prompt: "a heron", model: "m", taken: 2)])
        XCTAssertEqual(try idx.fingerprints(rootID: root)["a.png"]?.0, 10)

        // Second scan: a.png changed, b.png is gone.
        try idx.beginScan(rootID: root)
        try idx.upsert(rootID: root, records: [rec("a.png", prompt: "an eagle", model: "m", taken: 1)])
        XCTAssertEqual(try idx.pruneUnseen(rootID: root), 1)
        XCTAssertEqual(try idx.count(LibraryIndex.Query()), 1)
        XCTAssertEqual(try idx.count(LibraryIndex.Query(text: "owl")), 0, "FTS follows the update")
        XCTAssertEqual(try idx.count(LibraryIndex.Query(text: "eagle")), 1)
        XCTAssertEqual(try idx.count(LibraryIndex.Query(text: "heron")), 0, "FTS follows the delete")
    }

    func testUnchangedFilesSurviveRescanWhenMarkedSeen() throws {
        let (idx, url) = try makeIndex()
        defer { try? FileManager.default.removeItem(at: url) }
        let root = try idx.addRoot(path: "/tmp/y", bookmark: nil)
        try idx.upsert(rootID: root, records: [rec("a.png", prompt: "x", model: nil, taken: 1)])
        try idx.beginScan(rootID: root)
        try idx.markSeen(rootID: root, paths: ["a.png"])
        XCTAssertEqual(try idx.pruneUnseen(rootID: root), 0)
    }

    func testRemovingRootRemovesItsImages() throws {
        let (idx, url) = try makeIndex()
        defer { try? FileManager.default.removeItem(at: url) }
        let root = try idx.addRoot(path: "/tmp/z", bookmark: nil)
        try idx.upsert(rootID: root, records: [rec("a.png", prompt: "x", model: nil, loras: ["l"], taken: 1)])
        try idx.removeRoot(root)
        XCTAssertEqual(try idx.count(LibraryIndex.Query()), 0)
        XCTAssertTrue(try idx.loraFacets(rootID: nil).isEmpty)
    }

    func testFTSQueryQuotesEveryWord() {
        XCTAssertEqual(LibraryIndex.ftsQuery(#"ada "beach" NOT"#), #""ada"* "beach"* "NOT"*"#)
        XCTAssertNil(LibraryIndex.ftsQuery("  , "))
    }
}
