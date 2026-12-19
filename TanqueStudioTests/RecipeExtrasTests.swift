import XCTest
@testable import Tanque_Studio

/// Extras in the recipe: when they count, how they read, and that every way a config
/// arrives or leaves — a preset, a clipboard, a saved recipe, a custom_configs.json —
/// carries them.
@MainActor
final class RecipeExtrasTests: XCTestCase {

    private func state(model: String = "anima_preview_3_f16.ckpt",
                       _ extras: [String: DTConfigValue] = [:]) -> RecipeState {
        var config = DrawThingsGenerationConfig(model: model)
        config.extras = extras
        return RecipeState(config: config, randomizeSeed: true)
    }

    private func extraIDs(_ items: [RecipeItem]) -> Set<String> {
        Set(items.map(\.id).filter { $0.hasPrefix("extra.") })
    }

    // MARK: — When an extra counts

    func testAPresetsExtraShowsAgainstAConfigThatDoesntSetIt() throws {
        let current = state(), baseline = state(["clipSkip": .int(2)])
        let item = try XCTUnwrap(RecipeDiff.differences(current, from: baseline).first { $0.id == "extra.clipSkip" })
        XCTAssertEqual(item.chip(current), "CLIP Skip 1", "what will be sent: Draw Things' default")
        XCTAssertEqual(item.value(baseline), "2")
    }

    func testAMatchingExtraIsAtRecommended() {
        let current = state(["clipSkip": .int(2)]), baseline = state(["clipSkip": .int(2)])
        XCTAssertTrue(extraIDs(RecipeDiff.differences(current, from: baseline)).isEmpty)
        XCTAssertEqual(extraIDs(RecipeDiff.matching(current, to: baseline)), ["extra.clipSkip"])
    }

    func testExtrasNeitherSideSetsStayOut() {
        XCTAssertTrue(extraIDs(RecipeDiff.differences(state(), from: state())).isEmpty)
        XCTAssertTrue(extraIDs(RecipeDiff.matching(state(), to: state())).isEmpty,
                      "41 settings at Draw Things' defaults would bury the rest")
    }

    func testAPresetsExtraWithItsParentOffIsNoDifference() {
        // Anima's preset carries a TeaCache threshold with TeaCache off.
        let baseline = state(["clipSkip": .int(2), "teaCacheThreshold": .double(0.3)])
        let ids = extraIDs(RecipeDiff.differences(state(), from: baseline))
        XCTAssertEqual(ids, ["extra.clipSkip"])
        XCTAssertFalse(extraIDs(RecipeDiff.matching(state(), to: baseline)).contains("extra.teaCacheThreshold"))
    }

    func testAnExtraTheConfigSetsShowsEvenWhenNotInEffect() {
        // Added with "+ Parameter" while TeaCache is off: still there to edit or remove.
        let current = state(["teaCacheThreshold": .double(0.2)])
        XCTAssertEqual(extraIDs(RecipeDiff.differences(current, from: state())), ["extra.teaCacheThreshold"])
        XCTAssertFalse(current.config.extraTakesEffect("teaCacheThreshold"))
        XCTAssertTrue(state(["teaCache": .bool(true)]).config.extraTakesEffect("teaCacheThreshold"))
    }

    func testCfgZeroInitStepsFollowsCfgZeroStar() {
        XCTAssertFalse(state(model: "sd_xl_base_1.0_f16.ckpt").config.extraTakesEffect("cfgZeroInitSteps"))
        XCTAssertTrue(state(model: "z_image_turbo_1.0_q6p.ckpt").config.extraTakesEffect("cfgZeroInitSteps"))
    }

    func testT5LeftUnsetIsTanquesCall() throws {
        let item = try XCTUnwrap(RecipeCatalog.item(id: "extra.t5TextEncoder"))
        XCTAssertTrue(item.isAuto(state()))
        XCTAssertFalse(item.isAuto(state(["t5TextEncoder": .bool(false)])))
        XCTAssertEqual(item.value(state(model: "flux_1_dev_q8p.ckpt")), "on")
    }

    func testTheLoadDiffListsExtrasThatChangeSomething() {
        let rows = RecipeDiff.changes(from: state(),
                                      to: state(["clipSkip": .int(2), "teaCacheThreshold": .double(0.3)]))
        XCTAssertEqual(rows.filter { $0.id.hasPrefix("extra.") },
                       [RecipeDiffRow(id: "extra.clipSkip", label: "CLIP Skip", old: "1", new: "2")])
    }

    func testResetCopiesOrClearsAnExtra() throws {
        let item = try XCTUnwrap(RecipeCatalog.item(id: "extra.clipSkip"))
        var target = state(["clipSkip": .int(4)])
        item.copy(state(["clipSkip": .int(2)]), &target)
        XCTAssertEqual(target.config.extras["clipSkip"], .int(2))
        item.copy(state(), &target)
        XCTAssertNil(target.config.extras["clipSkip"], "the recommendation sets nothing, so neither does Reset")
    }

    func testEveryExtraHasAnItemAndAnEditor() {
        XCTAssertEqual(RecipeCatalog.extraItems.count, 41)
        XCTAssertEqual(Set(RecipeCatalog.allItems.map(\.id)).count, RecipeCatalog.allItems.count, "ids are unique")
        for item in RecipeCatalog.extraItems {
            XCTAssertNil(item.section, "\(item.id) has no drawer section to open")
            XCTAssertNotNil(item.editor, "\(item.id) has no quick editor")
        }
    }

    func testEditorsWriteExtrasOfTheRightKind() throws {
        var config = DrawThingsGenerationConfig()
        guard case .stepper(_, let setSkip, _, _) = try XCTUnwrap(RecipeCatalog.item(id: "extra.clipSkip")?.editor),
              case .stepper(_, let setThreshold, _, _) = try XCTUnwrap(RecipeCatalog.item(id: "extra.teaCacheThreshold")?.editor),
              case .toggle(let getTea, let setTea) = try XCTUnwrap(RecipeCatalog.item(id: "extra.teaCache")?.editor),
              case .choice(let options, _, let setCodec) = try XCTUnwrap(RecipeCatalog.item(id: "extra.compressionArtifacts")?.editor),
              case .text(let suggestions, _, let setUpscaler) = try XCTUnwrap(RecipeCatalog.item(id: "extra.upscaler")?.editor)
        else { return XCTFail("an extra has the wrong kind of editor") }
        setSkip(&config, 3.0)
        setThreshold(&config, 0.25)
        XCTAssertFalse(getTea(config))
        setTea(&config, true)
        setCodec(&config, "h265")
        setUpscaler(&config, "remacri_4x_f16.ckpt")
        XCTAssertEqual(config.extras, ["clipSkip": .int(3), "teaCacheThreshold": .double(0.25), "teaCache": .bool(true),
                                       "compressionArtifacts": .string("h265"), "upscaler": .string("remacri_4x_f16.ckpt")])
        XCTAssertEqual(options, ["disabled", "h264", "h265", "jpeg"])
        XCTAssertTrue(suggestions.contains("4x_ultrasharp_f16.ckpt"))
    }

    // MARK: — Every way in and out carries them

    func testTheBundledAnimaPresetBaselineCarriesItsExtras() {
        let baseline = RecipeBaselineResolver.resolve(for: state())
        XCTAssertEqual(baseline.preset?.name, "Anima Preview 3")
        XCTAssertEqual(baseline.state.config.extras["clipSkip"], .int(2))
        XCTAssertEqual(extraIDs(RecipeDiff.differences(state(), from: baseline.state)), ["extra.clipSkip"],
                       "picking Anima without its preset shows CLIP Skip 1, and nothing TeaCache-shaped")
    }

    func testTheClipboardRoundTrips() throws {
        var config = DrawThingsGenerationConfig(model: "flux_1_dev_q8p.ckpt")
        config.extras = ["clipSkip": .int(2), "guidanceEmbed": .double(4.5), "teaCache": .bool(true)]
        let json = try XCTUnwrap(DTConfigExporter.encodeDTClipboard(config: config))
        var pasted = DrawThingsGenerationConfig()
        XCTAssertTrue(DTConfigExporter.mergeDTClipboard(json, into: &pasted))
        XCTAssertEqual(pasted.extras, config.extras)
    }

    func testAPasteAtDefaultsClearsThoseExtras() throws {
        var config = DrawThingsGenerationConfig()
        config.extras = ["clipSkip": .int(2), "sharpness": .double(5)]
        XCTAssertTrue(DTConfigExporter.mergeDTClipboard(#"{"clipSkip":1,"steps":20}"#, into: &config))
        XCTAssertEqual(config.extras, ["sharpness": .double(5)])
    }

    func testASavedRecipeRoundTrips() throws {
        let saved = state(["clipSkip": .int(2), "upscaler": .string("remacri_4x_f16.ckpt")])
        let json = try XCTUnwrap(RecipeLibrary.recipeJSON(for: saved))
        let loaded = try XCTUnwrap(RecipeLibrary.proposal(fromJSON: json, current: state()))
        XCTAssertEqual(loaded.config.extras, saved.config.extras)
    }

    /// Render Queue, Story Studio and the render ledger rebuild a saved recipe through
    /// `StoryFlowEngine.mergeDict`, so its extras have to survive that too.
    func testASavedRecipeKeepsItsExtrasInRenderQueueAndStoryStudio() throws {
        let saved = state(["clipSkip": .int(2), "upscaler": .string("remacri_4x_f16.ckpt")])
        let json = try XCTUnwrap(RecipeLibrary.recipeJSON(for: saved))
        let dict = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])

        var config = DrawThingsGenerationConfig()
        config.extras = ["sharpness": .double(5)]
        StoryFlowEngine.mergeDict(dict, into: &config)
        XCTAssertEqual(config.extras["clipSkip"], .int(2))
        XCTAssertEqual(config.extras["upscaler"], .string("remacri_4x_f16.ckpt"))
        XCTAssertEqual(config.extras["sharpness"], .double(5), "a key the recipe doesn't carry is left alone")

        StoryFlowEngine.mergeDict(["clipSkip": 1], into: &config)
        XCTAssertNil(config.extras["clipSkip"], "a key at Draw Things' default is cleared")
    }

    func testACustomConfigsFileCarriesExtras() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("RecipeExtrasTests-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let file = #"[{"name":"Mine","configuration":{"model":"anima_preview_3_f16.ckpt","steps":30,"clipSkip":2,"teaCache":true,"teaCacheThreshold":0.2,"sharpness":0}}]"#
        try Data(file.utf8).write(to: url)
        let dtConfig = try XCTUnwrap(DTConfigImporter.load(from: url).first)
        let expected: [String: DTConfigValue] = ["clipSkip": .int(2), "teaCache": .bool(true), "teaCacheThreshold": .double(0.2)]
        XCTAssertEqual(dtConfig.extras, expected)
        var current = DrawThingsGenerationConfig()
        current.extras = ["sharpness": .double(9)]
        XCTAssertEqual(DrawThingsGenerationConfig.projecting(dtConfig: dtConfig, keepingCanvasFrom: current).config.extras,
                       expected, "a picked config replaces the panel's extras, like its other settings")
    }
}
