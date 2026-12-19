import XCTest
@testable import Tanque_Studio

/// "+ Parameter" settings survive a trip through an image: Tanque writes them into a
/// PNG's `tanque.extras`, reads them back, and picks them out of a Draw Things PNG's
/// `v2` blob — then Send Config carries them into Generate.
@MainActor
final class ExtrasRoundTripTests: XCTestCase {

    private func written(_ config: DrawThingsGenerationConfig) throws -> [String: Any] {
        let json = try XCTUnwrap(ImageStorageManager.dtMetadataJSON(config: config, prompt: "a fox"))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    /// Empty, not absent: "none set" has to read differently from an older PNG that
    /// recorded nothing, or the panel-vs-image warning can't flag a panel extra.
    func testNoExtrasWritesAnEmptyExtrasObject() throws {
        let json = try written(DrawThingsGenerationConfig())
        let extras = try XCTUnwrap((json["tanque"] as? [String: Any])?["extras"] as? [String: Any])
        XCTAssertTrue(extras.isEmpty)
    }

    func testExtrasAreWrittenUnderDrawThingsKeyNames() throws {
        var config = DrawThingsGenerationConfig()
        config.extras = ["clipSkip": .int(2), "teaCacheThreshold": .double(0.2), "upscaler": .string("x.ckpt")]
        let tanque = try XCTUnwrap(written(config)["tanque"] as? [String: Any])
        let extras = try XCTUnwrap(tanque["extras"] as? [String: Any])
        XCTAssertEqual(extras["clipSkip"] as? Int, 2)
        XCTAssertEqual(extras["teaCacheThreshold"] as? Double, 0.2)
        XCTAssertEqual(extras["upscaler"] as? String, "x.ckpt")
    }

    func testExtrasComeBackFromATanquePNG() throws {
        var config = DrawThingsGenerationConfig()
        // A default value set on purpose stays: Tanque's own extras are never trimmed.
        config.extras = ["clipSkip": .int(1), "sharpness": .double(4.5), "teaCache": .bool(true)]
        let json = try XCTUnwrap(ImageStorageManager.dtMetadataJSON(config: config, prompt: "p"))
        let meta = try XCTUnwrap(PNGMetadataParser.parseDrawThingsJSONPublic(json))
        XCTAssertEqual(meta.extras, config.extras)
    }

    func testDrawThingsV2CarriesOnlyWhatDiffersFromItsDefaults() throws {
        // Draw Things writes all 83 keys into `v2`; only the ones that change something
        // should arrive as extras, or every DT image would load 41 of them.
        let json = #"{"c":"a fox","steps":30,"sampler":"DPM++ 2M Karras","scale":7.5,"seed":42,"size":"1024x1024","model":"sd_xl_base_1.0_f16.ckpt","v2":{"model":"sd_xl_base_1.0_f16.ckpt","clipSkip":2,"sharpness":0,"teaCache":false,"teaCacheThreshold":0.06,"imageGuidanceScale":1.5,"compressionArtifacts":"disabled","guidanceEmbed":4.5,"t5Text":"","controls":[]}}"#
        let meta = try XCTUnwrap(PNGMetadataParser.parseDrawThingsJSONPublic(json))
        XCTAssertEqual(meta.extras, ["clipSkip": .int(2), "guidanceEmbed": .double(4.5)])
    }

    func testTanqueExtrasWinOverV2() throws {
        let json = #"{"c":"p","seed":1,"model":"m.ckpt","tanque":{"extras":{"clipSkip":3}},"v2":{"clipSkip":2,"sharpness":5}}"#
        let meta = try XCTUnwrap(PNGMetadataParser.parseDrawThingsJSONPublic(json))
        XCTAssertEqual(meta.extras["clipSkip"], .int(3))
        XCTAssertEqual(meta.extras["sharpness"], .double(5))
    }

    func testExtrasSurviveGeneratesSavedSettings() throws {
        // A throwaway suite: nothing here touches `.standard`.
        let suite = "ExtrasRoundTripTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = GenerateConfigStore(defaults: defaults)
        var config = DrawThingsGenerationConfig(model: "anima_preview_3_f16.ckpt")
        config.extras = ["clipSkip": .int(2), "teaCache": .bool(true), "teaCacheThreshold": .double(0.2)]
        store.save(config)
        XCTAssertEqual(try XCTUnwrap(store.load()).extras, config.extras)
    }

    func testSendConfigCarriesTheImagesExtrasIntoGenerate() {
        var meta = PNGMetadata()
        meta.model = "m.ckpt"
        meta.seed = 7
        meta.extras = ["clipSkip": .int(2)]
        var current = DrawThingsGenerationConfig()
        current.extras = ["sharpness": .double(3)]
        let projected = DrawThingsGenerationConfig.projecting(metadata: meta, keepingCanvasFrom: current)
        XCTAssertEqual(projected.config.extras, ["clipSkip": .int(2)],
                       "the image's extras replace the panel's, like every other field")
    }
}
