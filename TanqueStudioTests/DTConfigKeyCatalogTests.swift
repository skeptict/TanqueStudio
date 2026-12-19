import XCTest
@testable import Tanque_Studio

/// The key catalog against Draw Things' own list, and extras as data: decoded
/// tolerantly, round-tripped, and picked out of Draw Things' JSON.
@MainActor
final class DTConfigKeyCatalogTests: XCTestCase {

    /// `JSGenerationConfiguration`'s settable properties, in order
    /// (draw-things-community ScriptModels.swift:100–184, checkout 3dc01fe5). `id` is
    /// not a setting and isn't listed.
    private let drawThingsKeys = [
        "width", "height", "seed", "steps", "guidanceScale", "strength", "model", "sampler",
        "hiresFix", "hiresFixWidth", "hiresFixHeight", "hiresFixStrength",
        "tiledDecoding", "decodingTileWidth", "decodingTileHeight", "decodingTileOverlap",
        "tiledDiffusion", "diffusionTileWidth", "diffusionTileHeight", "diffusionTileOverlap",
        "upscaler", "upscalerScaleFactor", "imageGuidanceScale", "seedMode", "clipSkip", "controls",
        "loras", "maskBlur", "maskBlurOutset", "sharpness", "faceRestoration", "clipWeight",
        "negativePromptForImagePrior", "imagePriorSteps", "refinerModel", "originalImageHeight",
        "originalImageWidth", "cropTop", "cropLeft", "targetImageHeight", "targetImageWidth",
        "aestheticScore", "negativeAestheticScore", "zeroNegativePrompt", "refinerStart",
        "negativeOriginalImageHeight", "negativeOriginalImageWidth", "batchCount", "batchSize",
        "numFrames", "fps", "motionScale", "guidingFrameNoise", "startFrameGuidance", "shift",
        "stage2Steps", "stage2Guidance", "stage2Shift", "stochasticSamplingGamma",
        "preserveOriginalAfterInpaint", "t5TextEncoder", "separateClipL", "clipLText",
        "separateOpenClipG", "openClipGText", "speedUpWithGuidanceEmbed", "guidanceEmbed",
        "resolutionDependentShift", "teaCache", "teaCacheStart", "teaCacheEnd", "teaCacheThreshold",
        "teaCacheMaxSkipSteps", "separateT5", "t5Text", "causalInference", "causalInferencePad",
        "cfgZeroStar", "cfgZeroInitSteps", "compressionArtifacts", "compressionArtifactsQuality",
        "colorCalibration", "expandPromptToJson",
    ]

    // MARK: — The catalog

    func testTheCatalogIsDrawThingsKeysInDrawThingsOrder() {
        XCTAssertEqual(drawThingsKeys.count, 83)
        XCTAssertEqual(DTConfigKeyCatalog.rows.map(\.key), drawThingsKeys)
    }

    func testFortyOneModelledFortyOneExtrasAndControlsCut() {
        let rows = DTConfigKeyCatalog.rows
        XCTAssertEqual(rows.filter(\.isModelled).count, 41)
        XCTAssertEqual(DTConfigKeyCatalog.extraRows.count, 41)
        XCTAssertEqual(rows.filter { !$0.isModelled && !$0.isExtra }.map(\.key), ["controls"])
    }

    func testEveryModelledKeyHasAChipInTheRecipe() {
        // Each modelled key's section should be one the recipe's own items use, so
        // "+ Parameter" never sends you somewhere the recipe can't follow.
        let recipeSections = Set(RecipeCatalog.items.compactMap(\.section))
        for row in DTConfigKeyCatalog.rows where row.isModelled {
            XCTAssertTrue(recipeSections.contains(row.section!), "\(row.key) opens \(row.section!)")
        }
    }

    func testEveryNumericExtraHasASaneRangeAndDefault() {
        for row in DTConfigKeyCatalog.extraRows {
            switch row.kind {
            case .int, .double:
                let range = try? XCTUnwrap(row.range, "\(row.key) has no range")
                let step = try? XCTUnwrap(row.step, "\(row.key) has no step")
                guard let range, let step else { continue }
                XCTAssertGreaterThan(step, 0, row.key)
                XCTAssertLessThanOrEqual((range.upperBound - range.lowerBound) / step, 150,
                                         "\(row.key): more than 150 steps (the Intel slider hang rule)")
                let value = try? XCTUnwrap(row.defaultValue?.doubleValue, "\(row.key) has no default")
                if let value { XCTAssertTrue(range.contains(value), "\(row.key)'s default is out of its range") }
            case .bool:
                XCTAssertNotNil(row.defaultValue?.boolValue, row.key)
            case .choice(let options):
                XCTAssertTrue(options.contains(row.defaultValue?.stringValue ?? ""), row.key)
            case .string:
                XCTAssertNil(row.defaultValue, "\(row.key): text defaults to unset")
            case .unsupported:
                XCTFail("\(row.key) is unsupported but listed as an extra")
            }
        }
    }

    func testDefaultsMatchDrawThingsWhereItSetsThem() {
        // `GenerationConfiguration.default` (Defaults.swift) for the keys it sets.
        XCTAssertEqual(DTConfigKeyCatalog.row("clipSkip")?.defaultValue, .int(1))
        XCTAssertEqual(DTConfigKeyCatalog.row("imageGuidanceScale")?.defaultValue, .double(1.5))
        XCTAssertEqual(DTConfigKeyCatalog.row("aestheticScore")?.defaultValue, .double(6))
        XCTAssertEqual(DTConfigKeyCatalog.row("negativeAestheticScore")?.defaultValue, .double(2.5))
        XCTAssertEqual(DTConfigKeyCatalog.row("motionScale")?.defaultValue, .int(127))
        XCTAssertEqual(DTConfigKeyCatalog.row("guidingFrameNoise")?.defaultValue, .double(0.02))
        XCTAssertEqual(DTConfigKeyCatalog.row("sharpness")?.defaultValue, .double(0))
        // …and the schema's for the rest.
        XCTAssertEqual(DTConfigKeyCatalog.row("teaCacheThreshold")?.defaultValue, .double(0.06))
        XCTAssertEqual(DTConfigKeyCatalog.row("compressionArtifactsQuality")?.defaultValue, .double(43.1))
    }

    // MARK: — Search

    func testSearchFindsByLabelKeyAndAlias() {
        let tile = Set(DTConfigKeyCatalog.search("tile").map(\.key))
        XCTAssertTrue(tile.isSuperset(of: ["tiledDecoding", "tiledDiffusion", "decodingTileWidth"]))

        let cfg = DTConfigKeyCatalog.search("cfg").map(\.key)
        XCTAssertEqual(cfg.first, "cfgZeroStar", "a label that starts with the query ranks first")
        XCTAssertTrue(cfg.contains("guidanceScale"), "Text Guidance answers to cfg")

        XCTAssertEqual(DTConfigKeyCatalog.search("fps").first?.key, "fps")
        XCTAssertEqual(Set(DTConfigKeyCatalog.search("teacache").map(\.key)),
                       ["teaCache", "teaCacheStart", "teaCacheEnd", "teaCacheThreshold", "teaCacheMaxSkipSteps"])
        XCTAssertEqual(DTConfigKeyCatalog.search("CLIP SKIP").map(\.key), ["clipSkip"])
    }

    func testSearchNeverOffersControlsOrMatchesNothing() {
        XCTAssertTrue(DTConfigKeyCatalog.search("controlnet").isEmpty)
        XCTAssertTrue(DTConfigKeyCatalog.search("  ").isEmpty)
        XCTAssertEqual(DTConfigKeyCatalog.search("lora").first?.key, "loras", "modelled, so it opens LoRAs")
    }

    // MARK: — Extras as data

    func testExtrasAreDecodedTolerantly() throws {
        let decoder = JSONDecoder()
        let base = #""width":1024,"height":1024,"steps":8,"guidanceScale":1,"seed":1,"seedMode":"Scale Alike","sampler":"UniPC Trailing","model":"m.ckpt","shift":3,"strength":1"#

        let old = try decoder.decode(DrawThingsGenerationConfig.self, from: Data("{\(base)}".utf8))
        XCTAssertTrue(old.extras.isEmpty, "configs saved before extras still load")

        let unreadable = try decoder.decode(DrawThingsGenerationConfig.self,
                                            from: Data(#"{\#(base),"extras":{"clipSkip":[1,2]}}"#.utf8))
        XCTAssertEqual(unreadable.steps, 8, "a bad extra costs the extras, never the config")
        XCTAssertTrue(unreadable.extras.isEmpty)
    }

    func testExtrasRoundTripThroughCodable() throws {
        var config = DrawThingsGenerationConfig(model: "m.ckpt")
        config.extras = ["clipSkip": .int(2), "teaCacheThreshold": .double(0.2), "teaCache": .bool(true),
                         "upscaler": .string("x.ckpt"), "guidanceEmbed": .double(4.0)]
        let data = try JSONEncoder().encode(config)
        let back = try JSONDecoder().decode(DrawThingsGenerationConfig.self, from: data)
        XCTAssertEqual(back.extras["clipSkip"], .int(2))
        XCTAssertEqual(back.extras["teaCacheThreshold"], .double(0.2))
        XCTAssertEqual(back.extras["teaCache"], .bool(true))
        XCTAssertEqual(back.extras["upscaler"], .string("x.ckpt"))
        XCTAssertEqual(back.extras["guidanceEmbed"]?.doubleValue, 4.0,
                       "4.0 may come back as the int 4; the readers don't mind")
    }

    func testExtrasArePickedOutOfDrawThingsJSON() {
        // An Anima-like preset: modelled keys stay out, controls stays out, and each
        // extra arrives as the type its key wants.
        let preset: [String: Any] = [
            "model": "anima_preview_3_f16.ckpt", "steps": 30, "sampler": 10,
            "clipSkip": 2, "teaCacheThreshold": 0.2, "teaCache": false, "sharpness": 0,
            "compressionArtifacts": "h264", "controls": [], "t5Text": NSNull(),
            "somethingNew": 7,
        ]
        XCTAssertEqual(DTConfigExtras.extras(fromDTDictionary: preset),
                       ["clipSkip": .int(2), "teaCacheThreshold": .double(0.2), "compressionArtifacts": .string("h264")],
                       "values at Draw Things' defaults change nothing, so they stay behind")
        XCTAssertEqual(DTConfigExtras.extras(fromDTDictionary: preset, droppingDefaults: false),
                       ["clipSkip": .int(2), "teaCacheThreshold": .double(0.2), "teaCache": .bool(false),
                        "sharpness": .double(0), "compressionArtifacts": .string("h264")])
    }

    func testMergeSetsRemovesAndLeavesAlone() {
        var extras: [String: DTConfigValue] = ["clipSkip": .int(2), "sharpness": .double(4), "teaCache": .bool(true)]
        // A pasted clipboard: clipSkip back at default, sharpness changed, TeaCache absent.
        DTConfigExtras.merge(dtDictionary: ["clipSkip": 1, "sharpness": 6.5, "steps": 30], into: &extras)
        XCTAssertEqual(extras, ["sharpness": .double(6.5), "teaCache": .bool(true)])
    }

    func testExportWritesOnlyCatalogExtras() {
        let entries = DTConfigExtras.jsonEntries(["clipSkip": .int(2), "steps": .int(99), "nonsense": .bool(true)])
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries["clipSkip"] as? Int, 2)
    }

    func testValuesReadAsTheRecipeShowsThem() {
        func show(_ key: String, _ value: DTConfigValue?) -> String { DTConfigKeyCatalog.row(key)!.display(value) }
        XCTAssertEqual(show("teaCache", .bool(true)), "on")
        XCTAssertEqual(show("clipSkip", .int(2)), "2")
        XCTAssertEqual(show("teaCacheThreshold", .double(0.06)), "0.06")
        XCTAssertEqual(show("compressionArtifactsQuality", .double(43.1)), "43.1")
        XCTAssertEqual(show("guidanceEmbed", .int(4)), "4")
        XCTAssertEqual(show("causalInference", .int(0)), "off")
        XCTAssertEqual(show("teaCacheEnd", .int(-1)), "last step")
        XCTAssertEqual(show("upscaler", .string("remacri_4x_f16.ckpt")), "remacri_4x_f16")
        XCTAssertEqual(show("t5Text", nil), "unset")
    }

    func testDefaultsAreReadTheWayTheWireReadsThem() {
        func isDefault(_ key: String, _ value: DTConfigValue) -> Bool {
            DTConfigExtras.isDefault(value, for: DTConfigKeyCatalog.row(key)!)
        }
        XCTAssertTrue(isDefault("sharpness", .int(0)), "0 and 0.0 alike")
        XCTAssertTrue(isDefault("clipSkip", .double(1.0)))
        XCTAssertTrue(isDefault("compressionArtifacts", .string("Disabled")))
        XCTAssertTrue(isDefault("t5Text", .string("  ")), "empty text is unset")
        XCTAssertFalse(isDefault("clipSkip", .int(2)))
        XCTAssertFalse(isDefault("teaCache", .bool(true)))
        XCTAssertFalse(isDefault("upscaler", .string("x.ckpt")))
    }
}
