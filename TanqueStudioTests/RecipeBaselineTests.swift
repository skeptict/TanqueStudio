import XCTest
@testable import Tanque_Studio

/// The recipe's baseline: Draw Things' own "recommended settings" for a model, matched
/// the way DT's CLI matches them (`RecommendedSettingsResolver`, DrawThingsCLI.swift).
///
/// The matcher is tested on small synthetic preset lists, so a change to the bundled
/// snapshot can't mask a matching bug. Two tests read the real lists, because "Krea 2
/// resolves to something" is the case the whole baseline exists for.
@MainActor
final class RecipeBaselineTests: XCTestCase {

    private func preset(_ name: String, _ model: String, loras: [String] = [],
                        origin: RecipePreset.Origin = .drawThings,
                        extra: [String: Any] = [:]) -> RecipePreset {
        var configuration: [String: Any] = [
            "model": model,
            "loras": loras.map { ["file": $0, "weight": 1.0] },
        ]
        configuration.merge(extra) { $1 }
        return RecipePreset(name: name, origin: origin, configuration: configuration)
    }

    private func state(model: String, loras: [String] = []) -> RecipeState {
        var config = DrawThingsGenerationConfig(model: model)
        config.loras = loras.map { .init(file: $0, weight: 1.0, mode: "all") }
        return RecipeState(config: config, randomizeSeed: true)
    }

    // MARK: — Prefix (DT's `prefix(for:)`)

    func testPrefixStripsTrailingQuantizationTokens() {
        XCTAssertEqual(RecipeBaselineResolver.prefix(for: "krea_2_turbo_i8x.ckpt"), "krea_2_turbo")
        XCTAssertEqual(RecipeBaselineResolver.prefix(for: "krea_2_turbo_q6p.ckpt"), "krea_2_turbo")
        XCTAssertEqual(RecipeBaselineResolver.prefix(for: "sd_xl_base_1.0_f16.ckpt"), "sd_xl_base_1.0")
        XCTAssertEqual(RecipeBaselineResolver.prefix(for: "kwai_kolors_1.0_q6p_q8p.ckpt"), "kwai_kolors_1.0",
                       "stacked tokens all go, as DT's loop strips them")
    }

    func testPrefixKeepsTokensThatAreNotAtTheEnd() {
        // `svd` is a quantization token only at the end; SVD's own name starts with it.
        XCTAssertEqual(RecipeBaselineResolver.prefix(for: "svd_i2v_1.1_q8p.ckpt"), "svd_i2v_1.1")
        XCTAssertEqual(RecipeBaselineResolver.prefix(for: "flux_1_dev_svd.ckpt"), "flux_1_dev")
    }

    // MARK: — Matching

    func testExactFileBeatsSamePrefix() {
        let presets = [preset("Prefix match", "krea_2_turbo_q6p.ckpt"),
                       preset("Exact match", "krea_2_turbo_i8x.ckpt")]
        let hit = RecipeBaselineResolver.match(model: "krea_2_turbo_i8x.ckpt", loras: [], in: presets)
        XCTAssertEqual(hit?.name, "Exact match")
    }

    func testSamePrefixMatchesAnotherQuantization() {
        let presets = [preset("Krea 2 Turbo q6p", "krea_2_turbo_q6p.ckpt")]
        let hit = RecipeBaselineResolver.match(model: "krea_2_turbo_i8x.ckpt", loras: [], in: presets)
        XCTAssertEqual(hit?.name, "Krea 2 Turbo q6p")
    }

    func testAPresetPrefixThatStartsTheModelsMatchesLast() {
        let presets = [preset("FLUX.1 dev", "flux_1_dev_q8p.ckpt")]
        let hit = RecipeBaselineResolver.match(model: "flux_1_dev_custom_merge_q8p.ckpt", loras: [], in: presets)
        XCTAssertEqual(hit?.name, "FLUX.1 dev")
        // …but only at a token boundary: `flux_1` must not claim `flux_10_…`.
        XCTAssertNil(RecipeBaselineResolver.match(
            model: "flux_10_custom.ckpt", loras: [], in: [preset("FLUX 1", "flux_1.ckpt")]))
    }

    func testNoModelMeansNoMatch() {
        XCTAssertNil(RecipeBaselineResolver.match(model: "", loras: [], in: [preset("Any", "x.ckpt")]))
    }

    func testAPresetCarryingTheLoRAsInUseWins() {
        let presets = [preset("Plain", "sdxl_q8p.ckpt"),
                       preset("With LoRA", "sdxl_q8p.ckpt", loras: ["lightning.ckpt"])]
        XCTAssertEqual(RecipeBaselineResolver.match(model: "sdxl_q8p.ckpt", loras: ["lightning.ckpt"],
                                                    in: presets)?.name, "With LoRA")
        XCTAssertEqual(RecipeBaselineResolver.match(model: "sdxl_q8p.ckpt", loras: [], in: presets)?.name,
                       "Plain", "without LoRAs the first match wins, as DT's does")
        XCTAssertEqual(RecipeBaselineResolver.match(model: "sdxl_q8p.ckpt", loras: ["other.ckpt"],
                                                    in: presets)?.name,
                       "Plain", "no preset carries the LoRA, so it falls back to the first match")
    }

    func testTheFirstListedPresetWinsATie() {
        // Draw Things' presets are listed before Tanque's, so DT's is the authority.
        let presets = [preset("DT's", "model_q8p.ckpt"),
                       preset("Tanque's", "model_q8p.ckpt", origin: .tanque)]
        XCTAssertEqual(RecipeBaselineResolver.match(model: "model_q8p.ckpt", loras: [], in: presets)?.name, "DT's")
    }

    // MARK: — Resolving

    func testNoMatchFallsBackToDrawThingsDefaults() {
        let baseline = RecipeBaselineResolver.resolve(for: state(model: "unknown_model.ckpt"), presets: [])
        XCTAssertNil(baseline.preset)
        XCTAssertEqual(baseline.label, "vs Draw Things defaults")
        let config = baseline.state.config
        XCTAssertEqual(config.steps, 20)
        XCTAssertEqual(config.guidanceScale, 4.5)
        XCTAssertEqual(config.sampler, "UniPC AYS")
        XCTAssertEqual(config.seedMode, "Scale Alike")
        XCTAssertEqual(config.refinerStart, 0.85)
        XCTAssertEqual(config.maskBlur, 1.5)
        XCTAssertTrue(baseline.state.randomizeSeed, "Draw Things' defaults never fix a seed")
        XCTAssertEqual(config.model, "unknown_model.ckpt", "the model stays the one in use")
    }

    func testAMatchOverlaysThePresetAndKeepsTheRequestedModel() {
        let presets = [preset("Krea", "krea_2_turbo_q6p.ckpt",
                              extra: ["steps": 8, "guidanceScale": 1.0, "sampler": 10, "seed": -1])]
        let baseline = RecipeBaselineResolver.resolve(for: state(model: "krea_2_turbo_i8x.ckpt"), presets: presets)
        XCTAssertEqual(baseline.preset?.name, "Krea")
        XCTAssertEqual(baseline.label, "vs Krea")
        XCTAssertEqual(baseline.state.config.steps, 8)
        XCTAssertEqual(baseline.state.config.guidanceScale, 1.0)
        XCTAssertEqual(baseline.state.config.sampler, "Euler A Trailing", "sampler 10 on the wire")
        XCTAssertEqual(baseline.state.config.model, "krea_2_turbo_i8x.ckpt",
                       "a prefix match recommends settings, not a different file")
        XCTAssertTrue(baseline.state.randomizeSeed)
    }

    func testAPresetSizeIsPartOfTheRecommendation() {
        let presets = [preset("Wide", "m.ckpt", extra: ["width": 1024, "height": 768])]
        var current = state(model: "m.ckpt")
        current.config.width = 512
        current.config.height = 512
        let config = RecipeBaselineResolver.resolve(for: current, presets: presets).state.config
        XCTAssertEqual(config.width, 1024)
        XCTAssertEqual(config.height, 768)
        // A preset without a size leaves the current one, so it never shows as a difference.
        let unsized = RecipeBaselineResolver.resolve(for: current, presets: [preset("Unsized", "m.ckpt")])
        XCTAssertEqual(unsized.state.config.width, 512)
    }

    // MARK: — The real lists

    func testKrea2TurboResolvesToTanquesBuiltIn() {
        // The bundled Draw Things snapshot predates Krea 2; Tanque's built-in covers it.
        let baseline = RecipeBaselineResolver.resolve(for: state(model: "krea_2_turbo_i8x.ckpt"))
        XCTAssertEqual(baseline.preset?.name, "Krea 2 Turbo q6p")
        XCTAssertEqual(baseline.preset?.origin, .tanque)
        XCTAssertEqual(baseline.state.config.steps, 8)
        XCTAssertEqual(baseline.state.config.sampler, "Euler A Trailing")
    }

    func testTheBundledDrawThingsPresetsLoad() {
        let drawThings = RecipeBaselineResolver.presets.filter { $0.origin == .drawThings }
        XCTAssertGreaterThanOrEqual(drawThings.count, 40, "community_models_configs.json ships 49")
        XCTAssertEqual(RecipeBaselineResolver.presets.filter { $0.origin == .tanque }.count,
                       StoryFlowStorage.builtInConfigSpecs.count)
        XCTAssertEqual(RecipeBaselineResolver.presets.first?.origin, .drawThings,
                       "Draw Things' presets are listed first")
    }
}
