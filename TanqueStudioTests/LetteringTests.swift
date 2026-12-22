import XCTest
import SwiftData
import PDFKit
@testable import Tanque_Studio

/// Typed lettering: placement, sizing, drawing and export.
@MainActor
final class LetteringTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = try ModelContainer(for: ModelStore.schema, configurations: [
            ModelConfiguration("lettering-tests", schema: ModelStore.schema, isStoredInMemoryOnly: true)])
    }

    override func tearDown() async throws { container = nil }

    private func makePage(_ format: BookFormat? = nil, template: PageTemplate? = nil)
        throws -> (page: StoryPage, project: StoryProject, geometry: PageGeometry) {
        let format = format ?? .preset(.usComic)
        let project = StoryProject(name: "Book", baseConfigJSON: "{}")
        project.bookFormatJSON = format.json
        context.insert(project)
        let chapter = StoryChapter(title: "One")
        context.insert(chapter)
        chapter.project = project
        let template = try template ?? XCTUnwrap(PageTemplateLibrary.template(id: "three-tiers", in: PageTemplateLibrary.bundled()))
        let page = PageLayoutController.addPage(template, to: chapter, after: nil, context: context)
        return (page, project, try XCTUnwrap(PageLayoutController.geometry(for: page, format: format)))
    }

    private func panel(_ index: Int, _ page: StoryPage, _ geo: PageGeometry) throws -> PagePanel {
        try XCTUnwrap(page.panel(forSlot: geo.template.panels[index].id))
    }

    private func compose(_ page: StoryPage, _ geo: PageGeometry) -> [ComposedLettering] {
        LetteringController.compose(page, geometry: geo, style: LetteringStyle())
    }

    private func pixel(_ image: CGImage, _ x: CGFloat, _ y: CGFloat) -> (r: Int, g: Int, b: Int) {
        var buf = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &buf, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: -Int(x), y: -(image.height - 1 - Int(y)), width: image.width, height: image.height))
        return (Int(buf[0]), Int(buf[1]), Int(buf[2]))
    }

    func testDefaultFontsShipWithTheApp() {
        for name in ["ComicNeue-Regular", LetteringStyle().dialogueFont, LetteringStyle().soundEffectFont] {
            let font = CTFontCreateWithName(name as CFString, 12, nil)
            XCTAssertEqual(CTFontCopyPostScriptName(font) as String, name)
            let url = CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL
            XCTAssertEqual(url?.resolvingSymlinksInPath().path.hasPrefix(Bundle.main.bundleURL.resolvingSymlinksInPath().path), true, "\(name) loaded from \(url?.path ?? "nowhere")")
        }
    }

    // MARK: Sizing

    func testNinePointDialogueIs26PixelsOnTheScroll() throws {
        let (page, _, geo) = try makePage(.preset(.verticalScroll), template: .scrollTiers(count: 2))
        LetteringController.add(.speech, to: page, panel: try panel(0, page, geo), geometry: geo, context: context)
        let item = compose(page, geo)[0]
        XCTAssertEqual(item.fontSize * item.unitsPerPoint * geo.screenScale, 26, accuracy: 1e-9)
    }

    func testAPointIsA72ndOfAnInchOnAPage() throws {
        let (page, _, geo) = try makePage()
        LetteringController.add(.caption, to: page, panel: nil, geometry: geo, context: context)
        let item = compose(page, geo)[0]
        XCTAssertEqual(LetteringRenderer.bodyRect(item).width, 140.0 / 72, accuracy: 1e-9)
    }

    // MARK: Anchoring

    func testBalloonKeepsItsSpotInThePanelAcrossAFormatSwitch() throws {
        let (page, project, geo) = try makePage()
        let target = try panel(1, page, geo)
        let item = LetteringController.add(.speech, to: page, panel: target, geometry: geo, context: context)
        let textID = item.textID
        (item.centerX, item.centerY, item.tailX, item.tailY) = (0.25, 0.3, 0.6, 0.8)

        let scroll = BookFormat.preset(.verticalScroll)
        PageLayoutController.applyFormat(scroll, to: project, swaps: [page.id: .scrollTiers(count: 3)], context: context)
        let after = try XCTUnwrap(PageLayoutController.geometry(for: page, format: scroll))
        let rect = try XCTUnwrap(after.panelRects.first { $0.panel.id == target.slotID }).rect
        let drawn = compose(page, after)[0]
        XCTAssertEqual(drawn.center.x, rect.minX + rect.width * 0.25, accuracy: 1e-6)
        XCTAssertEqual(drawn.center.y, rect.minY + rect.height * 0.3, accuracy: 1e-6)
        XCTAssertEqual(drawn.tail.y, rect.minY + rect.height * 0.8, accuracy: 1e-6)
        XCTAssertEqual(item.textID, textID)
    }

    func testLetteringSurvivesWhenItsPanelIsDropped() throws {
        let (page, project, geo) = try makePage()
        let item = LetteringController.add(.speech, to: page, panel: try panel(2, page, geo), geometry: geo, context: context)
        let before = compose(page, geo)[0].center
        let format = BookFormat.preset(.usComic)
        let splash = try XCTUnwrap(PageTemplateLibrary.template(id: "splash", in: PageTemplateLibrary.bundled()))
        PageLayoutController.applyFormat(format, to: project, swaps: [page.id: splash], context: context)
        XCTAssertEqual(page.lettering.map(\.id), [item.id])
        XCTAssertNil(item.anchorPanelID)
        let after = compose(page, try XCTUnwrap(PageLayoutController.geometry(for: page, format: format)))[0].center
        XCTAssertEqual(after.x, before.x, accuracy: 1e-6)
        XCTAssertEqual(after.y, before.y, accuracy: 1e-6)
    }

    func testChangingTheAnchorDoesNotMoveTheBalloon() throws {
        let (page, _, geo) = try makePage()
        let item = LetteringController.add(.thought, to: page, panel: try panel(0, page, geo), geometry: geo, context: context)
        let before = compose(page, geo)[0]
        LetteringController.setAnchor(try panel(2, page, geo), for: item, on: page, geometry: geo)
        let after = compose(page, geo)[0]
        XCTAssertEqual(after.center.y, before.center.y, accuracy: 1e-9)
        XCTAssertEqual(after.tail.y, before.tail.y, accuracy: 1e-9)
        XCTAssertNotEqual(after.panelName, before.panelName)
    }

    // MARK: Order, duplicate, delete

    func testNewLetteringReadsInPanelOrderAndCanBeMoved() throws {
        let (page, _, geo) = try makePage()
        let third = LetteringController.add(.speech, to: page, panel: try panel(2, page, geo), geometry: geo, context: context)
        let first = LetteringController.add(.speech, to: page, panel: try panel(0, page, geo), geometry: geo, context: context)
        let second = LetteringController.add(.speech, to: page, panel: try panel(1, page, geo), geometry: geo, context: context)
        XCTAssertEqual(page.readingLettering.map(\.id), [first.id, second.id, third.id])
        // Drawing order is separate: last added is in front.
        XCTAssertEqual(compose(page, geo).map(\.id), [third.id, first.id, second.id])

        LetteringController.moveReading(third, by: -1, on: page)
        XCTAssertEqual(page.readingLettering.map(\.id), [first.id, third.id, second.id])
        LetteringController.sortReading(page, geometry: geo)
        XCTAssertEqual(page.readingLettering.map(\.id), [first.id, second.id, third.id])
    }

    func testDuplicateGetsItsOwnTextIDAndReadsNext() throws {
        let (page, _, geo) = try makePage()
        let a = LetteringController.add(.speech, to: page, panel: try panel(0, page, geo), geometry: geo, context: context)
        let b = LetteringController.add(.speech, to: page, panel: try panel(1, page, geo), geometry: geo, context: context)
        a.fontSize = 14
        let copy = LetteringController.duplicate(a, on: page, geometry: geo, context: context)
        XCTAssertNotEqual(copy.textID, a.textID)
        XCTAssertEqual(copy.fontSize, 14)
        XCTAssertEqual(page.readingLettering.map(\.id), [a.id, copy.id, b.id])
        XCTAssertGreaterThan(copy.centerX, a.centerX)
    }

    func testDeletingAPageDeletesItsLettering() throws {
        let (page, _, geo) = try makePage()
        LetteringController.add(.speech, to: page, panel: nil, geometry: geo, context: context)
        try context.save()
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<LetteringItem>()), 1)
        PageLayoutController.deletePage(page, context: context)
        try context.save()
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<LetteringItem>()), 0)
    }

    // MARK: Style

    func testBalloonFollowsTheProjectStyleUntilOverridden() throws {
        let (page, _, geo) = try makePage()
        let item = LetteringController.add(.speech, to: page, panel: nil, geometry: geo, context: context)
        item.text = "Quiet"
        var style = LetteringStyle()
        style.fontSize = 12
        style.uppercase = false
        XCTAssertEqual(LetteringController.compose(page, geometry: geo, style: style)[0].fontSize, 12)
        XCTAssertEqual(LetteringController.compose(page, geometry: geo, style: style)[0].text, "Quiet")
        item.fontSize = 7
        item.uppercase = true
        XCTAssertEqual(LetteringController.compose(page, geometry: geo, style: style)[0].fontSize, 7)
        XCTAssertEqual(LetteringController.compose(page, geometry: geo, style: style)[0].text, "QUIET")
        XCTAssertEqual(LetteringStyle.decode(style.json), style)
        XCTAssertEqual(LetteringStyle.decode("{\"fontSize\":11}").fontSize, 11)
        XCTAssertEqual(LetteringStyle.decode("nonsense"), LetteringStyle())
    }

    func testOverflowIsFlaggedOnlyPastThePanelEdge() throws {
        let (page, _, geo) = try makePage()
        let target = try panel(1, page, geo)
        let item = LetteringController.add(.caption, to: page, panel: target, geometry: geo, context: context)
        let rect = LetteringController.anchorRect(item, on: page, geometry: geo)
        item.centerY = 0.5
        XCTAssertFalse(LetteringController.overflows(compose(page, geo)[0], anchor: rect))
        item.centerX = 0.02
        XCTAssertTrue(LetteringController.overflows(compose(page, geo)[0], anchor: rect))
    }

    // MARK: Layout and drawing

    private func sample(_ kind: LetteringKind, text: String = "HELLO THERE", fill: String = "#FF0000",
                        center: CGPoint = CGPoint(x: 100, y: 100), tail: CGPoint = CGPoint(x: 100, y: 190),
                        rotation: CGFloat = 0) -> ComposedLettering {
        ComposedLettering(id: UUID(), kind: kind, text: text, fontName: "Helvetica-Bold", fontSize: 12,
                          alignment: .center, fillHex: fill, strokeHex: "#000000", textHex: "#000000",
                          outlineWidth: 1, width: 120, rotation: rotation, center: center, tail: tail,
                          unitsPerPoint: 1, panelName: nil)
    }

    private func canvas(_ items: [ComposedLettering], size: CGSize = CGSize(width: 200, height: 200)) -> ComposedCanvas {
        ComposedCanvas(name: "t", size: size, scale: 1, pdfPointsPerUnit: 1, borderWidth: 0, panels: [], lettering: items)
    }

    func testHeightFollowsTheTextAndLineBreaksAreKept() {
        let one = LetteringRenderer.layout(sample(.speech, text: "HI"))
        let many = LetteringRenderer.layout(sample(.speech, text: "THIS LINE IS LONG ENOUGH TO WRAP ONTO SEVERAL LINES"))
        XCTAssertEqual(one.lines.count, 1)
        XCTAssertGreaterThan(many.lines.count, 2)
        XCTAssertGreaterThan(many.size.height, one.size.height)
        XCTAssertEqual(LetteringRenderer.layout(sample(.caption, text: "A\nB")).lines.count, 2)
        XCTAssertGreaterThan(LetteringRenderer.layout(sample(.caption, text: "")).size.height, 0)
    }

    func testEveryKindDrawsItsShapeAndTail() async throws {
        func render(_ item: ComposedLettering) async throws -> CGImage {
            let image = await PageCompositor.bitmap(canvas([item]), read: { _ in nil })
            return try XCTUnwrap(image)
        }
        for kind in [LetteringKind.speech, .thought, .caption] {
            let image = try await render(sample(kind, text: ""))
            let middle = pixel(image, 100, 100)
            XCTAssertGreaterThan(middle.r, 240, "\(kind) body"); XCTAssertLessThan(middle.g, 20, "\(kind) body")
            XCTAssertGreaterThan(pixel(image, 5, 5).g, 240, "\(kind) leaves the page alone")
        }
        // Halfway down the tail, clear of the body: red for speech, nothing for a caption.
        let speech = try await render(sample(.speech, text: ""))
        XCTAssertTrue((85...115).contains { pixel(speech, CGFloat($0), 145).g < 60 }, "speech tail")
        let caption = try await render(sample(.caption, text: ""))
        XCTAssertFalse((85...115).contains { pixel(caption, CGFloat($0), 145).g < 60 }, "caption has no tail")
        // The last thought bubble sits on the tip.
        let thought = try await render(sample(.thought, text: ""))
        XCTAssertLessThan(pixel(thought, 100, 190).g, 60)
        // Sound effects have no box, only letters.
        let boom = try await render(sample(.soundEffect, text: "BOOM"))
        XCTAssertGreaterThan(pixel(boom, 45, 100).g, 240)
        XCTAssertTrue((60...140).contains { let p = pixel(boom, CGFloat($0), 100); return p.r > 200 && p.g < 60 }, "letters")
    }

    func testTextIsUprightInBitmaps() async throws {
        // An L has its bar at the bottom: more ink in the lower half.
        var item = sample(.caption, text: "L", fill: "#FFFFFF")
        item.outlineWidth = 0
        item.fontSize = 100
        let output = await PageCompositor.bitmap(canvas([item]), read: { _ in nil })
        let image = try XCTUnwrap(output)
        var rows: [Int: Int] = [:]
        for y in 0..<200 { for x in stride(from: 0, to: 200, by: 2) where pixel(image, CGFloat(x), CGFloat(y)).r < 100 { rows[y, default: 0] += 1 } }
        let ys = rows.keys.sorted()
        let first = try XCTUnwrap(ys.first), last = try XCTUnwrap(ys.last)
        XCTAssertGreaterThan(rows[last - 3] ?? 0, (rows[first + 3] ?? 0) * 2)
    }

    func testPDFTextIsSelectable() async throws {
        let output = await PageCompositor.pdf([canvas([sample(.speech), sample(.soundEffect, text: "KRAK")])], read: { _ in nil })
        let text = try XCTUnwrap(PDFDocument(data: try XCTUnwrap(output))?.string)
        XCTAssertTrue(text.contains("HELLO"), text)
        XCTAssertTrue(text.contains("KRAK"), text)
    }

    // MARK: Export plumbing

    private func plan(_ options: PageExportOptions, _ page: StoryPage, _ project: StoryProject) throws -> [ComposedCanvas] {
        PageExportPlanner.plan(options, project: project, chapter: try XCTUnwrap(page.chapter), page: page, context: context)
    }

    func testExportCarriesLetteringUnlessSwitchedOff() throws {
        let (page, project, geo) = try makePage()
        LetteringController.add(.speech, to: page, panel: try panel(0, page, geo), geometry: geo, context: context)
        var options = PageExportOptions()
        XCTAssertEqual(try plan(options, page, project)[0].lettering.count, 1)
        options.includeLettering = false
        XCTAssertEqual(try plan(options, page, project)[0].lettering.count, 0)
    }

    func testPanelExportCarriesOnlyItsOwnLettering() throws {
        let (page, _, geo) = try makePage()
        LetteringController.add(.speech, to: page, panel: try panel(1, page, geo), geometry: geo, context: context)
        LetteringController.add(.caption, to: page, panel: nil, geometry: geo, context: context)
        let whole = try XCTUnwrap(PageExportPlanner.canvas(for: page, format: .preset(.usComic), chapterNumber: 1,
                                                           numbers: [:], context: context))
        XCTAssertEqual(whole.lettering.count, 2)
        XCTAssertEqual(PageCompositor.panelCanvas(whole.panels[0], from: whole).lettering.count, 0)
        let own = PageCompositor.panelCanvas(whole.panels[1], from: whole)
        XCTAssertEqual(own.lettering.count, 1)
        XCTAssertEqual(own.lettering[0].center.y, own.size.height * 0.2, accuracy: 1e-6)
    }

    func testFacingColumnAndSegmentsMoveLetteringWithItsPage() {
        let a = canvas([sample(.caption)]), b = canvas([sample(.caption)])
        XCTAssertEqual(PageExportPlanner.facing(a, b, name: "f").lettering.map(\.center.x), [100, 300])
        let column = PageExportPlanner.column([a, b], gap: 40, name: "c")!
        XCTAssertEqual(column.lettering.map(\.center.y), [100, 340])
        let lower = PageCompositor.segment(column, 220..<440, name: "s")
        XCTAssertEqual(lower.lettering.map(\.center.y), [120])
    }
}
