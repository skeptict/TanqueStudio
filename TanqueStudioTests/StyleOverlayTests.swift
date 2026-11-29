import XCTest
import AppKit
import CryptoKit
@testable import Tanque_Studio

/// Your own styles: the overlay on top of the bundled library. Every write goes to a
/// temp-directory store — never the real Application Support folder — and the
/// bundled file is only ever read.
@MainActor
final class StyleOverlayTests: XCTestCase {

    private final class FakeClient: DrawThingsProvider {
        let transport: DrawThingsTransport = .http
        private(set) var prompts: [String] = []
        func checkConnection() async -> Bool { true }
        func fetchModels() async throws -> [DrawThingsModel] { [] }
        func fetchLoRAs() async throws -> [DrawThingsLoRA] { [] }
        func generateImage(
            prompt: String, sourceImage: NSImage?, mask: NSImage?,
            config: DrawThingsGenerationConfig, onProgress: ((GenerationProgress) -> Void)?
        ) async throws -> [NSImage] {
            prompts.append(prompt)
            return [StyleLibraryTests.pixel()]
        }
    }

    private var tempRoot: URL!
    private var client: FakeClient!

    private let bundled = [
        StyleEntry(name: "Alpha", prompt: "alpha prose", section: "Painting"),
        StyleEntry(name: "Bravo", prompt: "bravo prose", section: "Painting"),
        StyleEntry(name: "Charlie", prompt: "charlie prose", section: "Design"),
        StyleEntry(name: "Delta", prompt: "delta prose", section: "Design"),
    ]

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("StyleOverlayTests-\(UUID().uuidString)", isDirectory: true)
        client = FakeClient()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    private func makeController() -> StyleBrowserController {
        let client = self.client!
        return StyleBrowserController(library: bundled, store: StyleBrowserStore(root: tempRoot),
                                      makeClient: { client })
    }

    private func makeSet(_ controller: StyleBrowserController) throws -> StyleBrowserSet {
        let config = DrawThingsGenerationConfig(seed: 7, model: "test_image_model.ckpt")
        return try controller.createSet(subject: "a lighthouse", config: config, negativePrompt: "")
    }

    private func style(_ controller: StyleBrowserController, named name: String) -> StyleEntry {
        controller.allStyles.first { $0.name == name }!
    }

    // MARK: - The bundled file

    /// The overlay never writes to it: still byte for byte the upstream file.
    func testTheBundledFileIsByteForByteUpstream() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "clio-styles", withExtension: "json"))
        let digest = SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(digest, "a25e6cd848ec7930bcc8004b44adabc1babcfd83e8e885757cc6e33d3529d3ff")
    }

    func testBundledStylesKeyOnTheirBundledName() {
        for style in StyleLibrary.loadBundled() {
            XCTAssertEqual(style.key, style.name)
            XCTAssertFalse(style.isUserAdded)
        }
    }

    func testNoOverlayMeansTheBundledLibrary() {
        let controller = makeController()
        XCTAssertEqual(controller.library, bundled)
        XCTAssertTrue(controller.overlay.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempRoot.appendingPathComponent("user-styles.json").path))
    }

    // MARK: - Add

    func testAddedStyleJoinsTheEndOfItsCategoryAndSurvivesARelaunch() throws {
        let controller = makeController()
        let added = try controller.addStyle(name: "  Echo  ", prompt: " echo prose ", section: "Painting")
        XCTAssertTrue(added.isUserAdded)
        XCTAssertEqual(added.name, "Echo")
        XCTAssertEqual(added.prompt, "echo prose")
        XCTAssertEqual(controller.library.map(\.name), ["Alpha", "Bravo", "Echo", "Charlie", "Delta"])
        XCTAssertEqual(controller.origin(of: added), .added)

        let relaunched = makeController()
        XCTAssertEqual(relaunched.library.map(\.name), ["Alpha", "Bravo", "Echo", "Charlie", "Delta"])
        XCTAssertEqual(relaunched.library[2].key, added.key)
    }

    func testDuplicateNamesAreRefusedWhateverTheCase() throws {
        let controller = makeController()
        XCTAssertThrowsError(try controller.addStyle(name: "alpha", prompt: "p", section: "Painting")) {
            XCTAssertEqual($0 as? StyleEditError, .duplicateName("alpha"))
        }
        try controller.addStyle(name: "Echo", prompt: "p", section: "Design")
        XCTAssertThrowsError(try controller.addStyle(name: "ECHO ", prompt: "p", section: "Design"))
        // A hidden style keeps its name.
        try controller.removeStyle(style(controller, named: "Bravo"))
        XCTAssertThrowsError(try controller.addStyle(name: "Bravo", prompt: "p", section: "Design"))
        // So does a renamed one's original, or reverting it would make two of them.
        try controller.updateStyle("Charlie", name: "Charles", prompt: "charlie prose", section: "Design")
        XCTAssertThrowsError(try controller.addStyle(name: "Charlie", prompt: "p", section: "Design"))
        XCTAssertEqual(controller.overlay.added.count, 1)
    }

    func testBlankFieldsAndUnknownCategoriesAreRefused() {
        let controller = makeController()
        XCTAssertThrowsError(try controller.addStyle(name: " ", prompt: "p", section: "Painting")) {
            XCTAssertEqual($0 as? StyleEditError, .emptyName)
        }
        XCTAssertThrowsError(try controller.addStyle(name: "Echo", prompt: "\n", section: "Painting")) {
            XCTAssertEqual($0 as? StyleEditError, .emptyPrompt)
        }
        XCTAssertThrowsError(try controller.addStyle(name: "Echo", prompt: "p", section: "Sculpture")) {
            XCTAssertEqual($0 as? StyleEditError, .unknownCategory("Sculpture"))
        }
        XCTAssertTrue(controller.overlay.isEmpty)
    }

    // MARK: - Edit

    func testEditingABundledStyleKeepsItsKeyAndCanMoveCategory() throws {
        let controller = makeController()
        let edited = try controller.updateStyle("Alpha", name: "Alpha Prime", prompt: "new prose", section: "Design")
        XCTAssertEqual(edited.key, "Alpha")
        XCTAssertEqual(controller.origin(of: edited), .edited)
        XCTAssertEqual(controller.library.map(\.name), ["Bravo", "Alpha Prime", "Charlie", "Delta"])
        XCTAssertEqual(controller.overlay.edits["Alpha"], StyleEdit(name: "Alpha Prime", prompt: "new prose", section: "Design"))
        XCTAssertNoThrow(try controller.updateStyle("Alpha", name: "alpha prime", prompt: "x", section: "Design"),
                         "a style may keep (or recase) its own name")
    }

    func testEditingBackToTheOriginalStopsCountingAsEdited() throws {
        let controller = makeController()
        try controller.updateStyle("Bravo", name: "Bravo", prompt: "changed", section: "Painting")
        try controller.updateStyle("Bravo", name: "Bravo", prompt: "bravo prose", section: "Painting")
        XCTAssertTrue(controller.overlay.edits.isEmpty)
        XCTAssertEqual(controller.origin(of: style(controller, named: "Bravo")), .bundled)
    }

    func testEditingYourOwnStyleChangesItInPlace() throws {
        let controller = makeController()
        let added = try controller.addStyle(name: "Echo", prompt: "p", section: "Painting")
        try controller.updateStyle(added.key, name: "Echo Two", prompt: "q", section: "Design")
        XCTAssertEqual(controller.overlay.added, [StyleEntry(name: "Echo Two", prompt: "q", section: "Design", key: added.key)])
        XCTAssertTrue(controller.overlay.edits.isEmpty)
    }

    // MARK: - Hide, revert, reset

    func testHidingABundledStyleTakesItOutOfTheGridAndUnhideBringsItBack() throws {
        let controller = makeController()
        let charlie = style(controller, named: "Charlie")
        try controller.removeStyle(charlie)
        XCTAssertEqual(controller.library.map(\.name), ["Alpha", "Bravo", "Delta"])
        XCTAssertEqual(controller.hiddenStyles.map(\.name), ["Charlie"])
        XCTAssertTrue(controller.isHidden(charlie))
        XCTAssertEqual(makeController().hiddenStyles.map(\.name), ["Charlie"])

        try controller.unhide(charlie)
        XCTAssertEqual(controller.library, bundled)
        XCTAssertTrue(controller.overlay.isEmpty)
    }

    func testDeletingYourStyleRemovesItAndItsCollectionEntries() throws {
        let controller = makeController()
        let added = try controller.addStyle(name: "Echo", prompt: "p", section: "Painting")
        controller.toggleFavorite(added)
        controller.toggleFavorite(style(controller, named: "Alpha"))
        try controller.removeStyle(added)
        XCTAssertTrue(controller.overlay.added.isEmpty)
        XCTAssertTrue(controller.overlay.hidden.isEmpty, "yours are deleted, not hidden")
        XCTAssertEqual(controller.favorites.styleNames, ["Alpha"])
    }

    func testRevertToOriginalUndoesOneEditOnly() throws {
        let controller = makeController()
        try controller.updateStyle("Alpha", name: "A2", prompt: "a2", section: "Painting")
        try controller.updateStyle("Delta", name: "D2", prompt: "d2", section: "Design")
        try controller.revertToOriginal(style(controller, named: "A2"))
        XCTAssertEqual(style(controller, named: "Alpha"), bundled[0])
        XCTAssertEqual(Array(controller.overlay.edits.keys), ["Delta"])
        XCTAssertNotNil(controller.original(of: style(controller, named: "D2")))
    }

    func testRestoreDefaultStylesClearsTheOverlay() throws {
        let controller = makeController()
        let added = try controller.addStyle(name: "Echo", prompt: "p", section: "Painting")
        controller.toggleFavorite(added)
        try controller.updateStyle("Alpha", name: "A2", prompt: "a2", section: "Painting")
        try controller.removeStyle(style(controller, named: "Bravo"))
        controller.source = .mine

        try controller.restoreDefaultStyles()
        XCTAssertTrue(controller.overlay.isEmpty)
        XCTAssertEqual(controller.library, bundled)
        XCTAssertEqual(controller.source, .all)
        XCTAssertTrue(controller.favorites.styleNames.isEmpty)
        XCTAssertEqual(makeController().library, bundled)
    }

    // MARK: - On disk

    func testTheOverlayFileHasRoomForCategoriesAndReadsWithFieldsMissing() throws {
        let decoder = JSONDecoder()
        let bare = try decoder.decode(StyleLibraryOverlay.self, from: Data("{}".utf8))
        XCTAssertEqual(bare, .empty)
        let future = try decoder.decode(StyleLibraryOverlay.self, from: Data(#"""
            {"version": 1, "hidden": ["Alpha"], "categories": ["Sculpture"], "somethingNew": true}
            """#.utf8))
        XCTAssertEqual(future.hidden, ["Alpha"])
        XCTAssertEqual(future.categories, ["Sculpture"])
    }

    func testAnUnreadableOverlayIsShownAndNeverOverwritten() throws {
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        let url = tempRoot.appendingPathComponent("user-styles.json")
        try Data("not json".utf8).write(to: url)
        let controller = makeController()
        XCTAssertNotNil(controller.stylesError)
        XCTAssertEqual(controller.library, bundled)
        XCTAssertThrowsError(try controller.addStyle(name: "Echo", prompt: "p", section: "Painting")) {
            XCTAssertEqual($0 as? StyleEditError, .cantSave)
        }
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "not json")
    }

    /// A set.json and collections.json written before style keys existed: renders
    /// and collection entries keyed by name, no stylePrompt.
    func testSetsAndCollectionsFromBeforeStyleKeysStillLoad() throws {
        let setID = UUID()
        let dir = tempRoot.appendingPathComponent(setID.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("images"), withIntermediateDirectories: true)
        try Data([0x89]).write(to: dir.appendingPathComponent("images/Bravo.png"))
        try Data(#"""
        {"configJSON": "{}", "createdAt": "2026-10-28T12:00:00Z", "id": "\#(setID.uuidString)", "seed": 9,
         "subject": "a fox", "renders": {"Bravo": {"file": "images/Bravo.png", "renderedAt": "2026-10-28T12:01:00Z"}}}
        """#.utf8).write(to: dir.appendingPathComponent("set.json"))
        try Data(#"""
        [{"id": "00000000-0000-0000-0000-00000000F4A5", "name": "Favorites", "styleNames": ["Delta"]}]
        """#.utf8).write(to: tempRoot.appendingPathComponent("collections.json"))

        let controller = makeController()
        let set = try XCTUnwrap(controller.sets.first)
        XCTAssertTrue(controller.isRendered(style(controller, named: "Bravo"), in: set))
        XCTAssertFalse(controller.isEditedSinceRender(style(controller, named: "Bravo"), in: set),
                       "an old render doesn't know its paragraph, so it never claims an edit")
        XCTAssertTrue(controller.isFavorite(style(controller, named: "Delta")))

        // Renaming a bundled style keeps its render.
        let renamed = try controller.updateStyle("Bravo", name: "Bravissimo", prompt: "bravo prose", section: "Painting")
        XCTAssertTrue(controller.isRendered(renamed, in: set))
    }

    // MARK: - Renders

    func testFileStems() {
        XCTAssertEqual(StyleLibrary.fileStem(for: StyleEntry(name: "Film Noir (2)", prompt: "p", section: "s")), "Film Noir (2)")
        let renamedBundled = StyleEntry(name: "Noir!", prompt: "p", section: "s", key: "Film Noir (2)")
        XCTAssertEqual(StyleLibrary.fileStem(for: renamedBundled), "Film Noir (2)", "bundled files don't move on rename")

        let key = "user-ABCDEF12-0000-0000-0000-000000000000"
        XCTAssertEqual(StyleLibrary.fileStem(for: StyleEntry(name: "🎨✨", prompt: "p", section: "s", key: key)), "style ABCDEF12")
        let a = StyleLibrary.fileStem(for: StyleEntry(name: "Foo?", prompt: "p", section: "s", key: StyleEntry.newUserKey()))
        let b = StyleLibrary.fileStem(for: StyleEntry(name: "Foo!", prompt: "p", section: "s", key: StyleEntry.newUserKey()))
        XCTAssertNotEqual(a, b)
        XCTAssertTrue(a.hasPrefix("Foo "))
    }

    func testARenderRemembersItsParagraphSoAnEditShows() async throws {
        let controller = makeController()
        let set = try makeSet(controller)
        await controller.render([bundled[0]], inSet: set.id)?.value
        let rendered = try XCTUnwrap(controller.sets.first?.renders["Alpha"])
        XCTAssertEqual(rendered.stylePrompt, "alpha prose")
        XCTAssertFalse(controller.isEditedSinceRender(bundled[0], in: controller.sets[0]))

        let edited = try controller.updateStyle("Alpha", name: "Alpha", prompt: "sharper prose", section: "Painting")
        XCTAssertTrue(controller.isEditedSinceRender(edited, in: controller.sets[0]))
    }

    func testYourStyleRendersWithItsOwnTextAndARenameMovesItsFile() async throws {
        let controller = makeController()
        let set = try makeSet(controller)
        let added = try controller.addStyle(name: "Echo", prompt: "echo prose", section: "Design")
        await controller.render([added], inSet: set.id)?.value
        XCTAssertEqual(client.prompts.last, "Style: Echo: echo prose. Subject: a lighthouse")
        let first = try XCTUnwrap(controller.sets[0].renders[added.key]?.file)
        let store = controller.store
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.url(for: first, in: controller.sets[0]).path))

        let renamed = try controller.updateStyle(added.key, name: "Echo Two", prompt: "echo prose", section: "Design")
        XCTAssertTrue(controller.isRendered(renamed, in: controller.sets[0]), "the render follows the key")
        await controller.render([renamed], inSet: set.id, force: true)?.value
        let second = try XCTUnwrap(controller.sets[0].renders[added.key]?.file)
        XCTAssertNotEqual(first, second)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.url(for: second, in: controller.sets[0]).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.url(for: first, in: controller.sets[0]).path),
                       "the old name's file goes once the new one is written")
    }

    func testHidingAQueuedStyleTakesItOutOfTheQueue() throws {
        let controller = makeController()
        let set = try makeSet(controller)
        controller.render(bundled, inSet: set.id)
        XCTAssertTrue(controller.isQueued(bundled[3]))
        let totalBefore = controller.total
        try controller.removeStyle(bundled[3])
        XCTAssertFalse(controller.isQueued(bundled[3]))
        XCTAssertEqual(controller.total, totalBefore - 1)
        controller.cancel()
    }
}
