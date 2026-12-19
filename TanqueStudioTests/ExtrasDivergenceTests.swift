import XCTest
@testable import Tanque_Studio

/// The "Panel config ≠ displayed image" warning counts "+ Parameter" settings: a value the
/// image records that the panel doesn't hold, and a panel setting the image is known to
/// have been made without. An image that never recorded these settings stays quiet, as
/// the warning does for every other field it can't vouch for.
@MainActor
final class ExtrasDivergenceTests: XCTestCase {

    private func meta(_ extras: [String: DTConfigValue], recorded: Bool = true) -> PNGMetadata {
        var meta = PNGMetadata()
        meta.model = "flux_1_dev_q8p.ckpt"
        meta.extras = extras
        meta.recordsExtras = recorded
        return meta
    }

    private func panel(_ extras: [String: DTConfigValue] = [:],
                       model: String = "flux_1_dev_q8p.ckpt") -> DrawThingsGenerationConfig {
        var config = DrawThingsGenerationConfig()
        config.model = model
        config.extras = extras
        return config
    }

    private func fields(_ config: DrawThingsGenerationConfig, _ meta: PNGMetadata) -> [String] {
        DTConfigClipboard.divergentFields(config: config, from: meta)
    }

    func testAnImageSettingThePanelLacksIsNamedByItsChipLabel() {
        XCTAssertEqual(fields(panel(), meta(["clipSkip": .int(2)])), ["CLIP Skip"])
    }

    func testAPanelSettingTheImageWasMadeWithoutIsNamed() {
        XCTAssertEqual(Set(fields(panel(["clipSkip": .int(2), "teaCache": .bool(true)]), meta([:]))),
                       ["CLIP Skip", "TeaCache"])
    }

    func testAnImageThatNeverRecordedTheseSettingsStaysQuiet() {
        XCTAssertEqual(fields(panel(["clipSkip": .int(2)]), meta([:], recorded: false)), [],
                       "an older Tanque PNG can't say what it was made without")
    }

    func testAValueWrittenAtItsDefaultMatchesNoValue() {
        XCTAssertEqual(fields(panel(), meta(["clipSkip": .int(1)])), [])
        XCTAssertEqual(fields(panel(["clipSkip": .int(1)]), meta([:])), [])
    }

    func testAFloat32RoundTripIsNotADivergence() {
        let roundTripped = Double(Float(0.2))
        XCTAssertNotEqual(roundTripped, 0.2)
        XCTAssertEqual(fields(panel(["teaCacheThreshold": .double(0.2)]),
                              meta(["teaCacheThreshold": .double(roundTripped)])), [])
    }

    /// Tanque sends T5 off for SDXL while a Draw Things PNG records the default, on.
    /// Comparing against what's sent would flag every SDXL image.
    func testTheModelDependentT5DefaultIsNotADivergence() {
        var image = meta([:])
        image.model = "sd_xl_base_1.0_f16.ckpt"
        XCTAssertEqual(fields(panel(model: "sd_xl_base_1.0_f16.ckpt"), image), [])
    }

    // MARK: — Through real metadata

    func testATanquePNGWithNoneSetRecordsThatItHadNone() throws {
        let json = try XCTUnwrap(ImageStorageManager.dtMetadataJSON(
            config: panel(), prompt: "a fox"))
        let image = try XCTUnwrap(PNGMetadataParser.parseDrawThingsJSONPublic(json))
        XCTAssertTrue(image.recordsExtras)
        XCTAssertEqual(fields(panel(["clipSkip": .int(2)]), image), ["CLIP Skip"])
    }

    func testADrawThingsPNGRecordsEverySetting() throws {
        let json = #"{"c":"p","model":"flux_1_dev_q8p.ckpt","v2":{"clipSkip":1,"sharpness":3}}"#
        let image = try XCTUnwrap(PNGMetadataParser.parseDrawThingsJSONPublic(json))
        XCTAssertTrue(image.recordsExtras)
        XCTAssertEqual(Set(fields(panel(["clipSkip": .int(2)]), image)), ["CLIP Skip", "Sharpness"],
                       "clipSkip 1 is the default the panel moved off; sharpness 3 the panel lacks")
    }

    func testAPNGWithoutEitherBlockRecordsNothing() throws {
        let json = #"{"c":"p","model":"flux_1_dev_q8p.ckpt","steps":20}"#
        let image = try XCTUnwrap(PNGMetadataParser.parseDrawThingsJSONPublic(json))
        XCTAssertFalse(image.recordsExtras)
    }

    func testSendConfigClearsAnExtrasDivergence() {
        var image = meta(["clipSkip": .int(2), "upscaler": .string("remacri_4x_f16.ckpt")])
        image.seed = 7   // a seedless image would turn Randomize on, which lives in AppSettings
        let vm = GenerateViewModel()
        vm.config = panel(["sharpness": .double(4)])
        vm.config.seed = 7
        XCTAssertEqual(Set(fields(vm.config, image)), ["Upscaler", "CLIP Skip", "Sharpness"])
        vm.applyMetadataToConfig(image)
        XCTAssertEqual(fields(vm.config, image), [])
    }
}
