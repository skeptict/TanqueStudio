import XCTest
@testable import Tanque_Studio

/// Generate's config lists, as offered by the "Use a saved config…" menu in the
/// Render Queue and Story Studio. What matters is that a config picked there
/// reaches a render intact. Nothing here writes to `.standard` or touches
/// `AppSettings.shared`.
@MainActor
final class SharedConfigMenuTests: XCTestCase {

    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        suiteName = "SharedConfigMenuTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func merged(_ json: String) throws -> DrawThingsGenerationConfig {
        let object = try JSONSerialization.jsonObject(with: Data(json.utf8))
        let dict = try XCTUnwrap(object as? [String: Any])
        var config = DrawThingsGenerationConfig()
        StoryFlowEngine.mergeDict(dict, into: &config)
        return config
    }

    // MARK: - Current Generate settings

    func testNothingWhenGenerateHasSavedNothing() {
        XCTAssertNil(DTConfigImporter.currentGenerateJSON(store: GenerateConfigStore(defaults: defaults)))
    }

    func testCurrentGenerateSettingsSurviveTheTripIntoARender() throws {
        var config = DrawThingsGenerationConfig(width: 1344, height: 768, steps: 20, guidanceScale: 3.5,
                                                seed: 4242, sampler: "Euler A Trailing", model: "flux_2_vae_f16.ckpt")
        config.loras = [.init(file: "style_lora_f16.ckpt", weight: 0.7)]
        let store = GenerateConfigStore(defaults: defaults)
        store.save(config)

        let json = try XCTUnwrap(DTConfigImporter.currentGenerateJSON(store: store))
        let back = try merged(json)
        XCTAssertEqual(back.model, "flux_2_vae_f16.ckpt")
        XCTAssertEqual(back.width, 1344)
        XCTAssertEqual(back.height, 768)
        XCTAssertEqual(back.steps, 20)
        XCTAssertEqual(back.sampler, "Euler A Trailing")
        XCTAssertEqual(back.seed, 4242)
        XCTAssertEqual(back.loras.map(\.file), ["style_lora_f16.ckpt"])
        XCTAssertTrue(json.contains("\n"), "indented for the Base Config editor")
    }

    // MARK: - Draw Things configs

    func testRawConfigsKeepTheWholeConfigurationIncludingSize() throws {
        let file = """
        [
          {"name": "Wide Flux", "configuration": {"model": "flux.ckpt", "width": 1536, "height": 640,
                                                  "steps": 8, "sampler": 0, "tiledDecoding": true}},
          {"name": "", "configuration": {"model": "skipped.ckpt"}},
          {"name": "No configuration"}
        ]
        """
        let configs = DTConfigImporter.rawConfigs(fromJSONData: Data(file.utf8))
        XCTAssertEqual(configs.map(\.name), ["Wide Flux"])
        let back = try merged(configs[0].json)
        XCTAssertEqual(back.model, "flux.ckpt")
        XCTAssertEqual(back.width, 1536)
        XCTAssertEqual(back.height, 640)
        XCTAssertEqual(back.steps, 8)
        XCTAssertTrue(configs[0].json.contains("tiledDecoding"), "fields Generate doesn't model are kept")
    }

    func testNotAnArrayGivesNothing() {
        XCTAssertTrue(DTConfigImporter.rawConfigs(fromJSONData: Data("{}".utf8)).isEmpty)
        XCTAssertTrue(DTConfigImporter.rawConfigs(fromJSONData: Data("not json".utf8)).isEmpty)
    }

    func testBundledPresetsAllLoadWithAModel() throws {
        let presets = DTConfigImporter.builtInRaw
        XCTAssertGreaterThan(presets.count, 10)
        for preset in presets {
            XCTAssertFalse(try merged(preset.json).model.isEmpty, preset.name)
        }
    }
}
