import XCTest
import SQLite3
import os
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
        XCTAssertEqual(try idx.pruneUnseen(rootID: root).count, 1)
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
        XCTAssertEqual(try idx.pruneUnseen(rootID: root).count, 0)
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

    private func copyRec(_ path: String, prompt: String, negative: String? = nil, seed: Int? = 7, w: Int = 1024,
                         source: LibraryRecord.MetaSource, core: String = "8|euler|4.00", params: String? = nil,
                         extras: Bool = false) -> LibraryRecord {
        LibraryRecord(relativePath: path, fileSize: 10, modified: 1, taken: 1, width: w, height: w,
                      prompt: prompt, negativePrompt: negative, model: "m.ckpt", seed: seed, source: source,
                      copyCore: seed == nil ? nil : core, copyParams: params, copyExtras: extras)
    }

    /// Same prompt, seed, model and size but different settings is a re-render, not a copy.
    func testCopiesMustAlsoMatchSettings() throws {
        let (idx, url) = try makeIndex()
        defer { try? FileManager.default.removeItem(at: url) }
        let root = try idx.addRoot(path: "/T9/x", bookmark: nil)
        try idx.upsert(rootID: root, records: [
            copyRec("a.png", prompt: "p", source: .png),
            copyRec("b.png", prompt: "p", source: .png, core: "8|euler|4.00|0.60"),            // img2img strength
            copyRec("t1.png", prompt: "p", source: .takeoutSidecar, params: "Steps: 8, Seed: 7"),
            copyRec("t2.png", prompt: "p", source: .takeoutSidecar, params: "Steps: 8, Seed: 7, CLIP Skip: 2"),
            copyRec("c1.png", prompt: "q", source: .png),
            copyRec("c2.png", prompt: "q", source: .takeoutSidecar, params: "Steps: 8, Control: canny", extras: true),
            copyRec("c3.png", prompt: "q", source: .takeoutSidecar, params: "Steps: 8, Control: canny", extras: true),
        ])
        let copies = Set(try idx.items(LibraryIndex.Query(onlyCopies: true), limit: 50, offset: 0).map(\.relativePath))
        // t1 and t2 each match a.png (a PNG has no params to compare), but not each other;
        // b.png differs in strength; c2/c3 used ControlNet so only match each other.
        XCTAssertEqual(copies, ["t1.png", "t2.png", "c3.png"])
    }

    func testCopySignatureFromParsedSettings() {
        let side = TakeoutSidecar.parseDescription("a fox-blurrySteps: 8, Sampler: Euler A, Guidance Scale: 4.0, Seed: 7, Size: 512x512, Model: m.ckpt, LoRA Model: l.ckpt, LoRA Weight: 0.8")
        var png = PNGMetadata(format: .drawThings)
        png.steps = 8; png.sampler = "euler a"; png.guidanceScale = 4; png.seed = 7
        png.loras = [PNGMetadataLoRA(file: "l.ckpt", weight: 0.8)]
        XCTAssertEqual(CopySignature.core(side), CopySignature.core(png))
        png.loras[0].weight = 0.6
        XCTAssertNotEqual(CopySignature.core(side), CopySignature.core(png))
        XCTAssertEqual(CopySignature.sidecarParams(side.rawText), "Steps: 8, Sampler: Euler A, Guidance Scale: 4.0, Seed: 7, Size: 512x512, Model: m.ckpt, LoRA Model: l.ckpt, LoRA Weight: 0.8")
        XCTAssertTrue(CopySignature.sidecarHasExtras("Steps: 8, Control: canny, Control Weight: 1"))
        XCTAssertTrue(CopySignature.pngHasExtras(["XML:com.adobe.xmp": "&quot;controls&quot;:[{&quot;file&quot;:&quot;c.ckpt&quot;}]"]))
        XCTAssertFalse(CopySignature.pngHasExtras(["parameters": #"{"controls":[],"upscaler":""}"#]))
    }

    func testFlagsFilterAndSurviveARescan() throws {
        let (idx, url) = try makeIndex()
        defer { try? FileManager.default.removeItem(at: url) }
        let root = try idx.addRoot(path: "/tmp/f", bookmark: nil)
        try idx.upsert(rootID: root, records: [rec("a.png", prompt: "owl", model: "m", taken: 1),
                                               rec("b.png", prompt: "heron", model: "m", taken: 2),
                                               rec("c.png", prompt: "crow", model: "m", taken: 3)])
        let ids = Dictionary(uniqueKeysWithValues: try idx.items(LibraryIndex.Query(), limit: 9, offset: 0).map { ($0.relativePath, $0.id) })
        try idx.setFlag(.rejected, ids: [ids["a.png"]!])
        try idx.setFlag(.picked, ids: [ids["b.png"]!])
        XCTAssertEqual(try idx.items(LibraryIndex.Query(flag: .rejected), limit: 9, offset: 0).map(\.relativePath), ["a.png"])
        XCTAssertEqual(try idx.count(LibraryIndex.Query(flag: .picked)), 1)
        XCTAssertEqual(try idx.count(LibraryIndex.Query(flag: .unflagged)), 1)
        XCTAssertEqual(try idx.flagCount(.rejected), 1)

        // A rescan that re-reads a changed file keeps its flag.
        try idx.beginScan(rootID: root)
        try idx.upsert(rootID: root, records: [rec("a.png", prompt: "owl, larger", model: "m", taken: 1)])
        XCTAssertEqual(try idx.detail(id: ids["a.png"]!)?.item.flag, .rejected)

        // Bulk: mark everything a search matches, then clear it.
        XCTAssertEqual(try idx.setFlag(.rejected, matching: LibraryIndex.Query(text: "crow")), 1)
        XCTAssertEqual(try idx.flagCount(.rejected), 2)
        try idx.setFlag(.none, matching: LibraryIndex.Query(flag: .rejected))
        XCTAssertEqual(try idx.flagCount(.rejected), 0)
    }

    /// The "has a copy elsewhere" filter lists every copy but one, prefers keeping a
    /// DT original over a re-encoded Takeout copy, and matches a Takeout sidecar's
    /// `prompt-negative` text against a PNG's separate prompt and negative.
    func testCopyFilterKeepsExactlyOneOfEachGroup() throws {
        let (idx, url) = try makeIndex()
        defer { try? FileManager.default.removeItem(at: url) }
        let dt = try idx.addRoot(path: "/T9/DT", bookmark: nil)
        let takeout = try idx.addRoot(path: "/T9/GoogleTakeoutKS", bookmark: nil)
        try idx.upsert(rootID: takeout, records: [
            copyRec("Takeout 9/album/fox.png", prompt: "a red fox-blurry, lowres", source: .takeoutSidecar),
            copyRec("Takeout 11/Photos/fox.png", prompt: "a red fox-blurry, lowres", source: .takeoutSidecar),
            copyRec("Takeout 9/album/hare.png", prompt: "a hare", source: .takeoutSidecar),          // only copy
            copyRec("Takeout 9/album/owl.png", prompt: "an owl", source: .takeoutSidecar),
            copyRec("Takeout 9/album/owl-other-seed.png", prompt: "an owl", seed: 8, source: .takeoutSidecar),
            copyRec("Takeout 9/album/owl-small.png", prompt: "an owl", w: 512, source: .takeoutSidecar),
            copyRec("Takeout 9/album/noseed.png", prompt: "a wren", seed: nil, source: .takeoutSidecar),
            copyRec("Takeout 11/album/noseed.png", prompt: "a wren", seed: nil, source: .takeoutSidecar),
        ])
        try idx.upsert(rootID: dt, records: [
            copyRec("fox.png", prompt: "a red fox", negative: "blurry, lowres", source: .png),       // the original
            copyRec("owl-a.png", prompt: "an owl", source: .png),
            copyRec("owl-b.png", prompt: "an owl ", source: .png),                                    // trailing space
        ])
        let q = LibraryIndex.Query(onlyCopies: true)
        let copies = Set(try idx.items(q, limit: 50, offset: 0).map(\.relativePath))
        XCTAssertEqual(copies, ["Takeout 9/album/fox.png", "Takeout 11/Photos/fox.png",
                                "Takeout 9/album/owl.png", "owl-b.png"],
                       "the DT originals fox.png and owl-a.png are kept; different seed/size and no seed aren't copies")

        let all = try idx.items(LibraryIndex.Query(), limit: 50, offset: 0)
        let id = { (p: String) in all.first { $0.relativePath == p }!.id }
        XCTAssertEqual(try idx.detail(id: id("Takeout 11/Photos/fox.png"))?.keptCopy?.relativePath, "fox.png")
        XCTAssertNil(try idx.detail(id: id("fox.png"))?.keptCopy)

        // Picking a copy makes it the one kept.
        try idx.setFlag(.picked, ids: [id("Takeout 9/album/owl.png")])
        let after = Set(try idx.items(q, limit: 50, offset: 0).map(\.relativePath))
        XCTAssertTrue(after.contains("owl-a.png") && after.contains("owl-b.png") && !after.contains("Takeout 9/album/owl.png"))

        // Marking everything the filter shows still leaves one of each group unmarked.
        try idx.setFlag(.rejected, matching: q)
        for group in [["fox.png", "Takeout 9/album/fox.png", "Takeout 11/Photos/fox.png"],
                      ["owl-a.png", "owl-b.png", "Takeout 9/album/owl.png"]] {
            let kept = try group.filter { try idx.detail(id: id($0))?.item.flag != .rejected }
            XCTAssertEqual(kept.count, 1, "\(group)")
        }
    }

    func testMigrationAddsFlagAndCopyColumnsToAnOldIndex() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lib-old-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        do {   // the first prototype's images table, without flag/dupkey
            var db: OpaquePointer?
            XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
            sqlite3_exec(db, """
                CREATE TABLE roots(id INTEGER PRIMARY KEY, path TEXT NOT NULL UNIQUE, bookmark BLOB, added REAL NOT NULL);
                CREATE TABLE images(id INTEGER PRIMARY KEY, root_id INTEGER NOT NULL REFERENCES roots(id) ON DELETE CASCADE,
                    relpath TEXT NOT NULL, size INTEGER NOT NULL, mtime REAL NOT NULL, taken REAL NOT NULL,
                    width INTEGER, height INTEGER, prompt TEXT, negative TEXT, model TEXT, sampler TEXT,
                    steps INTEGER, seed INTEGER, guidance REAL, loras TEXT, source INTEGER NOT NULL DEFAULT 0,
                    seen INTEGER NOT NULL DEFAULT 0, UNIQUE(root_id, relpath));
                INSERT INTO roots VALUES(1, '/x', NULL, 0);
                INSERT INTO images(root_id, relpath, size, mtime, taken, prompt, model, seed, source) VALUES
                    (1, 'a.png', 1, 1, 1, 'owl', 'm', 3, 1), (1, 'b.png', 1, 1, 2, 'owl', 'm', 3, 2);
                """, nil, nil, nil)
            sqlite3_close(db)
        }
        let idx = try LibraryIndex(url: url)
        XCTAssertEqual(try idx.count(LibraryIndex.Query(flag: .unflagged)), 2)
        // Old rows lack settings, so they can't be copies until re-read, and the next
        // scan re-reads them because their stored mtime no longer matches.
        XCTAssertEqual(try idx.count(LibraryIndex.Query(onlyCopies: true)), 0)
        XCTAssertEqual(try idx.needsRereadForCopies(), 2)
        XCTAssertEqual(try idx.fingerprints(rootID: 1)["a.png"]?.1, -1)
        _ = try LibraryIndex(url: url)   // reopening doesn't migrate (or clear mtimes) again
    }

    func testFTSQueryQuotesEveryWord() {
        XCTAssertEqual(LibraryIndex.ftsQuery(#"ada "beach" NOT"#), #""ada"* "beach"* "NOT"*"#)
        XCTAssertNil(LibraryIndex.ftsQuery("  , "))
    }

    // MARK: — Cull

    private func makeFolder(_ files: [String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("library-cull-\(UUID().uuidString)", isDirectory: true)
        for f in files {
            let url = root.appendingPathComponent(f)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(f.utf8).write(to: url)
        }
        return root
    }

    private func exists(_ root: URL, _ path: String) -> Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path)
    }

    func testCullMovesKeepingPathsAndRestorePutsThemBack() throws {
        let root = try makeFolder(["a.png", "album/b.png", "album/keep.png", "album/b.json"])
        defer { try? FileManager.default.removeItem(at: root) }
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let r = try LibraryCull.move([.init(id: 1, relativePath: "a.png", size: 5),
                                      .init(id: 2, relativePath: "album/b.png", size: 11)], rootURL: root, date: date)
        XCTAssertEqual(r.movedIDs, [1, 2])
        XCTAssertEqual(r.bytes, 16)
        XCTAssertTrue(r.failures.isEmpty)
        let batchPath = "Tanque Cull/" + LibraryCull.batchName(for: date)
        XCTAssertEqual(r.batchURL.standardizedFileURL.path, root.appendingPathComponent(batchPath).standardizedFileURL.path)
        XCTAssertFalse(exists(root, "a.png")); XCTAssertFalse(exists(root, "album/b.png"))
        XCTAssertTrue(exists(root, batchPath + "/a.png")); XCTAssertTrue(exists(root, batchPath + "/album/b.png"))
        XCTAssertTrue(exists(root, "album/keep.png")); XCTAssertTrue(exists(root, "album/b.json"), "sidecars stay put")

        let batches = LibraryCull.batches(rootURL: root)
        XCTAssertEqual(batches.count, 1)
        XCTAssertEqual(batches.first?.present, 2)
        XCTAssertEqual(batches.first?.presentBytes, 16)
        XCTAssertEqual(batches.first?.entries.map(\.path), ["a.png", "album/b.png"])

        let back = LibraryCull.restore(batchURL: r.batchURL, rootURL: root)
        XCTAssertEqual(back.restored, ["a.png", "album/b.png"])
        XCTAssertTrue(back.batchRemoved)
        XCTAssertTrue(exists(root, "a.png")); XCTAssertTrue(exists(root, "album/b.png"))
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("album/b.png"), encoding: .utf8), "album/b.png")
        XCTAssertFalse(exists(root, "Tanque Cull"), "an emptied Cull folder goes away")
        XCTAssertTrue(LibraryCull.batches(rootURL: root).isEmpty)
    }

    func testRestoreNeverOverwritesAndKeepsWhatItCouldNotPutBack() throws {
        let root = try makeFolder(["a.png", "b.png"])
        defer { try? FileManager.default.removeItem(at: root) }
        let r = try LibraryCull.move([.init(id: 1, relativePath: "a.png", size: 5),
                                      .init(id: 2, relativePath: "b.png", size: 5)], rootURL: root)
        try Data("new".utf8).write(to: root.appendingPathComponent("a.png"))   // something new took a.png's place

        let back = LibraryCull.restore(batchURL: r.batchURL, rootURL: root)
        XCTAssertEqual(back.restored, ["b.png"])
        XCTAssertEqual(back.blocked, ["a.png"])
        XCTAssertFalse(back.batchRemoved)
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("a.png"), encoding: .utf8), "new")
        let left = LibraryCull.batches(rootURL: root)
        XCTAssertEqual(left.first?.entries.map(\.path), ["a.png"], "the manifest now lists only what's still there")
        XCTAssertEqual(left.first?.present, 1)
    }

    func testCullSkipsWhatItCannotMoveAndBatchNamesDoNotCollide() throws {
        let root = try makeFolder(["a.png", "b.png"])
        defer { try? FileManager.default.removeItem(at: root) }
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let first = try LibraryCull.move([.init(id: 1, relativePath: "a.png", size: 1),
                                          .init(id: 9, relativePath: "gone.png", size: 1),
                                          .init(id: 8, relativePath: "../escape.png", size: 1)], rootURL: root, date: date)
        XCTAssertEqual(first.movedIDs, [1])
        XCTAssertEqual(first.failures.map(\.path), ["gone.png", "../escape.png"])
        XCTAssertEqual(LibraryCull.readManifest(first.batchURL)?.entries.map(\.path), ["a.png"])

        let second = try LibraryCull.move([.init(id: 2, relativePath: "b.png", size: 1)], rootURL: root, date: date)
        XCTAssertNotEqual(first.batchURL, second.batchURL)
        XCTAssertTrue(second.batchURL.lastPathComponent.hasSuffix("(2)"))
        XCTAssertEqual(LibraryCull.batches(rootURL: root).count, 2)

        // A batch where nothing moved leaves nothing behind.
        let none = try LibraryCull.move([.init(id: 3, relativePath: "missing.png", size: 1)], rootURL: root,
                                        date: date.addingTimeInterval(60))
        XCTAssertTrue(none.movedIDs.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: none.batchURL.path))
    }

    func testInterruptedCullCanStillBeRestored() throws {
        // A manifest written before the moves lists files that never moved: restore
        // puts back what did move and counts the rest as missing.
        let root = try makeFolder(["Tanque Cull/x/a.png", "b.png"])
        defer { try? FileManager.default.removeItem(at: root) }
        let batch = root.appendingPathComponent("Tanque Cull/x")
        let m = LibraryCull.Manifest(created: Date(), rootPath: root.path,
                                     entries: [.init(path: "a.png", size: 1), .init(path: "b.png", size: 1)])
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601
        try e.encode(m).write(to: batch.appendingPathComponent("manifest.json"))

        let back = LibraryCull.restore(batchURL: batch, rootURL: root)
        XCTAssertEqual(back.restored, ["a.png"])
        XCTAssertEqual(back.missing, 1)
        XCTAssertTrue(back.batchRemoved)
        XCTAssertTrue(exists(root, "a.png")); XCTAssertTrue(exists(root, "b.png"))
    }

    func testIndexTalliesRejectsAndDropsCulledRows() throws {
        let (idx, url) = try makeIndex()
        defer { try? FileManager.default.removeItem(at: url) }
        let r1 = try idx.addRoot(path: "/tmp/one", bookmark: nil)
        let r2 = try idx.addRoot(path: "/tmp/two", bookmark: nil)
        try idx.upsert(rootID: r1, records: [rec("a.png", prompt: "owl", model: "m", loras: ["l.safetensors"], taken: 1),
                                             rec("x/b.png", prompt: "heron", model: "m", taken: 2),
                                             rec("x/c.png", prompt: "crow", model: "m", taken: 3),
                                             rec("y/d.png", prompt: "wren", model: "m", taken: 4)])
        try idx.upsert(rootID: r2, records: [rec("e.png", prompt: "kite", model: "m", taken: 5)])
        let ids = Dictionary(uniqueKeysWithValues: try idx.items(LibraryIndex.Query(), limit: 9, offset: 0).map { ($0.relativePath, $0.id) })
        try idx.setFlag(.rejected, ids: [ids["a.png"]!, ids["x/b.png"]!, ids["x/c.png"]!, ids["e.png"]!])

        let tally = try idx.rejectedTally().sorted { $0.rootID < $1.rootID }
        XCTAssertEqual(tally, [.init(rootID: r1, count: 3, bytes: 30, folders: 2),   // the root itself and x/
                               .init(rootID: r2, count: 1, bytes: 10, folders: 1)])
        XCTAssertEqual(try idx.rejectedCandidates(rootID: r1).map(\.relativePath), ["a.png", "x/b.png", "x/c.png"])

        try idx.deleteImages(ids: [ids["a.png"]!, ids["x/b.png"]!])
        XCTAssertEqual(try idx.totalCount(rootID: r1), 2)
        XCTAssertEqual(try idx.count(LibraryIndex.Query(text: "owl")), 0, "search text goes with the row")
        XCTAssertTrue(try idx.loraFacets(rootID: nil).isEmpty, "LoRA rows go with the row")
    }

    func testScanSkipsTheCullFolder() async throws {
        let root = try makeFolder(["a.png", "Tanque Cull/2026-12-11 10.00.00/b.png"])
        let (idx, url) = try makeIndex()
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: url) }
        _ = idx
        let db = try LibraryDatabase(url: url)
        let rootID = try await db.perform { try $0.addRoot(path: root.standardizedFileURL.path, bookmark: nil) }
        _ = await LibraryScanner.run(rootID: rootID, rootURL: root, db: db) { _ in }
        let paths = try await db.perform { try $0.items(LibraryIndex.Query(), limit: 9, offset: 0).map(\.relativePath) }
        XCTAssertEqual(paths, ["a.png"])
    }

    /// Adding a large folder froze the app: under the project's default MainActor
    /// isolation the whole scan ran on the main thread (seen in a `sample`, 2026-12-20).
    /// This test runs on the main actor and awaits the scan directly, the worst case.
    func testScanRunsOffTheMainThread() async throws {
        let root = try makeFolder(["a.png", "b.jpg", "sub/c.png"])
        let (idx, url) = try makeIndex()
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: url) }
        _ = idx
        let db = try LibraryDatabase(url: url)
        let rootID = try await db.perform { try $0.addRoot(path: root.standardizedFileURL.path, bookmark: nil) }

        let reports = OSAllocatedUnfairLock(initialState: (count: 0, onMain: 0))
        _ = await LibraryScanner.run(rootID: rootID, rootURL: root, db: db) { _ in
            let main = pthread_main_np() != 0
            reports.withLock { $0.count += 1; if main { $0.onMain += 1 } }
        }
        let seen = reports.withLock { $0 }
        XCTAssertGreaterThan(seen.count, 0, "the scan reports progress")
        XCTAssertEqual(seen.onMain, 0, "the scan's progress came from the main thread")

        let paths = try await db.perform { try $0.items(LibraryIndex.Query(), limit: 9, offset: 0).map(\.relativePath) }
        XCTAssertEqual(Set(paths), ["a.png", "b.jpg", "sub/c.png"], "and it still indexes everything")
    }

    /// `images.id` is a plain rowid: removing the newest folder frees its ids for the
    /// next images added. Their cached thumbnails must go with the rows, or a new image
    /// shows an old picture (seen in the app: a restored image showed another's thumbnail).
    func testRemovedRowsTakeTheirThumbnailsWithThem() throws {
        let (idx, url) = try makeIndex()
        let thumbDir = FileManager.default.temporaryDirectory.appendingPathComponent("library-thumbs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: thumbDir) }
        let keep = try idx.addRoot(path: "/tmp/keep", bookmark: nil)
        try idx.upsert(rootID: keep, records: [rec("k.png", prompt: "owl", model: "m", taken: 1)])
        let temp = try idx.addRoot(path: "/tmp/temp", bookmark: nil)
        try idx.upsert(rootID: temp, records: [rec("a.png", prompt: "heron", model: "m", taken: 2),
                                               rec("b.png", prompt: "crow", model: "m", taken: 3)])
        let tempIDs = Set(try idx.items(LibraryIndex.Query(rootID: temp), limit: 9, offset: 0).map(\.id))

        let thumbs = LibraryThumbnails(directory: thumbDir)
        for id in try idx.items(LibraryIndex.Query(), limit: 9, offset: 0).map(\.id) {
            try Data([0xFF]).write(to: thumbDir.appendingPathComponent("\(id).jpg"))
        }
        XCTAssertEqual(Set(try idx.removeRoot(temp)), tempIDs)
        let maxID = try idx.maxImageID()

        // The freed ids really are handed out again.
        let again = try idx.addRoot(path: "/tmp/again", bookmark: nil)
        try idx.upsert(rootID: again, records: [rec("z.png", prompt: "wren", model: "m", taken: 4)])
        XCTAssertTrue(tempIDs.contains(try idx.maxImageID()), "SQLite reused a freed id")

        // Sweeping above the top id that remained clears exactly the stale ones.
        thumbs.removeAll(above: maxID)
        let left = Set(try FileManager.default.contentsOfDirectory(atPath: thumbDir.path))
        XCTAssertEqual(left, ["\(maxID).jpg"])
        XCTAssertEqual(try idx.pruneUnseen(rootID: again).count, 0)
    }

    // MARK: — Browsing with the keys (grid and large view)

    @MainActor private func waitUntil(_ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<200 {
            if done() { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTFail("timed out waiting for \(what)")
    }

    /// Paging past the first page loads more, and a refresh from elsewhere (a drive
    /// mounting, a project change) keeps the place instead of dropping back to page one,
    /// which would deselect the image and close the large view on it.
    @MainActor func testPagingLoadsMoreAndARefreshKeepsThePlace() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("library-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let idx = try LibraryIndex(url: dir.appendingPathComponent("library.sqlite"))
        let root = try idx.addRoot(path: "/Volumes/None/A", bookmark: nil)
        try idx.upsert(rootID: root, records: (0..<600).map { rec("\($0).png", prompt: "owl", model: "m", taken: Double($0)) })

        let store = LibraryStore(directory: dir, defaults: try scratchDefaults())
        try await waitUntil("the first page") { store.items.count == store.pageSize }
        store.moveSelection(.right, columns: 4)
        XCTAssertEqual(store.selectedID, store.items[0].id, "nothing selected starts at the first")
        store.moveSelection(.down, columns: 4)
        XCTAssertEqual(store.selectedID, store.items[4].id)
        store.moveSelection(.up, columns: 4)
        store.moveSelection(.left, columns: 4)
        XCTAssertEqual(store.selectedID, store.items[0].id, "stops at the start")

        for _ in 0..<(store.pageSize - 1) { store.moveSelection(.right, columns: 4) }
        try await waitUntil("the second page") { store.items.count == 2 * store.pageSize }
        for _ in 0..<10 { store.moveSelection(.right, columns: 4) }
        let deep = store.selectedID
        XCTAssertEqual(deep, store.items[store.pageSize + 9].id)

        store.reload()
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(store.items.count, 2 * store.pageSize)
        XCTAssertEqual(store.selectedID, deep, "a refresh keeps the place")

        store.query.sort = .oldest
        try await waitUntil("the new search") { store.items.count == store.pageSize }
        XCTAssertNil(store.selectedID, "a new search starts from the top")
    }

    @MainActor func testMarkingOneImageMovesOnAndABatchStays() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("library-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let idx = try LibraryIndex(url: dir.appendingPathComponent("library.sqlite"))
        let root = try idx.addRoot(path: "/Volumes/None/A", bookmark: nil)
        try idx.upsert(rootID: root, records: (0..<3).map { rec("\($0).png", prompt: "owl", model: "m", taken: Double($0)) })
        let store = LibraryStore(directory: dir, defaults: try scratchDefaults())
        try await waitUntil("the images") { store.items.count == 3 }

        XCTAssertFalse(store.markSelection(key: "x"), "nothing selected, nothing marked")
        store.click(store.items[0].id, modifiers: [])
        XCTAssertTrue(store.markSelection(key: "X"))
        XCTAssertEqual(store.items.map(\.flag), [.rejected, .none, .none])
        XCTAssertEqual(store.selectedID, store.items[1].id, "moves on to the next")

        store.click(store.items[2].id, modifiers: .command)
        XCTAssertTrue(store.markSelection(key: "p"))
        XCTAssertEqual(store.items.map(\.flag), [.rejected, .picked, .picked])
        XCTAssertEqual(store.selectedIDs.count, 2, "a batch stays selected")
    }

    // MARK: — NSFW tags

    private func scratchDefaults() throws -> UserDefaults {
        let name = "library-tests-\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: name) }
        return try XCTUnwrap(UserDefaults(suiteName: name))
    }

    func testRatingHidesImagesFromEveryQuery() throws {
        let (idx, url) = try makeIndex()
        defer { try? FileManager.default.removeItem(at: url) }
        let root = try idx.addRoot(path: "/Volumes/T9/A", bookmark: nil)
        try idx.upsert(rootID: root, records: ["a", "b", "c", "d"].enumerated().map { rec("\($1).png", prompt: "owl", model: "m", taken: Double($0)) })
        let id = Dictionary(uniqueKeysWithValues: try idx.items(LibraryIndex.Query(), limit: 9, offset: 0).map { ($0.relativePath, $0.id) })
        let project = try idx.createProject(name: "P")
        try idx.addToProject(project, imageIDs: [id["a.png"]!, id["b.png"]!])
        try idx.setCover(projectID: project, imageID: id["a.png"]!)

        try idx.setRating(.nsfw, ids: [id["a.png"]!])
        try idx.setRating(.maybe, ids: [id["b.png"]!])
        try idx.setRating(.safe, ids: [id["c.png"]!])
        XCTAssertEqual(try ids(idx, LibraryIndex.Query(rating: .nsfw)), ["a.png"])
        XCTAssertEqual(try ids(idx, LibraryIndex.Query(rating: .unchecked)), ["d.png"])
        XCTAssertEqual(try idx.hiddenCount(LibraryIndex.Query()), 0, "nothing is hidden with the switch off")

        idx.hidesSensitive = true
        XCTAssertEqual(try ids(idx, LibraryIndex.Query()), ["c.png", "d.png"], "unchecked images stay visible")
        XCTAssertEqual(try idx.count(LibraryIndex.Query()), 2)
        XCTAssertEqual(try idx.hiddenCount(LibraryIndex.Query()), 2)
        XCTAssertEqual(try idx.hiddenCount(LibraryIndex.Query(text: "owl", rating: .nsfw)), 1)
        XCTAssertEqual(try idx.projects().first?.count, 0)
        XCTAssertNil(try idx.projects().first?.coverID, "a hidden image is never a cover")

        XCTAssertEqual(try idx.setFlag(.rejected, matching: LibraryIndex.Query()), 2, "acts only on what's shown")
        try idx.setFlag(.rejected, ids: [id["a.png"]!])
        XCTAssertEqual(try idx.hiddenRejectedCount(), 1)
    }

    func testRatingSurvivesRescanAndReaddingAndUndoes() throws {
        let (idx, url) = try makeIndex()
        defer { try? FileManager.default.removeItem(at: url) }
        let root = try idx.addRoot(path: "/Volumes/T9/A", bookmark: nil)
        let records = [rec("a.png", prompt: "owl", model: "m", taken: 1), rec("b.png", prompt: "owl", model: "m", taken: 2)]
        try idx.upsert(rootID: root, records: records)
        XCTAssertEqual(try idx.setRating(.maybe, matching: LibraryIndex.Query()), 2)
        try idx.upsert(rootID: root, records: records)
        XCTAssertEqual(try idx.count(LibraryIndex.Query(rating: .maybe)), 2, "a rescan keeps tags")

        try idx.removeRoot(root)
        let other = try idx.addRoot(path: "/Volumes/T9/B", bookmark: nil)
        try idx.upsert(rootID: other, records: records)
        XCTAssertEqual(try idx.count(LibraryIndex.Query(rating: .unchecked)), 2, "same names and reused ids in another folder aren't tagged")
        let again = try idx.addRoot(path: "/Volumes/T9/A", bookmark: nil)
        try idx.upsert(rootID: again, records: records)
        XCTAssertEqual(try idx.count(LibraryIndex.Query(rootID: again, rating: .maybe)), 2, "the folder's tags come back with it")

        let one = try XCTUnwrap(idx.items(LibraryIndex.Query(rootID: again), limit: 1, offset: 0).first?.id)
        let before = try idx.setRating(.unchecked, ids: [one])
        XCTAssertEqual(before.map(\.rating), [.maybe])
        XCTAssertEqual(try idx.detail(id: one)?.item.rating, .unchecked)
        try idx.restoreRatings(before)
        XCTAssertEqual(try idx.detail(id: one)?.item.rating, .maybe)
        _ = try LibraryIndex(url: url)   // reopening migrates nothing twice
    }

    @MainActor func testTaggingHidesAtOnceMovesOnAndUndoes() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("library-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let idx = try LibraryIndex(url: dir.appendingPathComponent("library.sqlite"))
        let root = try idx.addRoot(path: "/Volumes/None/A", bookmark: nil)
        try idx.upsert(rootID: root, records: (0..<4).map { rec("\($0).png", prompt: "owl", model: "m", taken: Double($0)) })
        let store = LibraryStore(directory: dir, defaults: try scratchDefaults())
        try await waitUntil("the images") { store.items.count == 4 }
        XCTAssertTrue(store.hidesSensitive, "hidden until you turn it off")
        let ids = store.items.map(\.id)

        store.click(ids[1], modifiers: [])
        XCTAssertTrue(store.markSelection(key: "s"))
        XCTAssertEqual(store.items.count, 4, "a safe image stays")
        XCTAssertEqual(store.selectedID, ids[2])
        XCTAssertTrue(store.markSelection(key: "n"))
        XCTAssertEqual(store.items.map(\.id), [ids[0], ids[1], ids[3]])
        XCTAssertEqual(store.selectedID, ids[3], "on to the next, skipping none")
        XCTAssertEqual(store.total, 3)
        XCTAssertEqual(store.hiddenCount, 1)

        try await waitUntil("Undo") { store.lastRatingChange.map(\.id) == [ids[2]] }
        store.undoRating()
        try await waitUntil("the image to come back") { store.items.map(\.id) == ids }
        XCTAssertEqual(store.items[2].rating, .unchecked)

        store.setRating(.nsfw, ids: [ids[0]])
        try await waitUntil("the tag") { store.lastRatingChange.map(\.id) == [ids[0]] }
        store.hidesSensitive = false
        try await waitUntil("hidden images to show") { store.items.count == 4 }
        XCTAssertEqual(store.items[0].rating, .nsfw)
    }

    @MainActor func testTaggingASelectionShowsInItsPanel() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("library-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let idx = try LibraryIndex(url: dir.appendingPathComponent("library.sqlite"))
        let root = try idx.addRoot(path: "/Volumes/None/A", bookmark: nil)
        try idx.upsert(rootID: root, records: (0..<4).map { rec("\($0).png", prompt: "owl", model: "m", taken: Double($0)) })
        let store = LibraryStore(directory: dir, defaults: try scratchDefaults())
        try await waitUntil("the images") { store.items.count == 4 }
        let ids = store.items.map(\.id)

        store.click(ids[0], modifiers: [])
        store.click(ids[2], modifiers: .shift)
        XCTAssertEqual(store.selectionRatings.map(\.rating), [.unchecked])
        XCTAssertTrue(store.markSelection(key: "s"))
        XCTAssertEqual(store.selectedIDs.count, 3, "a batch stays selected")
        XCTAssertEqual(store.selectionRatings.map(\.rating), [.safe])
        XCTAssertEqual(store.selectionRatings.map(\.count), [3])
        //SNAP1

        store.click(ids[3], modifiers: .command)
        XCTAssertEqual(store.selectionRatings.map(\.rating), [.safe, .unchecked])
        XCTAssertEqual(store.selectionRatings.map(\.count), [3, 1])
        //SNAP2
        try await waitUntil("the tags to be saved") { store.lastRatingChange.count == 3 }
        XCTAssertEqual(try idx.items(LibraryIndex.Query(), limit: 10, offset: 0).filter { $0.rating == .safe }.count, 3)
    }

    /// Working through "Not marked" while it loads: the ones just marked no longer match,
    /// and counting them in the offset skipped that many images.
    @MainActor func testMarkingThroughAFilterSkipsNoImages() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("library-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let idx = try LibraryIndex(url: dir.appendingPathComponent("library.sqlite"))
        let root = try idx.addRoot(path: "/Volumes/None/A", bookmark: nil)
        try idx.upsert(rootID: root, records: (0..<400).map { rec("\($0).png", prompt: "owl", model: "m", taken: Double($0)) })
        let store = LibraryStore(directory: dir, defaults: try scratchDefaults())
        store.query.flag = .unflagged
        try await waitUntil("the first page") { store.total == 400 && store.items.count == store.pageSize }
        store.setFlag(.rejected, ids: store.items.prefix(100).map(\.id))
        try await waitUntil("the marks") { store.rejectedCount == 100 }
        store.loadMoreIfNeeded(current: try XCTUnwrap(store.items.last))
        try await waitUntil("the rest") { store.items.count == 400 }
        XCTAssertEqual(Set(store.items.map(\.id)).count, 400)
    }

    // MARK: — Projects (phase 2a)

    private func ids(_ idx: LibraryIndex, _ q: LibraryIndex.Query) throws -> Set<String> {
        Set(try idx.items(q, limit: 100, offset: 0).map(\.relativePath))
    }

    func testProjectMembershipAndFilter() throws {
        let (idx, url) = try makeIndex()
        defer { try? FileManager.default.removeItem(at: url) }
        let root = try idx.addRoot(path: "/Volumes/T9/A", bookmark: nil)
        try idx.upsert(rootID: root, records: [
            rec("ada.png", prompt: "Ada on a beach", model: "m", taken: 3),
            rec("manor.png", prompt: "Tanque Manor in rain", model: "m", taken: 2),
            rec("milo.png", prompt: "Milo", model: "m", taken: 1),
        ])
        let all = try idx.items(LibraryIndex.Query(), limit: 10, offset: 0)
        let ada = all.first { $0.relativePath == "ada.png" }!.id, milo = all.first { $0.relativePath == "milo.png" }!.id

        let p = try idx.createProject(name: "Manor")
        XCTAssertEqual(try idx.addToProject(p, imageIDs: [ada, milo]), 2)
        XCTAssertEqual(try idx.addToProject(p, imageIDs: [ada]), 0, "adding twice is a no-op")
        XCTAssertEqual(try ids(idx, LibraryIndex.Query(projectID: p)), ["ada.png", "milo.png"])
        XCTAssertEqual(try ids(idx, LibraryIndex.Query(text: "beach", projectID: p)), ["ada.png"], "filters combine with a project")
        XCTAssertEqual(try idx.projectIDs(containing: ada), [p])

        // Add everything a search matches.
        XCTAssertEqual(try idx.addToProject(p, matching: LibraryIndex.Query(text: "rain")), 1)
        XCTAssertEqual(try idx.count(LibraryIndex.Query(projectID: p)), 3)

        try idx.removeFromProject(p, imageIDs: [milo])
        XCTAssertEqual(try ids(idx, LibraryIndex.Query(projectID: p)), ["ada.png", "manor.png"])

        let listed = try XCTUnwrap(try idx.projects().first)
        XCTAssertEqual(listed.name, "Manor"); XCTAssertEqual(listed.count, 2); XCTAssertFalse(listed.isSmart)

        try idx.deleteProject(p)
        XCTAssertTrue(try idx.projects().isEmpty)
        XCTAssertEqual(try idx.count(LibraryIndex.Query()), 3, "deleting a project leaves its images")
    }

    /// The reason membership is keyed by path: SQLite reuses image and root ids.
    func testProjectSurvivesRemovingAndReaddingAFolder() throws {
        let (idx, url) = try makeIndex()
        defer { try? FileManager.default.removeItem(at: url) }
        let a = try idx.addRoot(path: "/Volumes/T9/A", bookmark: nil)
        try idx.upsert(rootID: a, records: [rec("one.png", prompt: "one", model: "m", taken: 1)])
        let one = try idx.items(LibraryIndex.Query(), limit: 1, offset: 0)[0].id
        let p = try idx.createProject(name: "Keep")
        try idx.addToProject(p, imageIDs: [one])

        try idx.removeRoot(a)
        XCTAssertEqual(try idx.count(LibraryIndex.Query(projectID: p)), 0, "gone from the index, so not shown")
        // Another folder takes the freed ids first: an id-keyed project would now show its image.
        let b = try idx.addRoot(path: "/Volumes/T9/B", bookmark: nil)
        try idx.upsert(rootID: b, records: [rec("other.png", prompt: "other", model: "m", taken: 2)])
        XCTAssertEqual(try idx.count(LibraryIndex.Query(projectID: p)), 0, "a reused id must not join the project")

        let again = try idx.addRoot(path: "/Volumes/T9/A", bookmark: nil)
        try idx.upsert(rootID: again, records: [rec("one.png", prompt: "one", model: "m", taken: 1)])
        XCTAssertEqual(try ids(idx, LibraryIndex.Query(projectID: p)), ["one.png"], "back in the project after re-adding")
    }

    func testProjectCoverIsChosenElseFirstAdded() throws {
        let (idx, url) = try makeIndex()
        defer { try? FileManager.default.removeItem(at: url) }
        let root = try idx.addRoot(path: "/r", bookmark: nil)
        try idx.upsert(rootID: root, records: [rec("a.png", prompt: "a", model: "m", taken: 1),
                                               rec("b.png", prompt: "b", model: "m", taken: 2)])
        let all = try idx.items(LibraryIndex.Query(), limit: 10, offset: 0)
        let a = all.first { $0.relativePath == "a.png" }!.id, b = all.first { $0.relativePath == "b.png" }!.id
        let p = try idx.createProject(name: "P")
        try idx.addToProject(p, imageIDs: [a])
        try idx.addToProject(p, imageIDs: [b])
        XCTAssertEqual(try idx.projects()[0].coverID, a, "first added")
        try idx.setCover(projectID: p, imageID: b)
        XCTAssertEqual(try idx.projects()[0].coverID, b, "chosen")
    }

    func testSmartProjectStoresTheSearch() throws {
        let (idx, url) = try makeIndex()
        defer { try? FileManager.default.removeItem(at: url) }
        let root = try idx.addRoot(path: "/r", bookmark: nil)
        try idx.upsert(rootID: root, records: [
            rec("a.png", prompt: "Ezra at the manor", model: "m", loras: ["manor_v3.ckpt"], taken: 1),
            rec("b.png", prompt: "Ezra in town", model: "m", taken: 2),
        ])
        let rule = LibraryIndex.Query(text: "ezra", lora: "manor_v3.ckpt", projectID: 99)
        let p = try idx.createProject(name: "Ezra at the manor", rule: rule)
        let listed = try XCTUnwrap(try idx.projects().first { $0.id == p })
        XCTAssertTrue(listed.isSmart)
        XCTAssertNil(listed.rule?.projectID, "a saved search never pins a manual project")
        XCTAssertEqual(listed.rule?.text, "ezra")
        XCTAssertEqual(listed.count, 1)
        try idx.setRule(LibraryIndex.Query(text: "ezra"), projectID: p)
        XCTAssertEqual(try idx.projects().first { $0.id == p }?.count, 2)
    }

    func testSavedQueryDecodesWithMissingKeys() throws {
        let q = try JSONDecoder().decode(LibraryIndex.Query.self, from: Data(#"{"text":"fox","flag":"Picked"}"#.utf8))
        XCTAssertEqual(q, LibraryIndex.Query(text: "fox", flag: .picked))
        let round = try JSONDecoder().decode(LibraryIndex.Query.self, from: JSONEncoder().encode(
            LibraryIndex.Query(model: "m", minSide: 768, from: Date(timeIntervalSince1970: 5), sort: .oldest, onlyCopies: true)))
        XCTAssertEqual(round, LibraryIndex.Query(model: "m", minSide: 768, from: Date(timeIntervalSince1970: 5), sort: .oldest, onlyCopies: true))
    }

    func testCopyOutNeverOverwrites() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("copyout-\(UUID().uuidString)")
        let src1 = base.appendingPathComponent("r1"), src2 = base.appendingPathComponent("r2"), dest = base.appendingPathComponent("out")
        for d in [src1, src2, dest] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        defer { try? FileManager.default.removeItem(at: base) }
        try Data("one".utf8).write(to: src1.appendingPathComponent("same.png"))
        try Data("two".utf8).write(to: src2.appendingPathComponent("same.png"))
        let r = LibraryCopyOut.copy([(1, "same.png"), (2, "same.png"), (3, "gone.png")],
                                    rootPaths: [1: src1.path, 2: src2.path], to: dest)
        XCTAssertEqual(r.copied, 2); XCTAssertEqual(r.offline, 1); XCTAssertTrue(r.failures.isEmpty)
        XCTAssertEqual(try String(contentsOf: dest.appendingPathComponent("same.png"), encoding: .utf8), "one")
        XCTAssertEqual(try String(contentsOf: dest.appendingPathComponent("same 2.png"), encoding: .utf8), "two")
        XCTAssertEqual(try String(contentsOf: src1.appendingPathComponent("same.png"), encoding: .utf8), "one", "original untouched")
    }
}
