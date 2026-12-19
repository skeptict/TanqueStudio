import XCTest
import DrawThingsClient
import FlatBuffers
@testable import Tanque_Studio

/// Extras on the wire: what `convertConfig` builds, encoded the way it goes to Draw
/// Things, then decoded with the schema's own reader. Asserting on the decoded
/// FlatBuffer rather than on `DrawThingsConfiguration` is the point — a field set on the
/// client struct but dropped by `toFlatBufferData()` would pass a struct-level test.
///
/// Values are chosen to differ from each field's default: a default reads back the same
/// whether or not it was sent, so it proves nothing.
@MainActor
final class DTConfigExtrasWireTests: XCTestCase {

    private let client = DrawThingsGRPCClient(host: "127.0.0.1", port: 7859)

    private func wire(_ config: DrawThingsGenerationConfig) throws -> GenerationConfiguration {
        let data = try client.convertConfig(config).toFlatBufferData()
        var buffer = ByteBuffer(data: data)
        return getRoot(byteBuffer: &buffer)
    }

    private func config(model: String = "sd_xl_base_1.0_f16.ckpt",
                        _ extras: [String: DTConfigValue] = [:]) -> DrawThingsGenerationConfig {
        var c = DrawThingsGenerationConfig(model: model)
        c.extras = extras
        return c
    }

    // MARK: — Every extra arrives

    func testEveryExtraReachesTheWire() throws {
        let extras: [String: DTConfigValue] = [
            "aestheticScore": .double(7.5), "negativeAestheticScore": .double(1.5),
            "causalInference": .int(5), "causalInferencePad": .int(2), "cfgZeroInitSteps": .int(3),
            "clipSkip": .int(2), "clipWeight": .double(0.6),
            "clipLText": .string("clip l words"), "openClipGText": .string("open clip g words"),
            "t5Text": .string("t5 words"),
            "colorCalibration": .string("lab"), "compressionArtifacts": .string("h264"),
            "compressionArtifactsQuality": .double(80),
            "cropLeft": .int(128), "cropTop": .int(64), "expandPromptToJson": .bool(true),
            "faceRestoration": .string("restoreformer_v1.0_f16.ckpt"),
            "guidanceEmbed": .double(4.5), "speedUpWithGuidanceEmbed": .bool(false),
            "guidingFrameNoise": .double(0.1), "imageGuidanceScale": .double(2.5),
            "imagePriorSteps": .int(9), "negativePromptForImagePrior": .bool(false),
            "motionScale": .int(99), "startFrameGuidance": .double(2.0),
            "separateClipL": .bool(true), "separateOpenClipG": .bool(true), "separateT5": .bool(true),
            "sharpness": .double(6), "stage2Steps": .int(12), "stage2Guidance": .double(2.5),
            "stage2Shift": .double(1.5), "t5TextEncoder": .bool(true),
            "teaCache": .bool(true), "teaCacheStart": .int(4), "teaCacheEnd": .int(20),
            "teaCacheThreshold": .double(0.2), "teaCacheMaxSkipSteps": .int(6),
            "upscaler": .string("realesrgan_x4plus_f16.ckpt"), "upscalerScaleFactor": .int(2),
            "zeroNegativePrompt": .bool(true),
        ]
        XCTAssertEqual(Set(extras.keys), Set(DTConfigKeyCatalog.extraRows.map(\.key)),
                       "this test must cover every extra the catalog offers")

        let g = try wire(config(extras))
        XCTAssertEqual(g.aestheticScore, 7.5)
        XCTAssertEqual(g.negativeAestheticScore, 1.5)
        XCTAssertTrue(g.causalInferenceEnabled)
        XCTAssertEqual(g.causalInference, 5)
        XCTAssertEqual(g.causalInferencePad, 2)
        XCTAssertEqual(g.cfgZeroInitSteps, 3)
        XCTAssertEqual(g.clipSkip, 2)
        XCTAssertEqual(g.clipWeight, 0.6, accuracy: 0.0001)
        XCTAssertEqual(g.clipLText, "clip l words")
        XCTAssertEqual(g.openClipGText, "open clip g words")
        XCTAssertEqual(g.t5Text, "t5 words")
        XCTAssertEqual(g.colorCalibration, .lab)
        XCTAssertEqual(g.compressionArtifacts, .h264)
        XCTAssertEqual(g.compressionArtifactsQuality, 80)
        XCTAssertEqual(g.cropLeft, 128)
        XCTAssertEqual(g.cropTop, 64)
        XCTAssertTrue(g.expandPromptToJson)
        XCTAssertEqual(g.faceRestoration, "restoreformer_v1.0_f16.ckpt")
        XCTAssertEqual(g.guidanceEmbed, 4.5)
        XCTAssertFalse(g.speedUpWithGuidanceEmbed)
        XCTAssertEqual(g.condAug, 0.1, accuracy: 0.0001, "guidingFrameNoise is the schema's condAug")
        XCTAssertEqual(g.imageGuidanceScale, 2.5)
        XCTAssertEqual(g.imagePriorSteps, 9)
        XCTAssertFalse(g.negativePromptForImagePrior)
        XCTAssertEqual(g.motionBucketId, 99, "motionScale is the schema's motionBucketId")
        XCTAssertEqual(g.startFrameCfg, 2.0, "startFrameGuidance is the schema's startFrameCfg")
        XCTAssertTrue(g.separateClipL)
        XCTAssertTrue(g.separateOpenClipG)
        XCTAssertTrue(g.separateT5)
        XCTAssertEqual(g.sharpness, 6)
        XCTAssertEqual(g.stage2Steps, 12)
        XCTAssertEqual(g.stage2Cfg, 2.5)
        XCTAssertEqual(g.stage2Shift, 1.5)
        XCTAssertTrue(g.t5TextEncoder, "SDXL gets T5 only because the extra asked")
        XCTAssertTrue(g.teaCache)
        XCTAssertEqual(g.teaCacheStart, 4)
        XCTAssertEqual(g.teaCacheEnd, 20)
        XCTAssertEqual(g.teaCacheThreshold, 0.2, accuracy: 0.0001)
        XCTAssertEqual(g.teaCacheMaxSkipSteps, 6)
        XCTAssertEqual(g.upscaler, "realesrgan_x4plus_f16.ckpt")
        XCTAssertEqual(g.upscalerScaleFactor, 2)
        XCTAssertTrue(g.zeroNegativePrompt)
    }

    func testCausalInferenceZeroMeansOff() throws {
        // Draw Things' JSON says 0 for off (ScriptModels.swift:263); the wire has a flag.
        XCTAssertFalse(try wire(config(["causalInference": .int(0)])).causalInferenceEnabled)
    }

    func testUnknownCompressionAndCalibrationNamesFallBackToOff() throws {
        let g = try wire(config(["compressionArtifacts": .string("av1"), "colorCalibration": .string("srgb")]))
        XCTAssertEqual(g.compressionArtifacts, .disabled)
        XCTAssertEqual(g.colorCalibration, .disabled)
    }

    func testCompressionQualityIsClampedAsDrawThingsClampsIt() throws {
        XCTAssertEqual(try wire(config(["compressionArtifactsQuality": .double(250)])).compressionArtifactsQuality, 100)
    }

    func testEmptyTextExtrasAreNotSent() throws {
        XCTAssertNil(try wire(config(["t5Text": .string("   "), "upscaler": .string("")])).t5Text)
    }

    func testAnExtraCanTurnTheFamilyT5DefaultOff() throws {
        XCTAssertTrue(try wire(config(model: "flux_1_dev_q8p.ckpt")).t5TextEncoder)
        XCTAssertFalse(try wire(config(model: "flux_1_dev_q8p.ckpt", ["t5TextEncoder": .bool(false)])).t5TextEncoder)
    }

    func testModelledKeysInExtrasAreIgnored() throws {
        // One source of truth per key: a stray `steps` extra must not override Steps, and
        // the bytes are the same as with no extras at all.
        // A fixed seed: the client rolls `arc4random()` for an unset one, which would
        // make any two encodings differ.
        var stray = config(["steps": .int(99), "sampler": .int(0), "controls": .string("x"), "somethingNew": .int(1)])
        stray.steps = 12
        stray.seed = 42
        var plain = config()
        plain.steps = 12
        plain.seed = 42
        XCTAssertEqual(try wire(stray).steps, 12)
        XCTAssertEqual(try client.convertConfig(stray).toFlatBufferData(),
                       try client.convertConfig(plain).toFlatBufferData())
    }

    // MARK: — Nothing changes without extras

    func testTheFamilyDefaultsAreUnchanged() throws {
        // `convertConfig` now asks the config's effective-value helpers; these pin that
        // the decisions are the ones it made inline before.
        let flux = try wire(config(model: "flux_1_dev_q8p.ckpt"))
        XCTAssertTrue(flux.t5TextEncoder)
        XCTAssertTrue(flux.resolutionDependentShift)
        XCTAssertEqual(Double(flux.shift),
                       DrawThingsGenerationConfig.rdsComputedShift(width: 1024, height: 1024), accuracy: 0.0001)

        let zImage = DrawThingsGenerationConfig(model: "z_image_turbo_1.0_q6p.ckpt")
        XCTAssertTrue(zImage.effectiveT5TextEncoder)
        XCTAssertFalse(zImage.effectiveResolutionDependentShift)
        XCTAssertTrue(zImage.effectiveCfgZeroStar, "a model named turbo gets CFG Zero*")
        XCTAssertEqual(zImage.effectiveShift, 3.0, "RDS off: the slider's shift")

        let sdxl = DrawThingsGenerationConfig(model: "sd_xl_base_1.0_f16.ckpt")
        XCTAssertFalse(sdxl.effectiveT5TextEncoder)
        XCTAssertFalse(sdxl.effectiveCfgZeroStar)
        XCTAssertFalse(try wire(config()).cfgZeroStar)

        var explicit = DrawThingsGenerationConfig(model: "z_image_turbo_1.0_q6p.ckpt")
        explicit.cfgZeroStar = false
        explicit.resolutionDependentShift = true
        XCTAssertFalse(explicit.effectiveCfgZeroStar, "an explicit choice beats the name")
        XCTAssertTrue(explicit.effectiveResolutionDependentShift)
        XCTAssertEqual(explicit.effectiveShift, DrawThingsGenerationConfig.rdsComputedShift(width: 1024, height: 1024))
    }

    func testNoExtrasSendsDrawThingsDefaults() throws {
        let g = try wire(config())
        XCTAssertEqual(g.clipSkip, 1)
        XCTAssertEqual(g.sharpness, 0)
        XCTAssertFalse(g.teaCache)
        XCTAssertFalse(g.causalInferenceEnabled)
        XCTAssertEqual(g.compressionArtifacts, .disabled)
        XCTAssertNil(g.upscaler)
    }

    // MARK: — What the recipe will compare

    func testSentValueIsTheExtraOrDrawThingsDefault() {
        let plain = config()
        XCTAssertEqual(plain.sentValue(forExtra: "clipSkip"), .int(1))
        XCTAssertEqual(plain.sentValue(forExtra: "teaCacheThreshold"), .double(0.06))
        XCTAssertNil(plain.sentValue(forExtra: "t5Text"), "text keys default to unset")
        XCTAssertEqual(config(["clipSkip": .int(2)]).sentValue(forExtra: "clipSkip"), .int(2))
        XCTAssertEqual(config(model: "flux_1_dev_q8p.ckpt").sentValue(forExtra: "t5TextEncoder"), .bool(true),
                       "t5 follows the family when unset, as convertConfig sends it")
        XCTAssertEqual(plain.sentValue(forExtra: "t5TextEncoder"), .bool(false))
    }
}
