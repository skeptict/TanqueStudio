import XCTest
import SwiftData
@testable import Tanque_Studio

/// Opening, backing up and recovering the SwiftData store.
@MainActor
final class ModelStoreTests: XCTestCase {

    private var folder: URL!
    private var storeURL: URL { folder.appendingPathComponent("TanqueStudio.store") }
    private var backups: URL { folder.appendingPathComponent("Backups") }
    private var configuration: ModelConfiguration { ModelConfiguration("TanqueStudio", schema: ModelStore.schema, url: storeURL) }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("modelstore-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    func testTestRunsAndTheFlagGetAScratchStoreAndNormalLaunchesDoNot() throws {
        let suite = "modelstore-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertNil(ModelStore.scratchURL(environment: [:], defaults: defaults))
        XCTAssertNotNil(ModelStore.scratchURL(environment: ["XCTestConfigurationFilePath": "x"], defaults: defaults))
        defaults.set(true, forKey: "scratchStore")
        let url = try XCTUnwrap(ModelStore.scratchURL(environment: [:], defaults: defaults))
        XCTAssertTrue(url.path.hasPrefix(FileManager.default.temporaryDirectory.path))
        // This very process.
        XCTAssertNotNil(ModelStore.scratchURL())
    }

    func testAStoreThatWontOpenIsBackedUpBeforeTheWipe() throws {
        let junk = Data("not a database, but someone's work".utf8)
        try junk.write(to: storeURL)
        var wiped = false
        let container = try ModelStore.open(configuration, backups: backups) { wiped = true }
        XCTAssertTrue(wiped)
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<StoryProject>()), 0)
        let made = try FileManager.default.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil)
        XCTAssertEqual(made.count, 1)
        XCTAssertTrue(made[0].lastPathComponent.hasPrefix("before-recovery-wipe-"))
        XCTAssertEqual(try Data(contentsOf: made[0].appendingPathComponent("TanqueStudio.store")), junk)
    }

    func testAStoreThatCantBeBackedUpIsNotWiped() throws {
        let junk = Data("not a database".utf8)
        try junk.write(to: storeURL)
        // A file where the backups folder should go makes the copy fail.
        try Data().write(to: backups)
        XCTAssertThrowsError(try ModelStore.open(configuration, backups: backups) { XCTFail("wiped") })
        XCTAssertEqual(try Data(contentsOf: storeURL), junk)
    }

    func testAGoodStoreOpensWithoutABackup() throws {
        do {
            let container = try ModelStore.open(configuration, backups: backups)
            container.mainContext.insert(StoryProject(name: "Kept", baseConfigJSON: "{}"))
            try container.mainContext.save()
        }
        let again = try ModelStore.open(configuration, backups: backups) { XCTFail("wiped") }
        XCTAssertEqual(try again.mainContext.fetch(FetchDescriptor<StoryProject>()).map(\.name), ["Kept"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: backups.path))
    }

    /// `Fixtures/schema-v4.store` was written by 0.9.68 (schema 4): one project,
    /// one chapter, one three-panel page, a crop on its first panel.
    func testAVersion4StoreMigratesWithItsPagesAndTakesLettering() throws {
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "schema-v4", withExtension: "store"))
        try FileManager.default.copyItem(at: fixture, to: storeURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: storeURL.path)
        do {
            // Held on purpose: a context whose container is gone traps.
            let container = try ModelStore.open(configuration, backups: backups) { XCTFail("wiped") }
            let context = container.mainContext
            let project = try XCTUnwrap(context.fetch(FetchDescriptor<StoryProject>()).first)
            XCTAssertEqual(project.name, "V4 Book")
            XCTAssertNil(project.letteringStyleJSON)
            let page = try XCTUnwrap(project.chapters.first?.pages.first)
            XCTAssertEqual(page.panels.count, 3)
            XCTAssertEqual(page.lettering.count, 0)
            let slot = try XCTUnwrap(page.template?.panels.first?.id)
            XCTAssertEqual(page.panel(forSlot: slot)?.crop, PanelCrop(x: 0.1, y: 0.2, w: 0.5, h: 0.6))
            let geometry = try XCTUnwrap(PageLayoutController.geometry(for: page, format: .default))
            LetteringController.add(.speech, to: page, panel: page.panel(forSlot: slot), geometry: geometry, context: context)
            try context.save()
        }
        let again = try ModelStore.open(configuration, backups: backups) { XCTFail("wiped") }
        let item = try XCTUnwrap(again.mainContext.fetch(FetchDescriptor<LetteringItem>()).first)
        XCTAssertEqual(item.page?.chapter?.project?.name, "V4 Book")
    }
}
