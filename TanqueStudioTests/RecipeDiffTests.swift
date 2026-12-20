import XCTest
@testable import Tanque_Studio

/// What the recipe calls a difference, and what the load diff lists.
///
/// The rule under test throughout: a setting counts only where it takes effect. Without
/// that the recipe fills with phantom differences — a refiner start with no refiner, tile
/// sizes with tiling off — that nobody could act on.
@MainActor
final class RecipeDiffTests: XCTestCase {

    private func state(_ edit: (inout DrawThingsGenerationConfig) -> Void = { _ in },
                       randomize: Bool = true) -> RecipeState {
        var config = DrawThingsGenerationConfig(model: "sd_xl_base_1.0_f16.ckpt")
        edit(&config)
        return RecipeState(config: config, randomizeSeed: randomize)
    }

    private func differingIDs(_ current: RecipeState, _ baseline: RecipeState) -> Set<String> {
        Set(RecipeDiff.differences(current, from: baseline).map(\.id))
    }

    // MARK: — The recipe

    func testIdenticalSettingsHaveNoRecipe() {
        XCTAssertTrue(RecipeDiff.differences(state(), from: state()).isEmpty)
        XCTAssertTrue(RecipeDiff.changes(from: state(), to: state()).isEmpty)
    }

    func testAChangedValueBecomesAWordedChip() {
        let current = state { $0.steps = 12; $0.guidanceScale = 3.5 }
        let items = RecipeDiff.differences(current, from: state())
        XCTAssertEqual(Set(items.map(\.id)), ["steps", "guidanceScale"])
        XCTAssertEqual(items.first { $0.id == "steps" }?.chip(current), "12 steps")
        XCTAssertEqual(items.first { $0.id == "guidanceScale" }?.chip(current), "CFG 3.5")
    }

    func testValuesThatPrintTheSameAreTheSame() {
        // A row reading "4.5 → 4.5" would be worse than no row.
        let current = state { $0.guidanceScale = 4.500_001 }
        let baseline = state { $0.guidanceScale = 4.5 }
        XCTAssertTrue(differingIDs(current, baseline).isEmpty)
    }

    func testTheModelAnchorsTheRecipeRatherThanBeingAChip() {
        let current = state { $0.model = "flux_2_klein_4b_q8p.ckpt" }
        XCTAssertFalse(differingIDs(current, state()).contains("model"))
        XCTAssertTrue(RecipeDiff.changes(from: state(), to: current).contains { $0.id == "model" },
                      "but a load that changes it lists it")
    }

    func testRefinerStartCountsOnlyWithARefiner() {
        let noRefiner = state { $0.refinerStart = 0.5 }
        XCTAssertFalse(differingIDs(noRefiner, state()).contains("refinerStart"))
        let withRefiner = state { $0.refinerModel = "sd_xl_refiner_1.0_f16.ckpt"; $0.refinerStart = 0.5 }
        XCTAssertTrue(differingIDs(withRefiner, state()).contains("refinerStart"))
    }

    func testHiresFixValuesCountOnlyWithHiresFixOn() {
        let off = state { $0.hiresFixStrength = 0.4; $0.hiresFixWidth = 640; $0.hiresFixHeight = 640 }
        XCTAssertTrue(differingIDs(off, state()).isEmpty)
        let on = state { $0.hiresFix = true; $0.hiresFixStrength = 0.4 }
        XCTAssertEqual(differingIDs(on, state()), ["hiresFix", "hiresFixStrength"])
    }

    func testTileSizesCountOnlyWithThatTilingOn() {
        let off = state { $0.decodingTileWidth = 1024; $0.diffusionTileOverlap = 256 }
        XCTAssertTrue(differingIDs(off, state()).isEmpty)
        let on = state { $0.tiledDecoding = true; $0.decodingTileWidth = 1024 }
        XCTAssertEqual(differingIDs(on, state()), ["tiledDecoding", "decodingTiles"])
    }

    func testSSSCountsOnlyWithTheTCDSamplers() {
        let euler = state { $0.sampler = "Euler A Trailing"; $0.stochasticSamplingGamma = 0.6 }
        let eulerBase = state { $0.sampler = "Euler A Trailing" }
        XCTAssertTrue(differingIDs(euler, eulerBase).isEmpty)
        let tcd = state { $0.sampler = "TCD Trailing"; $0.stochasticSamplingGamma = 0.6 }
        let tcdBase = state { $0.sampler = "TCD Trailing" }
        XCTAssertEqual(differingIDs(tcd, tcdBase), ["stochasticSamplingGamma"])
    }

    func testShiftDoesNotCountWhileResolutionDependentShiftIsOn() {
        let rdsOn = state { $0.resolutionDependentShift = true; $0.shift = 5 }
        let baseOn = state { $0.resolutionDependentShift = true }
        XCTAssertTrue(differingIDs(rdsOn, baseOn).isEmpty, "the slider is ignored while RDS computes shift")

        let rdsOff = state { $0.resolutionDependentShift = false; $0.shift = 5 }
        let baseOff = state { $0.resolutionDependentShift = false }
        XCTAssertEqual(differingIDs(rdsOff, baseOff), ["shift"])
    }

    func testAutoResolutionDependentShiftFollowsTheModelFamily() {
        // Left on auto, FLUX gets RDS — so its shift is computed and doesn't count.
        let flux = state { $0.model = "flux_1_dev_q8p.ckpt"; $0.resolutionDependentShift = nil; $0.shift = 5 }
        let fluxBase = state { $0.model = "flux_1_dev_q8p.ckpt"; $0.resolutionDependentShift = false }
        XCTAssertTrue(flux.config.effectiveResolutionDependentShift)
        XCTAssertFalse(differingIDs(flux, fluxBase).contains("shift"))

        // SDXL doesn't, so the slider is live and a different value counts.
        let sdxl = state { $0.resolutionDependentShift = nil; $0.shift = 5 }
        XCTAssertFalse(sdxl.config.effectiveResolutionDependentShift)
        XCTAssertTrue(differingIDs(sdxl, state { $0.resolutionDependentShift = false }).contains("shift"))
    }

    func testAutoTogglesCountAsRecommended() {
        // Nobody chose "auto": Tanque decides by model, so "auto" can match recommended and is
        // never a difference (Ned's call, 2026-12-20).
        let current = state { $0.cfgZeroStar = nil; $0.resolutionDependentShift = nil }
        let baseline = state { $0.cfgZeroStar = false; $0.resolutionDependentShift = true }
        let ids = differingIDs(current, baseline)
        XCTAssertFalse(ids.contains("cfgZeroStar"))
        XCTAssertFalse(ids.contains("resolutionDependentShift"))
        XCTAssertTrue(RecipeDiff.matching(current, to: baseline).contains { $0.id == "cfgZeroStar" })
    }

    func testAutoMatchesRecommendedEvenWhereTheModelTurnsItOn() {
        // A Turbo model sends CFG Zero* on and FLUX sends Resolution Dpt. Shift on while they're
        // left on auto. The recommendation says off for both, and auto still isn't a difference:
        // what's sent is the helpers' business, not the recipe's.
        let turbo = state { $0.model = "krea_2_turbo_q8p.ckpt"; $0.cfgZeroStar = nil }
        XCTAssertTrue(turbo.config.effectiveCfgZeroStar)
        let turboBase = state { $0.model = "krea_2_turbo_q8p.ckpt"; $0.cfgZeroStar = false }
        XCTAssertFalse(differingIDs(turbo, turboBase).contains("cfgZeroStar"))

        let flux = state { $0.model = "flux_1_dev_q8p.ckpt"; $0.resolutionDependentShift = nil }
        XCTAssertTrue(flux.config.effectiveResolutionDependentShift)
        let fluxBase = state { $0.model = "flux_1_dev_q8p.ckpt"; $0.resolutionDependentShift = false }
        XCTAssertFalse(differingIDs(flux, fluxBase).contains("resolutionDependentShift"))
    }

    func testALockedSeedDiffersFromRandomize() {
        let locked = state({ $0.seed = 1934 }, randomize: false)
        let items = RecipeDiff.differences(locked, from: state())
        XCTAssertEqual(items.map(\.id), ["seed"])
        XCTAssertEqual(items.first?.chip(locked), "seed 1934 locked")
        // With Randomize on, whatever seed was rolled last is not a difference.
        XCTAssertTrue(differingIDs(state { $0.seed = 77 }, state { $0.seed = 12 }).isEmpty)
    }

    func testLoRAOrderDoesNotMatter() {
        let ab = state { $0.loras = [.init(file: "a.ckpt", weight: 0.5, mode: "all"),
                                     .init(file: "b.ckpt", weight: 1.0, mode: "all")] }
        let ba = state { $0.loras = [.init(file: "b.ckpt", weight: 1.0, mode: "all"),
                                     .init(file: "a.ckpt", weight: 0.5, mode: "all")] }
        XCTAssertTrue(differingIDs(ab, ba).isEmpty)
        XCTAssertEqual(RecipeDiff.differences(ab, from: state()).first?.chip(ab), "2 LoRAs")
    }

    func testXLMagicSizesCountOnlyWhenSet() {
        let auto = state()
        let set = state { $0.originalImageWidth = 2048; $0.originalImageHeight = 2048 }
        XCTAssertTrue(differingIDs(auto, set).isEmpty, "0×0 means the render's own size")
        XCTAssertEqual(differingIDs(set, auto), ["originalSize"])
        XCTAssertEqual(RecipeDiff.changes(from: auto, to: set).map(\.new), ["2048\u{00D7}2048"])
    }

    func testSVDFPSCountsOnlyForSVD() {
        XCTAssertTrue(differingIDs(state { $0.fps = 12 }, state()).isEmpty)
        let svd = state { $0.model = "svd_i2v_1.1_q8p.ckpt"; $0.fps = 12 }
        XCTAssertTrue(differingIDs(svd, state { $0.model = "svd_i2v_1.1_q8p.ckpt" }).contains("fps"))
    }

    // MARK: — The load diff

    func testTheLoadDiffListsOldAndNewInDrawerOrder() {
        let current = state { $0.steps = 30; $0.sampler = "DPM++ 2M Karras" }
        let proposed = state { $0.steps = 8; $0.sampler = "Euler A Trailing" }
        let rows = RecipeDiff.changes(from: current, to: proposed)
        XCTAssertEqual(rows.map(\.id), ["steps", "sampler"], "Parameters order: steps before sampler")
        XCTAssertEqual(rows.first, RecipeDiffRow(id: "steps", label: "Steps", old: "30", new: "8"))
    }

    func testTheLoadDiffShowsASettingTurningOnWithItsValues() {
        // Hires Fix off before, on after: both its switch and its strength are listed,
        // because the strength takes effect after the load.
        let proposed = state { $0.hiresFix = true; $0.hiresFixStrength = 0.5 }
        let ids = RecipeDiff.changes(from: state(), to: proposed).map(\.id)
        XCTAssertEqual(ids, ["hiresFix", "hiresFixStrength"])
    }

    func testTheLoadDiffLeavesOutSettingsInactiveOnBothSides() {
        let current = state { $0.decodingTileWidth = 512 }
        let proposed = state { $0.decodingTileWidth = 1024 }
        XCTAssertTrue(RecipeDiff.changes(from: current, to: proposed).isEmpty)
    }

    // MARK: — Reset

    func testEveryItemsCopyMakesItMatch() {
        // "Reset to recommended" copies one setting from the baseline. For every item, a
        // copy has to leave the two agreeing on that item, or Reset would lie.
        let source = state({ c in
            c.model = "svd_i2v_1.1_q8p.ckpt"; c.refinerModel = "r.ckpt"; c.refinerStart = 0.4
            c.loras = [.init(file: "a.ckpt", weight: 0.3, mode: "all")]; c.width = 640; c.height = 896
            c.seed = 5; c.seedMode = "Legacy"; c.steps = 33; c.guidanceScale = 6.5; c.cfgZeroStar = true
            c.sampler = "TCD"; c.stochasticSamplingGamma = 0.7; c.resolutionDependentShift = false
            c.shift = 2.2; c.batchSize = 2; c.batchCount = 3; c.numFrames = 25; c.fps = 9
            c.hiresFix = true; c.hiresFixWidth = 512; c.hiresFixHeight = 512; c.hiresFixStrength = 0.55
            c.tiledDecoding = true; c.decodingTileWidth = 768; c.decodingTileHeight = 768; c.decodingTileOverlap = 64
            c.tiledDiffusion = true; c.diffusionTileWidth = 512; c.diffusionTileHeight = 512; c.diffusionTileOverlap = 64
            c.originalImageWidth = 2048; c.originalImageHeight = 1536; c.targetImageWidth = 1024
            c.targetImageHeight = 768; c.negativeOriginalImageWidth = 512; c.negativeOriginalImageHeight = 512
            c.strength = 0.6; c.maskBlur = 4; c.maskBlurOutset = 8; c.preserveOriginalAfterInpaint = false
        }, randomize: false)
        for item in RecipeCatalog.items {
            var target = state()
            item.copy(source, &target)
            XCTAssertEqual(item.value(target), item.value(source), "\(item.id)'s copy leaves it different")
        }
    }

    func testCatalogIDsAreUnique() {
        let ids = RecipeCatalog.items.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count)
    }
}
