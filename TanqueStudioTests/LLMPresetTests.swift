import XCTest
@testable import Tanque_Studio

/// Pure tests only — nothing here touches `AppSettings.shared` or
/// `UserDefaults.standard`, which in this app-hosted process are the user's real ones.
final class LLMPresetTests: XCTestCase {

    private let local = LLMPreset(name: "Local Ollama", provider: .ollama, modelName: "llama3")
    private let m4 = LLMPreset(name: "M4 Splash", provider: .splash,
                               baseURL: "http://neds-macbook-pro:8000", modelName: "qwen3.5:9b")
    private let nexus = LLMPreset(name: "Nexus", provider: .ollama,
                                  baseURL: "http://127.0.0.1:3939", apiKey: "msty_nxs_abc")

    // MARK: matching

    func testBlankURLMatchesProviderDefault() {
        let hit = LLMPresets.matching(provider: .ollama, baseURL: "http://localhost:11434", apiKey: "", in: [m4, local])
        XCTAssertEqual(hit?.id, local.id)
        let alsoHit = LLMPresets.matching(provider: .ollama, baseURL: "", apiKey: "", in: [m4, local])
        XCTAssertEqual(alsoHit?.id, local.id)
    }

    func testURLMatchIgnoresCaseSpaceAndTrailingSlash() {
        let hit = LLMPresets.matching(provider: .splash, baseURL: " HTTP://Neds-MacBook-Pro:8000/ ", apiKey: "", in: [local, m4])
        XCTAssertEqual(hit?.id, m4.id)
    }

    func testModelIsNotPartOfTheMatch() {
        // Picking another model on the same server keeps the preset active —
        // `matching` doesn't even take a model.
        let hit = LLMPresets.matching(provider: .splash, baseURL: "http://neds-macbook-pro:8000", apiKey: "", in: [m4])
        XCTAssertEqual(hit?.id, m4.id)
    }

    func testDifferentProviderSameURLIsNotAMatch() {
        XCTAssertNil(LLMPresets.matching(provider: .lmStudio, baseURL: "http://neds-macbook-pro:8000", apiKey: "", in: [m4]))
    }

    func testDifferentKeyIsNotAMatch() {
        XCTAssertNil(LLMPresets.matching(provider: .ollama, baseURL: "http://127.0.0.1:3939", apiKey: "other", in: [nexus]))
        XCTAssertNotNil(LLMPresets.matching(provider: .ollama, baseURL: "http://127.0.0.1:3939", apiKey: " msty_nxs_abc ", in: [nexus]))
    }

    func testHandEnteredURLMatchesNothing() {
        XCTAssertNil(LLMPresets.matching(provider: .ollama, baseURL: "http://192.168.0.52:11434", apiKey: "", in: [local, m4, nexus]))
    }

    func testLocalCodePresetSurvivesSavingAndMatchesItsDefaultURL() {
        let preset = LLMPreset(name: "Local Code", provider: .localCode)
        XCTAssertEqual(LLMPresets.decode(LLMPresets.encode([preset])), [preset])
        XCTAssertEqual(preset.summary, "Local Code · 127.0.0.1:11435")
        XCTAssertEqual(LLMPresets.matching(provider: .localCode, baseURL: "http://127.0.0.1:11435", apiKey: "", in: [local, preset])?.id, preset.id)
    }

    // MARK: saving

    func testSavingNewNameAppendsTrimmed() {
        let result = LLMPresets.saving(name: " iMac ", provider: .lmStudio, baseURL: " http://skepticts-imac:1234 ",
                                       apiKey: "", modelName: " gemma ", into: [local])
        XCTAssertEqual(result.presets.count, 2)
        XCTAssertEqual(result.saved.name, "iMac")
        XCTAssertEqual(result.saved.baseURL, "http://skepticts-imac:1234")
        XCTAssertEqual(result.saved.modelName, "gemma")
        XCTAssertEqual(result.presets.last, result.saved)
    }

    func testSavingExistingNameUpdatesInPlaceKeepingIdAndPosition() {
        let result = LLMPresets.saving(name: "local OLLAMA", provider: .jan, baseURL: "", apiKey: "k",
                                       modelName: "mistral", into: [local, m4])
        XCTAssertEqual(result.presets.count, 2)
        XCTAssertEqual(result.presets[0].id, local.id)
        XCTAssertEqual(result.presets[0].name, "Local Ollama", "the stored name is kept, not the casing typed")
        XCTAssertEqual(result.presets[0].provider, .jan)
        XCTAssertEqual(result.presets[0].effectiveBaseURL, LLMProvider.jan.defaultBaseURL)
        XCTAssertEqual(result.presets[0].modelName, "mistral")
        XCTAssertEqual(result.presets[1], m4)
    }

    // MARK: persistence

    func testRoundTripsThroughData() {
        let data = LLMPresets.encode([local, m4, nexus])
        XCTAssertEqual(LLMPresets.decode(data), [local, m4, nexus])
    }

    func testMissingOrCorruptDataDecodesToEmpty() {
        XCTAssertEqual(LLMPresets.decode(nil), [])
        XCTAssertEqual(LLMPresets.decode(Data("not json".utf8)), [])
    }
}
