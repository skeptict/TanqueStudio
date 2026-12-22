import XCTest
import SwiftUI
@testable import Tanque_Studio

/// DT+'s file list, and what the app says about a model because of it. Nothing here goes
/// to the network. The rule under test throughout: DT+ is a condition ("if Bridge Mode is
/// on"), never a promise, and an empty list means "couldn't be checked".
@MainActor
final class DTPlusCatalogTests: XCTestCase {

    private struct Offline: Error {}
    private var folder: URL!
    private var cache: URL { folder.appendingPathComponent("dt_plus_files.json") }
    private let server = [DrawThingsModel(name: "Qwen", filename: "qwen_i8x.ckpt")]
    private let cloud: Set<String> = ["qwen_i8x.ckpt", "qwen_q8p.ckpt"]

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("DTPlus-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func list(_ count: Int) -> [String] { (0..<count).map { "m\($0).ckpt" } }

    // MARK: The list

    func testItIsAskedOnceADayAndOutlivesTheLaunch() async {
        var calls = 0
        let catalog = DTPlusCatalog(fetch: { calls += 1; return self.list(150) }, cacheURL: cache)
        XCTAssertTrue(catalog.files.isEmpty)
        await catalog.refreshIfNeeded()
        await catalog.refreshIfNeeded()
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(catalog.files.count, 150)

        let relaunched = DTPlusCatalog(fetch: { calls += 1; return self.list(160) }, cacheURL: cache)
        XCTAssertEqual(relaunched.files.count, 150)
        await relaunched.refreshIfNeeded()
        XCTAssertEqual(calls, 1)
        await relaunched.refreshIfNeeded(now: Date().addingTimeInterval(25 * 60 * 60))
        XCTAssertEqual(relaunched.files.count, 160)
    }

    func testAFailureOrAShortAnswerKeepsTheLastListAndWaitsAnHour() async {
        var calls = 0
        var answer: [String]? = list(150)
        let catalog = DTPlusCatalog(fetch: {
            calls += 1
            guard let answer else { throw Offline() }
            return answer
        }, cacheURL: cache)
        let start = Date()
        await catalog.refreshIfNeeded(now: start)
        let day = DTPlusCatalog.refreshInterval + 1
        answer = nil
        await catalog.refreshIfNeeded(now: start.addingTimeInterval(day))
        await catalog.refreshIfNeeded(now: start.addingTimeInterval(day + 60))
        XCTAssertEqual(calls, 2, "no second try within the hour")
        answer = ["only_one.ckpt"]
        await catalog.refreshIfNeeded(now: start.addingTimeInterval(day + 3700))
        XCTAssertEqual(calls, 3)
        XCTAssertEqual(catalog.files.count, 150)
    }

    func testUnitTestsNeverAskTheCloud() async {
        await DTPlusCatalog.shared.refreshIfNeeded()
        XCTAssertTrue(DTPlusCatalog.shared.files.isEmpty)
    }

    // MARK: Where a model is

    func testPlaces() {
        func place(_ m: String, _ s: [DrawThingsModel], _ c: Set<String>) -> ModelAvailability.Place {
            ModelAvailability.place(of: m, onServer: s, dtPlus: c)
        }
        XCTAssertEqual(place("qwen_i8x.ckpt", server, cloud), .server, "the server wins over DT+")
        XCTAssertEqual(place("qwen_q8p.ckpt", server, cloud), .dtPlus)
        XCTAssertEqual(place("ghost.ckpt", server, cloud), .neither)
        XCTAssertEqual(place("ghost.ckpt", server, []), .notOnServer, "DT+ unchecked is not DT+ lacking it")
        XCTAssertEqual(place("ghost.ckpt", [], cloud), .unknown, "an unreachable server is not a missing model")
        XCTAssertEqual(place("qwen_q8p.ckpt", [], cloud), .dtPlus)
        XCTAssertEqual(place(" ", server, cloud), .unknown)
    }

    func testOnlyAMissingModelIsDoubtful() {
        XCTAssertEqual(ModelAvailability.Place.allCases.filter(\.isDoubtful), [.neither, .notOnServer])
    }

    // MARK: Menus

    private func entry(_ name: String) -> RecipeEntry {
        RecipeEntry(id: name, name: name, kind: .drawThingsPreset, json: "{\"model\": \"\(name).ckpt\"}", notes: nil)
    }

    /// The real AppKit menu, so the group titles are what a click would show.
    func testPresetMenusAreGroupedByWhereTheModelIs() {
        guard #available(macOS 14.4, *) else { return }
        let entries = ["ghost", "qwen_q8p", "qwen_i8x", "phantom"].map(entry)
        func titles(_ place: @escaping (RecipeEntry) -> ModelAvailability.Place) -> [String] {
            let menu = NSHostingMenu(rootView: RecipePlaceGroups(entries: entries, place: place) { _ in })
            menu.update()
            return menu.items.filter { !$0.isSeparatorItem }.map(\.title)
        }
        XCTAssertEqual(titles { ModelAvailability.place(of: $0.model!, onServer: self.server, dtPlus: self.cloud) },
                       ["On this server", "qwen_i8x", "On DT+ (needs Bridge Mode)", "qwen_q8p",
                        "Not found on this server or DT+", "ghost", "phantom"])
        XCTAssertEqual(titles { _ in .unknown }.filter { !$0.isEmpty }, ["ghost", "qwen_q8p", "qwen_i8x", "phantom"])
    }

    func testASavedRecipeMenuItemCarriesItsLabel() {
        guard #available(macOS 14.4, *) else { return }
        let menu = NSHostingMenu(rootView: RecipeMenuItem(entry: entry("qwen_q8p"), label: "On DT+") {})
        menu.update()
        XCTAssertEqual(menu.items.first?.title, "qwen_q8p")
        XCTAssertEqual(menu.items.first?.subtitle, "On DT+")
    }

    // MARK: Notices

    func testADTPlusModelIsAlwaysStatedAsACondition() {
        let long = ModelAvailability.unlistedWarning(for: ["qwen_q8p.ckpt"], outputs: "these renders", dtPlus: cloud)
        XCTAssertTrue(long.contains("DT+ has it, if Bridge Mode is on"))
        XCTAssertTrue(long.contains("If it's off, Draw Things renders with a different model"))
        XCTAssertTrue(ModelAvailability.shortNotice(for: "qwen_q8p.ckpt", dtPlus: cloud).contains("if Bridge Mode is on"))
    }

    func testAModelInNeitherPlaceDoesNotBlameBridgeMode() {
        let long = ModelAvailability.unlistedWarning(for: ["ghost.ckpt"], outputs: "these renders", dtPlus: cloud)
        XCTAssertTrue(long.contains("isn't on this server or on DT+"))
        XCTAssertFalse(long.contains("Bridge Mode"))
        XCTAssertTrue(ModelAvailability.shortNotice(for: "ghost.ckpt", dtPlus: []).contains("couldn\u{2019}t be checked"))
    }

    func testAMixedRunSaysBoth() {
        let models = ["ghost.ckpt", "qwen_q8p.ckpt"]
        let long = ModelAvailability.unlistedWarning(for: models, outputs: "these renders", dtPlus: cloud)
        XCTAssertTrue(long.contains("“ghost.ckpt” isn't on this server or on DT+"))
        XCTAssertTrue(long.contains("“qwen_q8p.ckpt” isn't on this server. DT+ has it"))
        XCTAssertFalse(ModelAvailability.onlyNeedsBridge(models, dtPlus: cloud))
        XCTAssertFalse(ModelAvailability.onlyNeedsBridge([], dtPlus: cloud))
    }

    // MARK: Ledger

    private let asked = RenderAsked(
        model: "qwen_q8p.ckpt", width: 1024, height: 1024, steps: 8, numFrames: 1, isVideo: false,
        batchSize: 1, batchCount: 1, hiresFix: false, hasSource: false, hasMask: false, seed: 1, loraCount: 0)

    private func verdict(_ count: Int, onDTPlus: Bool?) -> RenderVerdict {
        RenderVerdict.evaluate(asked: asked, outcome: .images(count: count, width: 1024, height: 1024),
                               modelListed: false, onDTPlus: onDTPlus)
    }

    func testADTPlusRenderIsNotFlaggedButItsOKIsConditional() {
        let v = verdict(1, onDTPlus: true)
        XCTAssertEqual(v.status, .ok)
        XCTAssertEqual(v.summary, "ok if via DT+")
        XCTAssertTrue(v.notes.contains { $0.contains("if Bridge Mode was on") })
    }

    func testExtraImagesStillSuggestASubstitutionForADTPlusModel() {
        XCTAssertEqual(verdict(9, onDTPlus: true).flags.map(\.kind), [.likelySubstituted, .extraImages])
    }

    func testAModelInNeitherPlaceIsFlagged() {
        let v = verdict(1, onDTPlus: false)
        XCTAssertEqual(v.flags.map(\.kind), [.modelUnlisted])
        XCTAssertTrue(v.flags[0].text.contains("or on DT+"))
        XCTAssertEqual(verdict(1, onDTPlus: nil).flags.map(\.kind), [.modelUnlisted])
    }
}
