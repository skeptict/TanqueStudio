import XCTest
@testable import Tanque_Studio

/// Send to Generate installs the LoRAs the sent render used, and none when it used none.
/// Both screens used to skip an empty list, so Generate's previous LoRAs rode along onto
/// a config that never had them (two Krea 2 LoRAs on a Moss Image render).
@MainActor
final class SendToGenerateLoRATests: XCTestCase {

    private func entry(loras: [DTLoRAEntry]) -> DTGenerationEntry {
        DTGenerationEntry(id: 1, lineage: 1, logicalTime: 5, previewId: 0,
                          tensorId: 0, scaleFactor: 1, prompt: "RELIEF",
                          negativePrompt: "", model: "moss_image_sft_q8p.ckpt",
                          width: 1408, height: 768, steps: 30, guidanceScale: 3, seed: 7,
                          strength: 1, sampler: "DDIM Trailing", seedMode: "Scale Alike",
                          shift: 5, resolutionDependentShift: false, stochasticSamplingGamma: 0.3,
                          wallClock: Date(timeIntervalSince1970: 0), loras: loras,
                          clipId: nil, indexInClip: 0, thumbnail: nil)
    }

    // MARK: — Project Browser

    func testAProjectRowWithoutLoRAsSendsNone() {
        XCTAssertEqual(DTProjectBrowserView.sentLoRAs(entry(loras: [])).count, 0)
    }

    func testAProjectRowSendsItsOwnLoRAs() {
        let sent = DTProjectBrowserView.sentLoRAs(entry(loras: [DTLoRAEntry(file: "film_grain.ckpt", weight: 0.5)]))
        XCTAssertEqual(sent.map(\.file), ["film_grain.ckpt"])
        XCTAssertEqual(sent.first?.weight ?? 0, 0.5, accuracy: 0.0001)
    }

    // MARK: — Story Studio

    func testAStoredConfigWithoutLoRAsSendsNone() {
        let sent = StorySceneRenderPanel.sentLoRAs(fromStoredConfig: ["model": "moss_image_sft_q8p.ckpt", "steps": 30])
        XCTAssertEqual(sent?.count, 0, "configJSON leaves `loras` out when there are none")
    }

    func testAStoredConfigSendsItsOwnLoRAs() {
        let dict: [String: Any] = ["model": "krea_2_turbo_q6p.ckpt",
                                   "loras": [["file": "a.ckpt", "weight": 0.8], ["file": "b.ckpt", "weight": 1]]]
        let sent = StorySceneRenderPanel.sentLoRAs(fromStoredConfig: dict)
        XCTAssertEqual(sent?.map(\.file), ["a.ckpt", "b.ckpt"])
        XCTAssertEqual(sent?.map(\.weight), [0.8, 1])
    }

    func testAVariantWithNoStoredConfigKeepsGeneratesLoRAs() {
        XCTAssertNil(StorySceneRenderPanel.sentLoRAs(fromStoredConfig: [:]))
    }

    // MARK: — The paths that were already right

    /// Library's Load into Generate, Assist's Config / Both and the drawer's Send Config
    /// all go through `projecting`, which starts from a fresh config: an image without
    /// LoRAs leaves none behind. (The Style Browser assigns its whole config.)
    func testAnImageWithoutLoRAsProjectsNone() {
        var current = DrawThingsGenerationConfig(model: "krea_2_turbo_q6p.ckpt")
        current.loras = [.init(file: "kreapinup_lora_f16.ckpt", weight: 0.6, mode: "all")]
        var meta = PNGMetadata()
        meta.model = "moss_image_sft_q8p.ckpt"
        meta.seed = 7
        let (projected, _) = DrawThingsGenerationConfig.projecting(metadata: meta, keepingCanvasFrom: current)
        XCTAssertTrue(projected.loras.isEmpty)
        XCTAssertTrue(RecipeState.fromImage(meta, current: RecipeState(config: current, randomizeSeed: false))
                        .config.loras.isEmpty)
    }

    /// The writer and the reader agree: what Story Studio stores comes back as sent.
    func testWhatStoryStudioStoresIsWhatItSends() throws {
        var config = DrawThingsGenerationConfig(model: "moss_image_sft_q8p.ckpt")
        config.loras = []
        let json = try XCTUnwrap(StoryStudioRenderController.configJSON(config: config, prompt: "p"))
        let dict = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(StorySceneRenderPanel.sentLoRAs(fromStoredConfig: dict)?.count, 0)
    }
}
