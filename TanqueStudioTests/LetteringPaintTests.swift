import XCTest
import SwiftData
@testable import Tanque_Studio

/// Paint with Model: the prompt, the area sent, pasting back, and which take
/// and balloons a page shows afterwards.
@MainActor
final class LetteringPaintTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var folder: URL!
    private let german = LetteringLanguage(code: "de")

    override func setUp() async throws {
        container = try ModelContainer(for: ModelStore.schema, configurations: [
            ModelConfiguration("lettering-paint-tests", schema: ModelStore.schema, isStoredInMemoryOnly: true)])
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("paint-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        container = nil
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Prompt

    private let whole = CGRect(x: 0, y: 0, width: 1000, height: 500)

    private func rows(_ prompt: String) throws -> [[String: Any]] {
        let start = try XCTUnwrap(prompt.range(of: " [{"))
        let json = String(prompt[prompt.index(after: start.lowerBound)...])
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]])
    }

    func testBoxPromptCarriesWordsPlaceAndTail() throws {
        let balloon = LetteringPaint.Element(kind: .speech, text: "HE SAID \"NO\"\nTWICE!",
                                             body: CGRect(x: 100, y: 50, width: 200, height: 100), tail: CGPoint(x: 400, y: 400))
        let boom = LetteringPaint.Element(kind: .soundEffect, text: "Bang", body: CGRect(x: 700, y: 300, width: 200, height: 100),
                                          rotation: -12, fillHex: "#FFD400")
        let prompt = LetteringPaint.prompt([balloon, boom], region: whole, boxes: true)
        let rows = try rows(prompt)
        XCTAssertEqual(rows.compactMap { $0["id"] as? String }, ["balloon_1", "tail_balloon_1", "sfx_1"])
        XCTAssertEqual(rows[0]["tgt_bbox"] as? [Int], [100, 100, 300, 300])   // top, left, bottom, right
        XCTAssertTrue(rows[0]["from"] is NSNull)
        XCTAssertTrue(rows[0]["src_bbox"] is NSNull)
        // Quotes inside the words can't end them early, and the line break is gone.
        XCTAssertTrue(prompt.contains("reading \"HE SAID ”NO” TWICE!\""))
        XCTAssertTrue((rows[0]["desc"] as? String)?.contains("capitals") == true)
        let tail = try XCTUnwrap(rows[1]["tgt_bbox"] as? [Int])
        XCTAssertGreaterThanOrEqual(tail[2], 800)
        XCTAssertGreaterThanOrEqual(tail[3], 400)
        XCTAssertTrue((rows[1]["desc"] as? String)?.contains("bottom right") == true)
        XCTAssertTrue((rows[2]["desc"] as? String)?.contains("yellow letters") == true)
        XCTAssertTrue((rows[2]["desc"] as? String)?.contains("tilted upward") == true)
    }

    func testOtherModelsGetPlainWords() {
        let caption = LetteringPaint.Element(kind: .caption, text: "Später", body: CGRect(x: 0, y: 0, width: 200, height: 60))
        let prompt = LetteringPaint.prompt([caption], region: whole, boxes: false)
        XCTAssertFalse(prompt.contains("ref_image") || prompt.contains("bbox") || prompt.contains("<"))
        XCTAssertTrue(prompt.hasPrefix("Add a white rectangular comic caption box"))
        XCTAssertTrue(prompt.contains("at the upper left reading \"Später\""))
        XCTAssertTrue(prompt.hasSuffix(LetteringPaint.keepRest))
        XCTAssertTrue(LetteringPaint.followsBoxes("flux_3_klein_i8x.ckpt"))
        XCTAssertFalse(LetteringPaint.followsBoxes("flux_2_klein_9b_q6p.ckpt"))
        XCTAssertFalse(LetteringPaint.followsBoxes("qwen_image_2.1_turbo_i8x.ckpt"))
    }

    func testInstructionPrompts() throws {
        let box = CGRect(x: 500, y: 250, width: 100, height: 50)
        let text = "Fix the sign. " + LetteringPaint.keepRest
        XCTAssertEqual(LetteringPaint.prompt(text, edit: .add, box: nil, region: whole, boxes: true), text)
        let change = try rows(LetteringPaint.prompt(text, edit: .change, box: box, region: whole, boxes: true))[0]
        XCTAssertEqual(change["from"] as? String, "ref_image_0")
        XCTAssertEqual(change["src_bbox"] as? [Int], [500, 500, 600, 600])
        XCTAssertEqual(change["desc"] as? String, "Fix the sign.")
        XCTAssertTrue(try rows(LetteringPaint.prompt(text, edit: .add, box: box, region: whole, boxes: true))[0]["from"] is NSNull)
    }

    func testTailInsideItsBalloonIsLeftOut() {
        let e = LetteringPaint.Element(kind: .speech, text: "A", body: CGRect(x: 0, y: 0, width: 100, height: 60), tail: CGPoint(x: 55, y: 35))
        XCTAssertNil(e.tailRect)
        XCTAssertFalse(LetteringPaint.prompt([e], region: whole, boxes: true).contains("tail"))
    }

    // MARK: Area

    func testRegionHoldsTheBoxAndStaysInTheTake() {
        let take = CGSize(width: 2048, height: 2048)
        for box in [CGRect(x: 0, y: 0, width: 200, height: 90), CGRect(x: 1900, y: 1960, width: 148, height: 88),
                    CGRect(x: 300, y: 900, width: 900, height: 40)] {
            let r = LetteringPaint.region(for: [box], in: take)
            XCTAssertTrue(r.contains(box))
            XCTAssertTrue(CGRect(origin: .zero, size: take).contains(r))
            XCTAssertLessThan(r.width * r.height, take.width * take.height * 0.6)
            XCTAssertLessThanOrEqual(max(r.width / r.height, r.height / r.width), 2.05)
        }
        XCTAssertEqual(LetteringPaint.region(for: [], in: take), CGRect(origin: .zero, size: take))
        XCTAssertEqual(LetteringPaint.region(for: [CGRect(x: 100, y: 100, width: 1700, height: 1500)], in: take),
                       CGRect(origin: .zero, size: take))
        // Smaller than the least area sent.
        XCTAssertEqual(LetteringPaint.region(for: [CGRect(x: 10, y: 10, width: 50, height: 50)], in: CGSize(width: 400, height: 300)),
                       CGRect(x: 0, y: 0, width: 400, height: 300))
    }

    // MARK: Pasting

    private func image(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void = { _ in }) -> CGImage {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        // A gradient, so a shifted or flipped paste shows.
        for x in stride(from: 0, to: w, by: 4) {
            for y in stride(from: 0, to: h, by: 4) {
                ctx.setFillColor(CGColor(srgbRed: CGFloat(x) / CGFloat(w), green: CGFloat(y) / CGFloat(h), blue: 0.3, alpha: 1))
                ctx.fill(CGRect(x: x, y: y, width: 4, height: 4))
            }
        }
        draw(ctx)
        return ctx.makeImage()!
    }

    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> [Int] {
        let data = image.dataProvider!.data! as Data
        let i = y * image.bytesPerRow + x * 4
        return (0..<3).map { Int(data[i + $0]) }
    }

    private func fill(_ rect: CGRect, _ grey: CGFloat) -> (CGContext) -> Void {
        { $0.setFillColor(CGColor(srgbRed: grey, green: grey, blue: grey, alpha: 1)); $0.fill(rect) }
    }

    func testPasteKeepsTheRestAndFollowsAPaintingPastItsBox() throws {
        let take = image(1024, 1024)
        // The model painted wider than its box (to x 640), and put a stray patch elsewhere.
        let painted = image(1024, 1024) { ctx in
            self.fill(CGRect(x: 200, y: 100, width: 440, height: 200), 1)(ctx)
            self.fill(CGRect(x: 800, y: 800, width: 100, height: 100), 0)(ctx)
        }
        let out = try XCTUnwrap(LetteringPaint.pasted(painted, into: take, region: CGRect(x: 0, y: 0, width: 1024, height: 1024),
                                                      boxes: [CGRect(x: 200, y: 100, width: 300, height: 200)]))
        XCTAssertEqual(pixel(out, 300, 200), [255, 255, 255])
        XCTAssertEqual(pixel(out, 625, 200), [255, 255, 255])       // past the box
        for (x, y) in [(850, 850), (20, 20), (300, 600), (900, 200)] {
            XCTAssertEqual(pixel(out, x, y), pixel(take, x, y), "\(x), \(y)")
        }
    }

    func testPasteOfARegionLandsWhereItCameFrom() throws {
        let take = image(1600, 1200)
        let region = CGRect(x: 800, y: 100, width: 600, height: 500)
        let sent = try XCTUnwrap(LetteringPaint.sent(take, region: region, width: 1088, height: 896))
        XCTAssertEqual(sent.width, 1088)
        let same = try XCTUnwrap(LetteringPaint.pasted(sent, into: take, region: region, boxes: [CGRect(x: 1000, y: 200, width: 200, height: 150)]))
        for (x, y) in [(1100, 275), (1010, 210), (1190, 340)] {
            for (a, b) in zip(pixel(same, x, y), pixel(take, x, y)) { XCTAssertEqual(a, b, accuracy: 4) }
        }
        XCTAssertEqual(pixel(same, 810, 110), pixel(take, 810, 110))
        XCTAssertEqual(pixel(same, 100, 1100), pixel(take, 100, 1100))
    }

    // MARK: Pages

    private struct Fixture {
        let project: StoryProject, chapter: StoryChapter, page: StoryPage, panel: PagePanel, scene: StoryScene
        let geometry: PageGeometry, base: UUID, item: LetteringItem
    }

    private func addTake(to scene: StoryScene) throws -> UUID {
        let id = UUID(), url = folder.appendingPathComponent("\(id).png")
        let rep = NSBitmapImageRep(cgImage: image(1024, 1024))
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
        context.insert(TSImage(id: id, filePath: url.path, source: .generated))
        scene.variantImageIDs.append(id)
        return id
    }

    private func makePage() throws -> Fixture {
        let project = StoryProject(name: "Book", baseConfigJSON: "{}")
        context.insert(project)
        let chapter = StoryChapter(title: "One")
        context.insert(chapter)
        chapter.project = project
        let template = try XCTUnwrap(PageTemplateLibrary.template(id: "three-tiers", in: PageTemplateLibrary.bundled()))
        let page = PageLayoutController.addPage(template, to: chapter, after: nil, context: context)
        LetteringTranslations.add(german, to: project)
        let scene = PageImageImporter.newScene(titled: "S", in: chapter, context: context)
        let base = try addTake(to: scene)
        let panel = try XCTUnwrap(page.panel(forSlot: template.panels[0].id))
        PageLayoutController.place(scene, in: panel, context: context)
        let geometry = try XCTUnwrap(PageLayoutController.geometry(for: page, format: PageLayoutController.format(for: chapter)))
        let item = LetteringController.add(.speech, to: page, panel: panel, geometry: geometry, context: context)
        item.text = "Hello"
        LetteringTranslations.set("Hallo", language: "de", origin: .written, reviewed: true, for: item, context: context)
        return Fixture(project: project, chapter: chapter, page: page, panel: panel, scene: scene, geometry: geometry, base: base, item: item)
    }

    private func painted(_ f: Fixture, _ language: String, base: UUID? = nil) throws -> UUID {
        let id = try addTake(to: f.scene)
        f.scene.paintedLettering.append(.init(takeID: id, baseID: base ?? f.base, language: language, texts: [f.item.id: "HELLO"]))
        return id
    }

    private func shows(_ f: Fixture, _ language: LetteringLanguage?) -> (take: UUID?, balloons: Int) {
        (PageLayoutController.take(for: f.panel, project: f.project, language: language, context: context)?.id,
         LetteringController.compose(f.page, geometry: f.geometry, style: LetteringStyle(), language: language).count)
    }

    func testEachLanguageShowsItsOwnPaintingOrTypedBalloonsOnCleanArt() throws {
        let f = try makePage()
        f.scene.approvedImageID = f.base
        let en = try painted(f, "en"), de = try painted(f, "de")
        XCTAssertEqual(shows(f, nil).take, f.base)
        XCTAssertEqual(shows(f, nil).balloons, 1)

        PageLayoutController.setTake(en, for: f.scene, panel: f.panel, keepingCrop: true, context: context)
        XCTAssertEqual(shows(f, nil).take, en)
        XCTAssertEqual(shows(f, nil).balloons, 0)
        // Painted but not chosen yet.
        XCTAssertEqual(shows(f, german).take, f.base)
        XCTAssertEqual(shows(f, german).balloons, 1)

        PageLayoutController.setTake(de, for: f.scene, panel: f.panel, keepingCrop: true, context: context)
        XCTAssertEqual(shows(f, german).take, de)
        XCTAssertEqual(shows(f, nil).take, en)
        XCTAssertEqual(shows(f, german).balloons + shows(f, nil).balloons, 0)
        XCTAssertEqual(LetteringController.compose(f.page, geometry: f.geometry, style: LetteringStyle(), includePainted: true).count, 1)

        PageLayoutController.setTake(f.base, for: f.scene, panel: f.panel, context: context)
        XCTAssertEqual(shows(f, nil).take, f.base)
        XCTAssertEqual(shows(f, german).balloons, 1)
    }

    func testABalloonAddedLaterIsStillDrawn() throws {
        let f = try makePage()
        PageLayoutController.setTake(try painted(f, "en"), for: f.scene, panel: f.panel, keepingCrop: true, context: context)
        LetteringController.add(.caption, to: f.page, panel: f.panel, geometry: f.geometry, context: context)
        XCTAssertEqual(shows(f, nil).balloons, 1)
        // Moved to a panel without the painting, the painted one is drawn again.
        LetteringController.setAnchor(f.page.panels.first { $0.id != f.panel.id }, for: f.item, on: f.page, geometry: f.geometry)
        XCTAssertEqual(shows(f, nil).balloons, 2)
    }

    func testCropSurvivesChoosingAPainting() throws {
        let f = try makePage()
        f.scene.approvedImageID = f.base
        let take = try XCTUnwrap(PageLayoutController.take(id: f.base, context: context))
        let ratio = try XCTUnwrap(f.geometry.panelRects.first { $0.panel.id == f.panel.slotID }).ratio
        let crop = PageCrop.crop(centreX: 0.3, centreY: 0.7, zoom: 2, panelRatio: ratio, takeSize: take.pixelSize)
        PageLayoutController.setCrop(crop, take: take, panel: f.panel)

        let en = try painted(f, "en")
        PageLayoutController.setTake(en, for: f.scene, panel: f.panel, keepingCrop: true, context: context)
        PageLayoutController.refreshAll(f.chapter, context: context)
        XCTAssertEqual(f.panel.crop, crop)
        // German falls back to the clean take, framed the same.
        let shown = try XCTUnwrap(PageLayoutController.take(for: f.panel, project: f.project, language: german, context: context))
        XCTAssertEqual(PageLayoutController.effectiveCrop(f.panel, take: shown, panelRatio: ratio), crop)

        // A sign painted from an instruction has no record, and keeps the crop too.
        let sign = try addTake(to: f.scene)
        PageLayoutController.setTake(sign, for: f.scene, panel: f.panel, keepingCrop: true, context: context)
        XCTAssertEqual(f.panel.crop, crop)
        // Any other take is fitted afresh.
        PageLayoutController.setTake(try addTake(to: f.scene), for: f.scene, panel: f.panel, context: context)
        XCTAssertNotEqual(f.panel.crop, crop)
    }

    // MARK: Removing takes

    func testRemovingAPaintingLeavesTheOtherLanguageAndTheFraming() throws {
        let f = try makePage()
        f.scene.approvedImageID = f.base
        let take = try XCTUnwrap(PageLayoutController.take(id: f.base, context: context))
        let ratio = try XCTUnwrap(f.geometry.panelRects.first { $0.panel.id == f.panel.slotID }).ratio
        let crop = PageCrop.crop(centreX: 0.3, centreY: 0.7, zoom: 2, panelRatio: ratio, takeSize: take.pixelSize)
        PageLayoutController.setCrop(crop, take: take, panel: f.panel)
        let de = try painted(f, "de"), en = try painted(f, "en")
        for id in [de, en] { PageLayoutController.setTake(id, for: f.scene, panel: f.panel, keepingCrop: true, context: context) }

        PageLayoutController.removeTake(en, from: f.scene, context: context)
        XCTAssertEqual(f.scene.variantImageIDs, [f.base, de])
        XCTAssertEqual(shows(f, nil).take, f.base)
        XCTAssertEqual(shows(f, nil).balloons, 1)       // typed again
        XCTAssertEqual(shows(f, german).take, de)
        XCTAssertEqual(f.panel.crop, crop)

        PageLayoutController.removeTake(de, from: f.scene, context: context)
        XCTAssertEqual(f.scene.approvedImageID, f.base)
        XCTAssertEqual(f.panel.crop, crop)
        XCTAssertTrue(f.scene.paintedLettering.isEmpty)
    }

    func testRemovingATakeRemovesItsPaintingsAndFallsBackToTheNewestCleanTake() throws {
        let f = try makePage()
        let en = try painted(f, "en")
        let other = try addTake(to: f.scene)
        let otherDE = try painted(f, "de", base: other)
        PageLayoutController.setTake(en, for: f.scene, panel: f.panel, keepingCrop: true, context: context)
        XCTAssertEqual(PageLayoutController.takesRemoved(with: f.base, from: f.scene), [f.base, en])

        PageLayoutController.removeTake(f.base, from: f.scene, context: context)
        XCTAssertEqual(f.scene.variantImageIDs, [other, otherDE])
        XCTAssertEqual(shows(f, nil).take, other)
        XCTAssertEqual(f.panel.cropImageID, other)
        // The images are still in the gallery.
        XCTAssertNotNil(PageLayoutController.take(id: f.base, context: context))
        XCTAssertNotNil(PageLayoutController.take(id: en, context: context))
    }

    func testRemovingAnUnplacedTakeChangesNothingAndTheLastLeavesNone() throws {
        let f = try makePage()
        let second = try addTake(to: f.scene)
        PageLayoutController.setTake(f.base, for: f.scene, panel: f.panel, context: context)
        PageLayoutController.removeTake(second, from: f.scene, context: context)
        XCTAssertEqual(shows(f, nil).take, f.base)

        PageLayoutController.removeTake(f.base, from: f.scene, context: context)
        XCTAssertNil(f.scene.approvedImageID)
        XCTAssertNil(shows(f, nil).take)
        XCTAssertEqual(f.panel.sceneID, f.scene.id)     // the panel keeps its scene
        XCTAssertFalse(f.panel.needsRerender)
    }

    func testExportsUseTheRightTake() throws {
        let f = try makePage()
        f.scene.approvedImageID = f.base
        let en = try painted(f, "en"), de = try painted(f, "de")
        for id in [en, de] { PageLayoutController.setTake(id, for: f.scene, panel: f.panel, keepingCrop: true, context: context) }
        func plan(_ options: PageExportOptions) -> [(String?, Int)] {
            PageExportPlanner.plan(options, project: f.project, chapter: f.chapter, page: f.page, context: context).map {
                ($0.panels.compactMap(\.imagePath).first.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }, $0.lettering.count)
            }
        }
        var options = PageExportOptions()
        options.languages = ["en", "de"]
        let both = plan(options)
        XCTAssertEqual(both.map(\.0), [en.uuidString, de.uuidString])
        XCTAssertEqual(both.map(\.1), [0, 0])
        options.includeLettering = false
        XCTAssertEqual(plan(options).map(\.0), [f.base.uuidString])
        let package = LetteringPackage.build(options, project: f.project, chapter: f.chapter, page: f.page, root: "r", context: context)
        XCTAssertTrue(package.canvases[0].panels.compactMap(\.imagePath).first?.contains(f.base.uuidString) == true)
    }

    // MARK: Painting

    private final class FakeServer: DrawThingsProvider {
        let transport: DrawThingsTransport = .grpc
        var asked: [(prompt: String, image: NSImage?, config: DrawThingsGenerationConfig, ticket: RenderTicket?)] = []
        var fails = false
        func checkConnection() async -> Bool { true }
        func fetchModels() async throws -> [DrawThingsModel] { [] }
        func fetchLoRAs() async throws -> [DrawThingsLoRA] { [] }
        func generateImage(prompt: String, sourceImage: NSImage?, mask: NSImage?, config: DrawThingsGenerationConfig,
                           onProgress: ((GenerationProgress) -> Void)?) async throws -> [NSImage] {
            asked.append((prompt, sourceImage, config, RenderTicketScope.current))
            if fails { throw DrawThingsError.connectionFailed("no server") }
            return [sourceImage!]
        }
    }

    private func request(_ f: Fixture, variants: Int) throws -> LetteringPainter.Request {
        let box = CGRect(x: 100, y: 100, width: 200, height: 100)
        let region = LetteringPaint.region(for: [box], in: CGSize(width: 1024, height: 1024))
        return .init(scene: f.scene, source: try XCTUnwrap(PageLayoutController.take(id: f.base, context: context)), baseID: f.base,
                     jobs: ["en", "de"].map { .init(language: $0, prompt: "p-\($0)", region: region, boxes: [box], texts: [f.item.id: $0]) },
                     variants: variants, config: LetteringPaintSettings.recommended(for: LetteringPaintSettings.defaultModel))
    }

    func testPaintingSavesEveryResultAsATakeAndLeavesTheOriginalPlaced() async throws {
        let f = try makePage()
        XCTAssertNil(f.scene.approvedImageID)
        let server = FakeServer(), painter = LetteringPainter { server }
        painter.start(try request(f, variants: 2), context: context)
        await painter.finished()

        XCTAssertEqual(server.asked.map(\.prompt), ["p-en", "p-de", "p-en", "p-de"])
        let config = server.asked[0].config
        XCTAssertEqual([config.steps, config.width % 64, config.height % 64, config.batchCount], [16, 0, 0, 1])
        XCTAssertGreaterThanOrEqual(config.seed, 0)
        XCTAssertEqual(server.asked[0].image?.size, NSSize(width: config.width, height: config.height))
        XCTAssertEqual(server.asked[0].ticket?.surface, .storyStudio)
        XCTAssertEqual(server.asked[0].ticket?.label, "Pages lettering")

        XCTAssertEqual(painter.results.compactMap(\.takeID).count, 4)
        XCTAssertEqual(f.scene.variantImageIDs, [f.base] + painter.results.compactMap(\.takeID))
        XCTAssertEqual(PageLayoutController.takeID(for: f.scene), f.base)
        XCTAssertEqual(f.scene.paintedLettering.map(\.language), ["en", "de", "en", "de"])
        XCTAssertEqual(shows(f, nil).balloons, 1)
        for id in painter.results.compactMap(\.takeID) {
            let take = try XCTUnwrap(PageLayoutController.take(id: id, context: context))
            XCTAssertEqual(take.pixelSize, CGSize(width: 1024, height: 1024))
            try? FileManager.default.removeItem(atPath: take.filePath)
        }
    }

    func testStopsAfterTheFirstFailure() async throws {
        let f = try makePage()
        let server = FakeServer(), painter = LetteringPainter { server }
        server.fails = true
        painter.start(try request(f, variants: 4), context: context)
        await painter.finished()
        XCTAssertEqual(server.asked.count, 1)
        XCTAssertNotNil(painter.results.first?.error)
        XCTAssertEqual(f.scene.variantImageIDs, [f.base])
        XCTAssertFalse(painter.isRunning)
    }
}
