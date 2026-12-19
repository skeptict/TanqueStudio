import XCTest
@testable import Tanque_Studio

/// Loads as pure projections, and saved recipes as round trips.
///
/// The load diff's promise is that it shows exactly what Replace does, because both run
/// the same projection. These tests pin the projections; `GenerateViewModel.applyDTConfig`
/// isn't called here because it writes Randomize to `AppSettings`, which tests never touch.
///
/// Nothing here writes to StoryFlow's real WorkflowVariables folder: recipes are built
/// with the pure `makeVariable`, and Choose Config… entries are parsed from a temp file.
@MainActor
final class RecipeLoadTests: XCTestCase {

    private var tempFiles: [URL] = []

    override func tearDown() {
        for url in tempFiles { try? FileManager.default.removeItem(at: url) }
        tempFiles = []
        super.tearDown()
    }

    /// A `DTCustomConfig` parsed the way Choose Config… parses one.
    private func dtConfig(_ configuration: [String: Any], name: String = "Test") throws -> DTCustomConfig {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("recipe-load-\(UUID().uuidString).json")
        tempFiles.append(url)
        let data = try JSONSerialization.data(withJSONObject: [["name": name, "configuration": configuration]])
        try data.write(to: url)
        return try XCTUnwrap(DTConfigImporter.load(from: url).first)
    }

    private var busyConfig: DrawThingsGenerationConfig {
        var c = DrawThingsGenerationConfig(width: 896, height: 1152, model: "krea_2_turbo_q6p.ckpt")
        c.steps = 30
        c.loras = [.init(file: "krea_style.safetensors", weight: 0.8, mode: "all")]
        c.hiresFix = true
        c.refinerModel = "refiner.ckpt"
        return c
    }

    // MARK: — Choose Config… (`projecting(dtConfig:)`)

    func testChooseConfigIsARefreshThatKeepsCanvasAndModel() throws {
        let config = try dtConfig(["steps": 8, "sampler": 10, "guidanceScale": 1.0])
        let (projected, needsRandomSeed) = DrawThingsGenerationConfig.projecting(
            dtConfig: config, keepingCanvasFrom: busyConfig)

        XCTAssertEqual(projected.width, 896, "canvas size survives")
        XCTAssertEqual(projected.height, 1152)
        XCTAssertEqual(projected.model, "krea_2_turbo_q6p.ckpt", "no model in the config, so it survives")
        XCTAssertEqual(projected.steps, 8)
        XCTAssertEqual(projected.sampler, "Euler A Trailing")
        XCTAssertTrue(projected.loras.isEmpty, "a refresh: the previous LoRA must not ride along")
        XCTAssertFalse(projected.hiresFix)
        XCTAssertEqual(projected.refinerModel, "")
        XCTAssertTrue(needsRandomSeed, "no seed in the config")
    }

    func testChooseConfigWithASeedLocksIt() throws {
        let fixed = try dtConfig(["seed": 77812])
        let result = DrawThingsGenerationConfig.projecting(dtConfig: fixed, keepingCanvasFrom: busyConfig)
        XCTAssertEqual(result.config.seed, 77812)
        XCTAssertFalse(result.needsRandomSeed)

        let sentinel = try dtConfig(["seed": -1])
        XCTAssertTrue(DrawThingsGenerationConfig.projecting(dtConfig: sentinel, keepingCanvasFrom: busyConfig)
            .needsRandomSeed, "-1 is Draw Things' randomize sentinel")
    }

    func testChooseConfigReplacesTheModelAndLoRAsItCarries() throws {
        let config = try dtConfig(["model": "flux_2_klein_4b_q8p.ckpt",
                                   "loras": [["file": "detail.ckpt", "weight": 0.4]]])
        let projected = DrawThingsGenerationConfig.projecting(dtConfig: config, keepingCanvasFrom: busyConfig).config
        XCTAssertEqual(projected.model, "flux_2_klein_4b_q8p.ckpt")
        XCTAssertEqual(projected.loras.map(\.file), ["detail.ckpt"])
        XCTAssertEqual(projected.loras.first?.weight, 0.4)
    }

    // MARK: — Saved recipes (`projecting(dtJSON:)`)

    func testARecipeAppliesItsSize() {
        let (projected, _) = DrawThingsGenerationConfig.projecting(
            dtJSON: ["width": 1024, "height": 768, "steps": 8], keepingCanvasFrom: busyConfig)
        XCTAssertEqual(projected.width, 1024)
        XCTAssertEqual(projected.height, 768)
        XCTAssertTrue(projected.loras.isEmpty, "the same refresh as Choose Config…")
    }

    func testARecipeReadsBothSamplerSpellings() {
        // Built-ins are Draw Things-shaped (integers); older saved configs are Tanque's
        // own Codable JSON (names). StoryFlow reads both, so the drawer must too.
        let dt = DrawThingsGenerationConfig.projecting(
            dtJSON: ["sampler": 17, "seedMode": 0], keepingCanvasFrom: busyConfig).config
        XCTAssertEqual(dt.sampler, "UniPC Trailing")
        XCTAssertEqual(dt.seedMode, "Legacy")

        let named = DrawThingsGenerationConfig.projecting(
            dtJSON: ["sampler": "TCD Trailing", "seedMode": "Nvidia GPU Compatible"], keepingCanvasFrom: busyConfig).config
        XCTAssertEqual(named.sampler, "TCD Trailing")
        XCTAssertEqual(named.seedMode, "Nvidia GPU Compatible")
    }

    func testARecipeInADrawThingsWrapperIsUnwrapped() {
        let wrapped: [String: Any] = ["name": "Mine", "configuration": ["steps": 12]]
        XCTAssertEqual(DrawThingsGenerationConfig.projecting(dtJSON: wrapped, keepingCanvasFrom: busyConfig)
            .config.steps, 12)
    }

    func testEveryBuiltInRecipeLoads() throws {
        let current = RecipeState(config: busyConfig, randomizeSeed: true)
        for spec in StoryFlowStorage.builtInConfigSpecs {
            let proposal = try XCTUnwrap(RecipeLibrary.proposal(fromJSON: spec.json, current: current),
                                         "\(spec.name) didn't parse")
            let specModel = RecipeLibrary.dictionary(fromJSON: spec.json)?["model"] as? String
            XCTAssertEqual(proposal.config.model, specModel, "\(spec.name) loads its own model")
        }
    }

    func testTheClipboardStillIgnoresXLSizes() {
        // Draw Things copies its SDXL sizes with every config; paste never applied them,
        // and the shared merge keeps it that way.
        var config = DrawThingsGenerationConfig()
        DTConfigExporter.mergeDTClipboard(#"{"originalImageWidth":2048,"originalImageHeight":2048,"steps":9}"#,
                                          into: &config)
        XCTAssertEqual(config.steps, 9)
        XCTAssertEqual(config.originalImageWidth, 0)
    }

    // MARK: — Saving

    func testARecipeRoundTripsThroughItsJSON() throws {
        var c = DrawThingsGenerationConfig(width: 832, height: 1216, model: "sd_xl_base_1.0_f16.ckpt")
        c.steps = 28; c.guidanceScale = 6.5; c.sampler = "TCD"; c.stochasticSamplingGamma = 0.45
        c.seedMode = "Legacy"; c.shift = 2.5; c.resolutionDependentShift = false; c.cfgZeroStar = true
        c.loras = [.init(file: "a.ckpt", weight: 0.6, mode: "all")]
        c.refinerModel = "sd_xl_refiner_1.0_f16.ckpt"; c.refinerStart = 0.75
        c.hiresFix = true; c.hiresFixWidth = 640; c.hiresFixHeight = 640; c.hiresFixStrength = 0.5
        c.tiledDiffusion = true; c.diffusionTileWidth = 768; c.diffusionTileHeight = 768; c.diffusionTileOverlap = 64
        c.originalImageWidth = 2048; c.originalImageHeight = 2048
        c.strength = 0.8; c.maskBlur = 3; c.maskBlurOutset = 4; c.preserveOriginalAfterInpaint = false
        c.seed = 4242
        let saved = RecipeState(config: c, randomizeSeed: false)

        let json = try XCTUnwrap(RecipeLibrary.recipeJSON(for: saved))
        let loaded = try XCTUnwrap(RecipeLibrary.proposal(
            fromJSON: json, current: RecipeState(config: busyConfig, randomizeSeed: true)))

        XCTAssertEqual(RecipeDiff.changes(from: saved, to: loaded), [],
                       "loading a saved recipe must give back what was saved")
    }

    func testARecipeSavedWithRandomizeDoesNotPinTheLastSeed() throws {
        var c = DrawThingsGenerationConfig(model: "m.ckpt")
        c.seed = 99   // whatever was rolled last
        let json = try XCTUnwrap(RecipeLibrary.recipeJSON(for: RecipeState(config: c, randomizeSeed: true)))
        XCTAssertNil(RecipeLibrary.dictionary(fromJSON: json)?["seed"])
        let loaded = try XCTUnwrap(RecipeLibrary.proposal(
            fromJSON: json, current: RecipeState(config: c, randomizeSeed: false)))
        XCTAssertTrue(loaded.randomizeSeed)
    }

    func testAutoCFGZeroStarStaysAuto() throws {
        let json = try XCTUnwrap(RecipeLibrary.recipeJSON(
            for: RecipeState(config: DrawThingsGenerationConfig(model: "m.ckpt"), randomizeSeed: true)))
        XCTAssertNil(RecipeLibrary.dictionary(fromJSON: json)?["cfgZeroStar"], "not written as off")
    }

    func testMakeVariableRecordsProvenanceInNotes() throws {
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-18T12:00:00Z"))
        let variable = try XCTUnwrap(RecipeLibrary.makeVariable(
            name: "Harbor", state: RecipeState(config: busyConfig, randomizeSeed: true),
            provenance: "From Draw Things preset \u{201C}FLUX.2\u{201D}", date: date))
        XCTAssertEqual(variable.type, .config)
        XCTAssertFalse(variable.isBuiltIn)
        XCTAssertEqual(variable.name, "Harbor")
        XCTAssertEqual(variable.notes, "From Draw Things preset \u{201C}FLUX.2\u{201D} \u{00B7} 18 Dec 2026")
        XCTAssertNotNil(variable.configJSON)
    }

    func testProvenanceStopsClaimingASourceOnceEdited() {
        let loadedState = RecipeState(config: busyConfig, randomizeSeed: true)
        let record = RecipeSession.LoadRecord(provenance: "From recipe \u{201C}Harbor\u{201D}", state: loadedState)
        XCTAssertEqual(RecipeLibrary.provenance(current: loadedState, lastLoad: record),
                       "From recipe \u{201C}Harbor\u{201D}")

        var edited = loadedState
        edited.config.steps = 12
        XCTAssertEqual(RecipeLibrary.provenance(current: edited, lastLoad: record), "Saved in Generate")
        XCTAssertEqual(RecipeLibrary.provenance(current: loadedState, lastLoad: nil), "Saved in Generate")
    }

    func testDeletingTheLoadedRecipeDropsItsName() {
        let state = RecipeState(config: busyConfig, randomizeSeed: true)
        let harbor = RecipeSession.LoadRecord(provenance: "From recipe \u{201C}Harbor\u{201D}", state: state)

        let after = RecipeSession.record(harbor, afterDeleting: "From recipe \u{201C}Harbor\u{201D}")
        XCTAssertEqual(after?.provenance, RecipeSession.deletedRecipeProvenance)
        XCTAssertEqual(after.map { RecipeDiff.changes(from: $0.state, to: state).isEmpty }, true,
                       "the settings it compares against are kept")

        XCTAssertEqual(RecipeSession.record(harbor, afterDeleting: "From recipe \u{201C}Dock\u{201D}")?.provenance,
                       "From recipe \u{201C}Harbor\u{201D}", "deleting another recipe changes nothing")
        XCTAssertNil(RecipeSession.record(nil, afterDeleting: "From recipe \u{201C}Harbor\u{201D}"))
    }

    func testDiffValuesWrapAtUnderscoresOnly() {
        let shown = LoadDiffView.breakable("krea2_textfusion_lora_f16 \u{00D7}1.00")
        XCTAssertEqual(shown.replacingOccurrences(of: "\u{200B}", with: ""), "krea2_textfusion_lora_f16 \u{00D7}1.00")
        XCTAssertEqual(shown.components(separatedBy: "_\u{200B}").count, 4)
        XCTAssertEqual(LoadDiffView.breakable("1024\u{00D7}1024"), "1024\u{00D7}1024")
    }

    func testSuggestedNamesDoNotClash() {
        let state = RecipeState(config: DrawThingsGenerationConfig(model: "krea_2_turbo_q6p.ckpt"), randomizeSeed: true)
        XCTAssertEqual(RecipeLibrary.suggestedName(for: state, existing: []), "krea_2_turbo_q6p recipe")
        XCTAssertEqual(RecipeLibrary.suggestedName(
            for: state, existing: ["krea_2_turbo_q6p recipe", "krea_2_turbo_q6p recipe 2"]),
                       "krea_2_turbo_q6p recipe 3")
    }

    func testSavedEntriesListConfigsOnlyAndProtectBuiltIns() {
        var builtIn = WorkflowVariable(name: "Z Image Turbo", type: .config)
        builtIn.configJSON = "{}"
        builtIn.isBuiltIn = true
        var mine = WorkflowVariable(name: "cyberrealpony", type: .config)
        mine.configJSON = "{}"
        var prompt = WorkflowVariable(name: "a prompt", type: .prompt)
        prompt.promptValue = "x"
        let empty = WorkflowVariable(name: "empty config", type: .config)

        let entries = RecipeLibrary.savedEntries(from: [builtIn, mine, prompt, empty])
        XCTAssertEqual(entries.map(\.name), ["cyberrealpony", "Z Image Turbo"])
        XCTAssertEqual(entries.map(\.isDeletable), [true, false], "built-ins can't be deleted")
    }
}
