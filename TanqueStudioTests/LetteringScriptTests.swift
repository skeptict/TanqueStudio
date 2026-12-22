import XCTest
import SwiftData
@testable import Tanque_Studio

@MainActor
final class LetteringScriptTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = try ModelContainer(for: ModelStore.schema, configurations: [
            ModelConfiguration("lettering-script-tests", schema: ModelStore.schema, isStoredInMemoryOnly: true)])
    }

    override func tearDown() async throws { container = nil }

    private func makePage(_ templateID: String = "three-tiers", format: BookFormat = .preset(.usComic))
        throws -> (page: StoryPage, project: StoryProject, geometry: PageGeometry) {
        let project = StoryProject(name: "Book", baseConfigJSON: "{}")
        project.bookFormatJSON = format.json
        context.insert(project)
        let chapter = StoryChapter(title: "One")
        context.insert(chapter)
        chapter.project = project
        let template = try XCTUnwrap(PageTemplateLibrary.template(id: templateID, in: PageTemplateLibrary.bundled()))
        let page = PageLayoutController.addPage(template, to: chapter, after: nil, context: context)
        return (page, project, try XCTUnwrap(PageLayoutController.geometry(for: page, format: format)))
    }

    private func entries(_ script: String, _ page: StoryPage, _ geo: PageGeometry) -> [LetteringScriptPlacer.Entry] {
        LetteringScriptPlacer.entries(LetteringScript.parse(script).lines, page: page, panelCount: geo.panelRects.count)
    }

    private func place(_ entries: [LetteringScriptPlacer.Entry], _ page: StoryPage, _ geo: PageGeometry) -> [LetteringItem] {
        LetteringScriptPlacer.place(entries, on: page, geometry: geo, style: LetteringStyle(), context: context)
    }

    // MARK: Parsing

    func testReadsEveryFormInTheFormat() {
        let parsed = LetteringScript.parse("""
        - **Caption:** The harbour, midnight.
        - **Caption (panel 2):** Meanwhile…
        - **Hob:** Nobody gets out tonight.
        - **Hob (thought):** I hope.
        - **Hob (panel 3, thought):** Run: now!
        - **Title:** The Lighthouse
        - **SFX:** Boom!
        """)
        XCTAssertEqual(parsed.unread, [])
        XCTAssertEqual(parsed.lines.map(\.kind), [.caption, .caption, .speech, .thought, .thought, .caption, .soundEffect])
        XCTAssertEqual(parsed.lines.map(\.speaker), ["", "", "Hob", "Hob", "Hob", "", ""])
        XCTAssertEqual(parsed.lines.map(\.panel), [nil, 2, nil, nil, 3, nil, nil])
        XCTAssertEqual(parsed.lines[4].text, "Run: now!")
        XCTAssertEqual(parsed.lines.map(\.source)[2...3], ["Hob: Nobody gets out tonight.", "Hob (thought): I hope."])
    }

    func testForgivesMarkdownVariations() {
        let parsed = LetteringScript.parse("""
        * **Hob**: “Who's there?”
        1. **Mara** (panel 2): *Nobody*
        Hob: Then who spoke?
          Not me.
        Caption: none
        """)
        XCTAssertEqual(parsed.unread, [])
        XCTAssertEqual(parsed.lines.map(\.text), ["Who's there?", "Nobody", "Then who spoke? Not me."])
        XCTAssertEqual(parsed.lines.map(\.panel), [nil, 2, nil])
    }

    func testReadsOnlyTheLetteringBlockOfAWholePage() {
        let parsed = LetteringScript.parse("""
        ## Page 4
        - **Panel 1:** Hob on the pier.
        - **Mood:** tense

        ### Lettering
        - **Hob:** Hello?

        ### Notes
        - **Colour:** blue
        """)
        XCTAssertEqual(parsed, .init(lines: [.init(kind: .speech, speaker: "Hob", text: "Hello?", label: "Hob")]))

        let nested = LetteringScript.parse("""
        - **Lettering:**
          - **Hob:** Hello?
        - **Notes:** keep it dark
        """)
        XCTAssertEqual(nested.lines.map(\.text), ["Hello?"])
    }

    func testNothingIsDroppedSilently() {
        let parsed = LetteringScript.parse("""
        - **Panel 2:** a wide shot
        - just some words
        - **Hob:**

        ## Lettering2
        remember this, all of you: run
        """)
        XCTAssertEqual(parsed.lines, [])
        XCTAssertEqual(parsed.unread, ["- **Panel 2:** a wide shot", "- just some words", "remember this, all of you: run",
                                       "Hob: (no text)"])

        let two = LetteringScript.parse("## Lettering\n- **Hob:** One\n## Lettering\n- **Hob:** Two")
        XCTAssertEqual(two.lines.map(\.text), ["One"])
        XCTAssertEqual(two.unread.count, 1)
    }

    func testSceneFieldsBecomeACaptionAndABalloonPerLine() {
        let lines = LetteringScript.lines(narrator: "Midnight.\nThe harbour.",
                                          dialogue: "Hob: Who's there?\nMara (thought): Not yet.\n\"Just a voice.\"", panel: 2)
        XCTAssertEqual(lines.map(\.kind), [.caption, .speech, .thought, .speech])
        XCTAssertEqual(lines.map(\.text), ["Midnight. The harbour.", "Who's there?", "Not yet.", "Just a voice."])
        XCTAssertEqual(lines.map(\.speaker), ["", "Hob", "Mara", ""])
        XCTAssertEqual(Set(lines.map(\.panel)), [2])
        XCTAssertEqual(LetteringScript.lines(narrator: "none", dialogue: nil, panel: 1), [])
    }

    // MARK: Panels

    func testLinesFollowTheirPanelAndMissingPanelsAreFlagged() throws {
        let (page, _, geo) = try makePage()
        let found = entries("Hob: One\nHob (panel 2): Two\nHob: Three\nHob (panel 9): Four", page, geo)
        XCTAssertEqual(found.map(\.panelIndex), [0, 1, 1, 2])
        XCTAssertEqual(found.map(\.missingPanel), [nil, nil, nil, 9])
    }

    func testOnePanelPageTakesEverythingInPanelOrder() throws {
        let (page, _, geo) = try makePage("splash")
        let found = entries("Hob (panel 3): Late\nHob (panel 1): Early\nMara: Next", page, geo)
        XCTAssertEqual(found.map(\.line.text), ["Early", "Next", "Late"])
        XCTAssertEqual(found.map(\.panelIndex), [0, 0, 0])
        XCTAssertTrue(found.allSatisfy { $0.missingPanel == nil })
        XCTAssertEqual(place(found, page, geo).map(\.text), page.readingLettering.map(\.text))
    }

    func testBalloonsStackInTheirPanelInReadingOrder() throws {
        for format in [BookFormat.preset(.usComic), .preset(.verticalScroll)] {
            let (page, _, geo) = try makePage(format: format)
            let items = place(entries("Caption (panel 2): First\nHob: Second\nMara: Third\nCaption (panel 1): Zeroth", page, geo), page, geo)
            XCTAssertEqual(page.readingLettering.map(\.text), ["Zeroth", "First", "Second", "Third"])
            XCTAssertTrue(items.allSatisfy(\.needsPlacing))
            XCTAssertTrue(items.allSatisfy { $0.tailX == 0.5 && $0.tailY == 0.5 })

            let bodies = page.readingLettering.map {
                LetteringRenderer.bodyRect(LetteringController.compose($0, on: page, geometry: geo, style: LetteringStyle()))
            }
            for (body, panel) in zip(bodies, [0, 1, 1, 1]) { XCTAssertTrue(geo.panelRects[panel].rect.contains(body)) }
            XCTAssertLessThan(bodies[1].maxY, bodies[2].minY)
            XCTAssertLessThan(bodies[2].maxY, bodies[3].minY)
        }
    }

    func testTooManyLinesStayInsideThePanel() throws {
        let (page, _, geo) = try makePage()
        let script = (1...14).map { "Hob (panel 1): Line number \($0) of a very talkative scene" }.joined(separator: "\n")
        _ = place(entries(script, page, geo), page, geo)
        XCTAssertEqual(page.readingLettering.map(\.text), entries(script, page, geo).map(\.line.text))
        for item in page.lettering {
            let composed = LetteringController.compose(item, on: page, geometry: geo, style: LetteringStyle())
            XCTAssertFalse(LetteringController.overflows(composed, anchor: geo.panelRects[0].rect))
        }
    }

    // MARK: Importing again

    func testSecondImportAddsOnlyWhatIsNew() throws {
        let (page, _, geo) = try makePage()
        let added = place(entries("Hob: No.\nHob (panel 2): Fine.", page, geo), page, geo)
        added[0].text = "NEVER."                                          // edited on the page, same script line
        // Moved to another panel in the script, a repeat, and a new line.
        let again = entries("**HOB:**  no.\nHob (panel 3): Fine.\nHob: No.\nMara: New", page, geo)
        XCTAssertEqual(again.map(\.isPlaced), [true, true, false, false])

        LetteringController.delete(added[0], from: page, context: context)
        XCTAssertEqual(entries("Hob: No.", page, geo).map(\.isPlaced), [false])
    }

    func testMovingABalloonMarksItPlaced() throws {
        let (page, _, geo) = try makePage()
        let items = place(entries("Hob: One\nHob: Two\nHob: Three", page, geo), page, geo)
        LetteringController.moveBody(items[0], by: CGSize(width: 0.1, height: 0), on: page, geometry: geo)
        LetteringController.moveTail(items[1], by: CGSize(width: 0.1, height: 0), on: page, geometry: geo)
        XCTAssertEqual(items.map(\.needsPlacing), [false, false, true])
    }

    func testSceneRouteUsesEachPanelsScene() throws {
        let (page, project, geo) = try makePage()
        let scene = StoryScene(title: "Pier", dialogueText: "Hob: Hello?", narratorText: "Midnight.")
        context.insert(scene)
        scene.chapter = page.chapter
        page.panel(forSlot: geo.template.panels[1].id)?.sceneID = scene.id
        let lines = LetteringScriptPlacer.sceneLines(page: page, project: project, geometry: geo)
        XCTAssertEqual(lines.map(\.source), ["Caption: Midnight.", "Hob: Hello?"])
        XCTAssertEqual(lines.map(\.panel), [2, 2])
    }
}
