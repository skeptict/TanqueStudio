import XCTest
import SwiftData
@testable import Tanque_Studio

/// Which page ⌘K's "Letter This Page" goes to.
@MainActor
final class LetterShortcutTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var defaults: UserDefaults!
    private let suite = "letter-shortcut-tests"

    override func setUp() async throws {
        container = try ModelContainer(for: ModelStore.schema, configurations: [
            ModelConfiguration("letter-shortcut-tests", schema: ModelStore.schema, isStoredInMemoryOnly: true)])
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        container = nil
    }

    private func makeChapter(_ name: String, modified: TimeInterval) -> StoryChapter {
        let project = StoryProject(name: name, baseConfigJSON: "{}")
        project.modifiedAt = Date(timeIntervalSince1970: modified)
        context.insert(project)
        let chapter = StoryChapter(title: "One")
        context.insert(chapter)
        chapter.project = project
        return chapter
    }

    private func addPage(to chapter: StoryChapter) throws -> StoryPage {
        let template = try XCTUnwrap(PageTemplateLibrary.template(id: "three-tiers", in: PageTemplateLibrary.bundled()))
        return PageLayoutController.addPage(template, to: chapter, after: chapter.sortedPages.last, context: context)
    }

    func testGoesToTheLastPageShownEvenInAnOlderProject() throws {
        let old = makeChapter("Old", modified: 1)
        _ = try addPage(to: old)
        let second = try addPage(to: old)
        _ = try addPage(to: makeChapter("New", modified: 2))

        LetterShortcut(defaults: defaults).noteShown(second.id)
        // A new instance: the page is remembered across launches.
        let target = try XCTUnwrap(LetterShortcut(defaults: defaults).target(in: context))
        XCTAssertEqual(target.pageID, second.id)
        XCTAssertEqual(target.chapterID, old.id)
        XCTAssertTrue(target.isLastShown)
        XCTAssertEqual(target.label, "Old · One · Page 2")
    }

    func testFallsBackToTheNewestProjectWithAPageWhenTheLastOneIsGone() throws {
        _ = try addPage(to: makeChapter("Old", modified: 1))
        let page = try addPage(to: makeChapter("New", modified: 2))
        _ = makeChapter("Newest, no pages", modified: 3)

        let shortcut = LetterShortcut(defaults: defaults)
        shortcut.noteShown(UUID())
        let target = try XCTUnwrap(shortcut.target(in: context))
        XCTAssertEqual(target.pageID, page.id)
        XCTAssertFalse(target.isLastShown)
    }

    func testOffersAChapterWhenThereAreNoPagesAndNothingWhenThereAreNoChapters() throws {
        let shortcut = LetterShortcut(defaults: defaults)
        XCTAssertNil(shortcut.target(in: context))
        let chapter = makeChapter("Book", modified: 1)
        let target = try XCTUnwrap(shortcut.target(in: context))
        XCTAssertEqual(target.chapterID, chapter.id)
        XCTAssertNil(target.pageID)
    }
}
