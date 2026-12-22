import XCTest
import SwiftData
@testable import Tanque_Studio

/// Lettering in other languages: storage, strings files, fitting, scripts, the
/// model round trip and export by language.
@MainActor
final class LetteringTranslationTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private let german = LetteringLanguage(code: "de")

    override func setUp() async throws {
        container = try ModelContainer(for: ModelStore.schema, configurations: [
            ModelConfiguration("lettering-translation-tests", schema: ModelStore.schema, isStoredInMemoryOnly: true)])
    }

    override func tearDown() async throws { container = nil }

    private struct Fixture {
        let project: StoryProject, chapter: StoryChapter, page: StoryPage, geometry: PageGeometry
    }

    private func makePage() throws -> Fixture {
        let format = BookFormat.preset(.usComic)
        let project = StoryProject(name: "Book", baseConfigJSON: "{}")
        project.bookFormatJSON = format.json
        context.insert(project)
        let chapter = StoryChapter(title: "One")
        context.insert(chapter)
        chapter.project = project
        let template = try XCTUnwrap(PageTemplateLibrary.template(id: "three-tiers", in: PageTemplateLibrary.bundled()))
        let page = PageLayoutController.addPage(template, to: chapter, after: nil, context: context)
        LetteringTranslations.add(german, to: project)
        return Fixture(project: project, chapter: chapter, page: page,
                       geometry: try XCTUnwrap(PageLayoutController.geometry(for: page, format: format)))
    }

    @discardableResult
    private func add(_ text: String, _ f: Fixture, kind: LetteringKind = .speech, panel: Int = 0) throws -> LetteringItem {
        let slot = f.geometry.template.panels[panel].id
        let item = LetteringController.add(kind, to: f.page, panel: try XCTUnwrap(f.page.panel(forSlot: slot)),
                                           geometry: f.geometry, context: context)
        item.text = text
        return item
    }

    private func translate(_ item: LetteringItem, _ text: String, _ code: String = "de",
                           origin: LetteringTranslation.Origin = .machine, reviewed: Bool = false) {
        LetteringTranslations.set(text, language: code, origin: origin, reviewed: reviewed, for: item, context: context)
    }

    private func compose(_ item: LetteringItem, _ f: Fixture, _ language: LetteringLanguage?) -> ComposedLettering {
        LetteringController.compose(item, on: f.page, geometry: f.geometry, style: LetteringStyle(), language: language)
    }

    // MARK: Looking text up

    func testShowsTheTranslationOrTheSourceWithAMarker() throws {
        let f = try makePage()
        let item = try add("Watch me.", f)
        XCTAssertEqual(compose(item, f, german).text, "WATCH ME.")
        XCTAssertEqual(compose(item, f, german).status, .untranslated)
        translate(item, "Pass auf.")
        XCTAssertEqual(compose(item, f, german).text, "PASS AUF.")
        XCTAssertEqual(compose(item, f, german).status, [])
        XCTAssertEqual(compose(item, f, nil).text, "WATCH ME.")
    }

    func testEditingTheSourceMarksItsTranslationOutOfDate() throws {
        let f = try makePage()
        let item = try add("Watch me.", f)
        translate(item, "Pass auf.")
        item.text = "Watch me now."
        XCTAssertEqual(compose(item, f, german).status, .outOfDate)
        XCTAssertEqual(compose(item, f, german).text, "PASS AUF.")
    }

    func testCapitalsFollowTheLanguage() throws {
        let f = try makePage()
        let item = try add("x", f)
        translate(item, "iyi", "tr")
        translate(item, "Straße")
        XCTAssertEqual(compose(item, f, LetteringLanguage(code: "tr")).text, "İYİ")
        XCTAssertEqual(compose(item, f, german).text, "STRASSE")
    }

    func testDuplicateCarriesTranslationsAndDeleteRemovesThem() throws {
        let f = try makePage()
        let item = try add("Watch me.", f)
        translate(item, "Pass auf.", reviewed: true)
        let copy = LetteringController.duplicate(item, on: f.page, geometry: f.geometry, context: context)
        XCTAssertEqual(copy.translation("de")?.text, "Pass auf.")
        XCTAssertEqual(copy.translation("de")?.reviewed, true)
        try context.save()
        LetteringController.delete(item, from: f.page, context: context)
        try context.save()
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<LetteringTranslation>()), 1)
        LetteringTranslations.remove("de", from: f.project, context: context)
        try context.save()
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<LetteringTranslation>()), 0)
        XCTAssertEqual(f.project.letteringLanguages, [])
        XCTAssertEqual(copy.text, "Watch me.")
    }

    // MARK: Fitting

    func testShortTranslationKeepsTheBalloon() throws {
        let f = try makePage()
        let item = try add("Nobody gets out tonight.", f)
        translate(item, "Niemand raus.")
        let fitted = compose(item, f, german)
        XCTAssertEqual(fitted.width, 120)
        XCTAssertEqual(fitted.fontSize, 9)
    }

    func testLongerTranslationWidensBeforeItShrinks() throws {
        let f = try makePage()
        let item = try add("Nobody gets out of here tonight, not even you!", f)
        item.centerX = 0.5
        translate(item, "Heute Nacht kommt hier niemand mehr raus, nicht einmal du!")
        let source = compose(item, f, nil), fitted = compose(item, f, german)
        XCTAssertGreaterThan(fitted.width, 120)
        XCTAssertLessThanOrEqual(fitted.width, 168)
        XCTAssertEqual(fitted.fontSize, 9)
        XCTAssertEqual(fitted.status, [])
        XCTAssertLessThanOrEqual(LetteringRenderer.layout(fitted).lines.count, LetteringRenderer.layout(source).lines.count)
    }

    func testStopsAtTheLimitsAndSaysSo() throws {
        let f = try makePage()
        let item = try add("No.", f)
        translate(item, String(repeating: "viel zu lang ", count: 12))
        let fitted = compose(item, f, german)
        XCTAssertEqual(fitted.width, 168, accuracy: 1e-6)
        XCTAssertEqual(fitted.fontSize, 9 * 0.85, accuracy: 1e-6)
        XCTAssertEqual(fitted.status, .doesNotFit)
    }

    func testWideningStopsAtThePanelEdge() throws {
        let f = try makePage()
        let item = try add("No.", f)
        // The balloon already touches the panel's left edge.
        let panel = LetteringController.anchorRect(item, on: f.page, geometry: f.geometry)
        item.centerX = Double((60.0 / 72) / panel.width) + 1e-6
        translate(item, "Auf gar keinen Fall, mein Freund.")
        XCTAssertEqual(compose(item, f, german).width, 120)
        XCTAssertLessThan(compose(item, f, german).fontSize, 9)
    }

    func testNeverShrinksBelowAReadableSize() throws {
        let f = try makePage()
        let item = try add("No.", f)
        item.fontSize = 6.5
        translate(item, String(repeating: "viel zu lang ", count: 20))
        XCTAssertGreaterThanOrEqual(compose(item, f, german).fontSize, LetteringRenderer.readableSize)
    }

    func testAWordCutInTwoDoesNotFit() throws {
        let f = try makePage()
        let item = try add("One two three four five six", f)
        item.width = 40
        translate(item, "Donaudampfschifffahrtsgesellschaft")
        XCTAssertTrue(compose(item, f, german).status.contains(.doesNotFit))
        translate(item, "東京の夜はとても長くて静かだ", "ja")
        XCTAssertFalse(LetteringRenderer.layout(compose(item, f, LetteringLanguage(code: "ja"))).breaksWord)
    }

    func testAHandSetSizeBelongsToOneLanguage() throws {
        let f = try makePage()
        let item = try add("No.", f)
        translate(item, "Auf gar keinen Fall, mein lieber Freund, niemals.")
        item.translation("de")?.width = 200
        XCTAssertEqual(compose(item, f, german).width, 200)
        XCTAssertEqual(compose(item, f, german).status, [])
        XCTAssertEqual(compose(item, f, nil).width, 120)
    }

    // MARK: Scripts

    /// PostScript names of the fonts that really drew the text.
    private func fonts(_ item: ComposedLettering) -> Set<String> {
        Set(LetteringRenderer.layout(item).lines.flatMap { line in
            (CTLineGetGlyphRuns(line.line) as! [CTRun]).map { run in
                let attributes = CTRunGetAttributes(run) as NSDictionary
                return CTFontCopyPostScriptName(attributes[kCTFontAttributeName as String] as! CTFont) as String
            }
        })
    }

    func testScriptsTheComicFontLacksUseTheirFallback() throws {
        let f = try makePage()
        let item = try add("Hello", f)
        for (code, text, font) in [("ja", "こんにちは", "HiraginoSans-W6"), ("zh-Hans", "你好", "PingFangSC-Semibold"),
                                   ("ko", "안녕", "AppleSDGothicNeo-Bold"), ("ar", "مرحبا", "GeezaPro-Bold"),
                                   ("he", "שלום", "ArialHebrew-Bold"), ("ru", "Привет", "ChalkboardSE-Bold")] {
            translate(item, text, code)
            XCTAssertEqual(fonts(compose(item, f, LetteringLanguage(code: code))), [font], code)
        }
        translate(item, "Müde Füße")
        XCTAssertEqual(fonts(compose(item, f, german)), ["ComicNeue-Bold"])
        XCTAssertEqual(fonts(compose(item, f, LetteringLanguage(code: "de", font: "Helvetica-Bold"))), ["Helvetica-Bold"])
    }

    func testRightToLeftTextRunsFromTheRight() throws {
        let f = try makePage()
        let item = try add("Hello there, my old friend", f, kind: .caption)
        translate(item, "שלום לך, ידידי הוותיק והטוב מאוד!", "he")
        let hebrew = compose(item, f, LetteringLanguage(code: "he"))
        XCTAssertTrue(hebrew.rightToLeft)
        let layout = LetteringRenderer.layout(hebrew)
        // A two-line source, so the Arabic wraps instead of growing to one line.
        let long = try add("The harbour, midnight. Nobody was awake.", f, kind: .caption)
        translate(long, "الميناء، منتصف الليل. لم يكن أحد مستيقظًا.", "ar")
        let arabic = compose(long, f, LetteringLanguage(code: "ar"))
        let wrapped = LetteringRenderer.layout(arabic)
        XCTAssertEqual(wrapped.lines.count, 2)
        for (lines, width) in [(layout.lines, hebrew.width), (wrapped.lines, arabic.width)] {
            for line in lines {
                let ink = CTLineGetBoundsWithOptions(line.line, .useGlyphPathBounds)
                XCTAssertEqual(line.origin.x + ink.maxX, width / 2 - 5, accuracy: 1.2)
            }
        }
        let edge = hebrew.width / 2 - 5
        for line in layout.lines {
            // The first character sits at the right edge, the last at the left.
            let range = CTLineGetStringRange(line.line)
            let start = line.origin.x + CTLineGetOffsetForStringIndex(line.line, range.location, nil)
            XCTAssertEqual(start, edge, accuracy: 0.6)
        }
        let last = try XCTUnwrap(layout.lines.last)
        let runs = CTLineGetGlyphRuns(last.line) as! [CTRun]
        // The closing "!" is the leftmost thing on the last line.
        let first = try XCTUnwrap(runs.first)
        XCTAssertEqual(CTRunGetStringRange(first).location + CTRunGetStringRange(first).length,
                       (hebrew.text as NSString).length)
    }

    // MARK: Strings files

    func testStringsFileRoundTrip() throws {
        let f = try makePage()
        let hob = try add("Nobody gets out tonight.", f, panel: 1)
        hob.speaker = "Hob"
        try add("The harbour.", f, kind: .caption, panel: 0)
        translate(hob, "Niemand kommt raus.")
        let file = LetteringStrings.file(german, project: f.project, lines: LetteringStrings.lines(f.project))
        XCTAssertEqual(file.strings.map(\.source), ["The harbour.", "Nobody gets out tonight."])
        XCTAssertEqual(file.strings.map(\.text), ["", "Niemand kommt raus."])
        XCTAssertEqual(file.strings[1].note, "Speech, Hob. Chapter 1, page 1, panel b")

        var edited = try LetteringStringsFile.decode(XCTUnwrap(file.data))
        XCTAssertEqual(edited, file)
        edited.strings[0].text = "Der Hafen."
        edited.strings.append(.init(id: UUID().uuidString, text: "?"))
        // The way a chat model hands a file back.
        let reply = Data(("Here you go:\n```json\n" + String(decoding: try XCTUnwrap(edited.data), as: UTF8.self) + "\n```").utf8)
        let plan = try LetteringStrings.plan(reply, project: f.project)
        XCTAssertEqual([plan.changes.count, plan.conflicts.count, plan.unchanged, plan.empty, plan.unknown], [1, 0, 1, 0, 1])
        XCTAssertEqual(LetteringStrings.apply(plan, replacingConflicts: false, to: f.project, context: context), 1)
        let caption = try XCTUnwrap(f.page.lettering.first { $0.kind == .caption }?.translation("de"))
        XCTAssertEqual(caption.text, "Der Hafen.")
        XCTAssertEqual(caption.origin, .imported)
    }

    func testImportKeepsYourLinesUnlessTold() throws {
        let f = try makePage()
        let item = try add("Watch me.", f)
        var file = LetteringStrings.file(german, project: f.project, lines: LetteringStrings.lines(f.project))
        file.strings[0].text = "Schau zu."
        translate(item, "Pass auf.", reviewed: true)
        let plan = try LetteringStrings.plan(XCTUnwrap(file.data), project: f.project)
        XCTAssertEqual(plan.conflicts.count, 1)
        LetteringStrings.apply(plan, replacingConflicts: false, to: f.project, context: context)
        XCTAssertEqual(item.translation("de")?.text, "Pass auf.")
        LetteringStrings.apply(plan, replacingConflicts: true, to: f.project, context: context)
        XCTAssertEqual(item.translation("de")?.text, "Schau zu.")
    }

    func testImportOfAnOldLineArrivesOutOfDate() throws {
        let f = try makePage()
        let item = try add("Watch me.", f)
        var file = LetteringStrings.file(german, project: f.project, lines: LetteringStrings.lines(f.project))
        file.strings[0].text = "Pass auf."
        item.text = "Look at me."
        LetteringStrings.apply(try LetteringStrings.plan(XCTUnwrap(file.data), project: f.project),
                               replacingConflicts: false, to: f.project, context: context)
        XCTAssertEqual(item.translation("de")?.isOutOfDate, true)
    }

    func testImportAddsItsLanguageAndFontAndRefusesNonsense() throws {
        let f = try makePage()
        let item = try add("Hi", f)
        func file(_ language: String) -> Data {
            Data(#"{"language":"\#(language)","font":"HiraginoSans-W3","strings":[{"id":"\#(item.textID)","text":"x"}]}"#.utf8)
        }
        let plan = try LetteringStrings.plan(file("pt_br"), project: f.project)
        LetteringStrings.apply(plan, replacingConflicts: false, to: f.project, context: context)
        XCTAssertEqual(f.project.letteringLanguages.map(\.code), ["de", "pt-BR"])
        XCTAssertEqual(f.project.letteringLanguages.last?.font, "HiraginoSans-W3")
        XCTAssertThrowsError(try LetteringStrings.plan(file("en"), project: f.project))
        XCTAssertThrowsError(try LetteringStrings.plan(file("klingon!"), project: f.project))
        XCTAssertThrowsError(try LetteringStrings.plan(Data("hello".utf8), project: f.project))
    }

    func testLanguageCodesAreNormalized() {
        for (raw, code) in [("de", "de"), ("pt_br", "pt-BR"), ("ZH-hans", "zh-Hans"), (" ja ", "ja"), ("es-419", "es-419")] {
            XCTAssertEqual(LetteringLanguage.normalized(raw), code)
        }
        XCTAssertNil(LetteringLanguage.normalized(""))
        for language in LetteringLanguage.common { XCTAssertEqual(LetteringLanguage.normalized(language.code), language.code) }
    }

    // MARK: The model

    func testModelTranslatesOnlyLinesThatNeedIt() async throws {
        let f = try makePage()
        let reviewed = try add("One", f), written = try add("Two", f)
        let old = try add("Three", f), fresh = try add("Four", f), machine = try add("Five", f)
        translate(reviewed, "Eins", reviewed: true)
        translate(written, "Zwei", origin: .written)
        translate(old, "alt")
        old.text = "Three!"
        translate(machine, "Fünf")
        let lines = LetteringStrings.lines(f.project)
        func texts(_ redo: Bool) -> Set<String> {
            Set(LetteringTranslator.pending(lines, language: "de", redo: redo).map(\.item.text))
        }
        XCTAssertEqual(texts(false), ["Three!", "Four"])
        XCTAssertEqual(texts(true), ["Three!", "Four", "Five"])

        var asked: [String] = []
        let translator = LetteringTranslator { system, input in
            asked.append(system + input)
            return "<think>{hm}</think>\n```json\n{\"L1\": \"Drei!\", \"L2\": \"Vier\"}\n```"
        }
        let pending = LetteringTranslator.pending(lines, language: "de", redo: false)
        await translator.run(pending, to: german, from: LetteringLanguage(code: "en"), context: context)
        XCTAssertEqual(asked.count, 1)
        XCTAssertTrue(asked[0].contains("from English to German"))
        XCTAssertEqual(Set([old, fresh].map { $0.translation("de")?.text }), ["Drei!", "Vier"])
        XCTAssertEqual(old.translation("de")?.isOutOfDate, false)
        XCTAssertEqual(fresh.translation("de")?.origin, .machine)
        XCTAssertEqual(fresh.translation("de")?.reviewed, false)
        XCTAssertEqual([reviewed, written].map { $0.translation("de")?.text }, ["Eins", "Zwei"])
    }

    func testModelSkippingLinesAndFailingAreReported() async throws {
        let f = try makePage()
        for n in 1...30 { try add("Line \(n)", f) }
        let lines = LetteringStrings.lines(f.project)
        var calls = 0
        let translator = LetteringTranslator { _, _ in
            calls += 1
            if calls == 2 { throw LLMError.httpError(500) }
            return #"{"translations": {"L1": "Zeile", "L2": {"text": "Zeile zwei"}, "L3": ""}}"#
        }
        await translator.run(lines, to: german, from: LetteringLanguage(code: "en"), context: context)
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(LetteringTranslations.count("de", in: f.project), 2)
        XCTAssertEqual(translator.message, "The model didn’t answer: HTTP 500. 2 translated before that.")
        XCTAssertFalse(translator.isRunning)
    }

    // MARK: Export

    func testExportMakesAFolderPerLanguage() throws {
        let f = try makePage()
        let item = try add("Watch me.", f)
        translate(item, "Pass auf.")
        try add("Boom!", f, kind: .soundEffect, panel: 1)
        func plan(_ languages: Set<String>, lettering: Bool = true) -> [ComposedCanvas] {
            var options = PageExportOptions()
            options.languages = languages
            options.includeLettering = lettering
            return PageExportPlanner.plan(options, project: f.project, chapter: f.chapter, page: f.page, context: context)
        }
        XCTAssertEqual(plan(["en"]).map(\.folder), [nil])
        XCTAssertEqual(plan(["en", "de"], lettering: false).map(\.folder), [nil])
        let both = plan(["en", "de"])
        XCTAssertEqual(both.map(\.folder), ["en", "de"])
        XCTAssertEqual(both.map { $0.lettering.contains { $0.text == "PASS AUF." } }, [false, true])
        XCTAssertEqual(PageExportPlanner.warnings(both), ["German: 1 not translated, showing the original."])
        XCTAssertEqual(PageExportPlanner.warnings(plan(["en"])), [])
    }

    func testPackageHoldsCleanArtPositionsAndStrings() throws {
        let f = try makePage()
        let item = try add("Watch me.", f)
        translate(item, "Pass auf.")
        var options = PageExportOptions()
        options.fileType = .package
        options.languages = ["de"]
        let package = LetteringPackage.build(options, project: f.project, chapter: f.chapter, page: f.page,
                                             root: "Book lettering", context: context)
        XCTAssertEqual(package.canvases.map(\.folder), ["Book lettering/art"])
        XCTAssertTrue(package.canvases.allSatisfy(\.lettering.isEmpty))
        XCTAssertEqual(package.files.map(\.path), ["Book lettering/lettering.json", "Book lettering/strings/en.json",
                                                   "Book lettering/strings/de.json"])
        let manifest = try JSONDecoder().decode(LetteringPackageFile.self, from: package.files[0].data)
        let page = try XCTUnwrap(manifest.pages.first), balloon = try XCTUnwrap(page.balloons.first)
        XCTAssertEqual(page.art, "art/ch01-p01.png")
        XCTAssertEqual(balloon.textID, item.textID.uuidString)
        XCTAssertEqual(balloon.languages.keys.sorted(), ["de", "en"])
        let rect = try XCTUnwrap(page.panels.first { $0.id == balloon.panel }).rect
        XCTAssertEqual(balloon.center.x, rect.x + rect.width * item.centerX, accuracy: 1e-6)
        XCTAssertEqual(balloon.center.y, rect.y + rect.height * item.centerY, accuracy: 1e-6)
        let strings = try LetteringStringsFile.decode(package.files[2].data)
        XCTAssertEqual(strings.strings.map(\.text), ["Pass auf."])
    }

    func testExportWritesLanguageFoldersAndThePackage() async throws {
        let f = try makePage()
        translate(try add("Watch me.", f), "Pass auf.")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        var options = PageExportOptions()
        options.languages = ["en", "de"]
        let controller = PageExportController()
        for type in [PageExportFileType.png, .pdf] {
            options.fileType = type
            let canvases = PageExportPlanner.plan(options, project: f.project, chapter: f.chapter, page: f.page, context: context)
            controller.run(canvases, files: [], options: options, bookName: "Book", folder: folder)
            await controller.finished()
        }
        options.fileType = .package
        options.splitSpreads = true
        let package = LetteringPackage.build(options, project: f.project, chapter: f.chapter, page: f.page,
                                             root: "Book lettering", context: context)
        controller.run(package.canvases, files: package.files, options: options, bookName: "Book", folder: folder)
        await controller.finished()

        let written = try FileManager.default.subpathsOfDirectory(atPath: folder.path).filter { $0.contains(".") }.sorted()
        XCTAssertEqual(written, ["Book lettering/art/ch01-p01.png", "Book lettering/lettering.json",
                                 "Book lettering/strings/de.json", "Book lettering/strings/en.json",
                                 "de/ch01-p01.pdf", "de/ch01-p01.png", "en/ch01-p01.pdf", "en/ch01-p01.png"])
        XCTAssertNotEqual(try Data(contentsOf: folder.appendingPathComponent("de/ch01-p01.png")),
                          try Data(contentsOf: folder.appendingPathComponent("en/ch01-p01.png")))
    }
}
