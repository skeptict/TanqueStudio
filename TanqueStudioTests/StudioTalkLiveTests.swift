import XCTest
@testable import Tanque_Studio

/// Real replies from a local LLM, through the same `liveSend` the bar uses. Skipped unless
/// `TS_LIVE_LLM=1`. Run with, for example:
///
///     TEST_RUNNER_TS_LIVE_LLM=1 TEST_RUNNER_TS_LLM_PROVIDER=lmStudio \
///     TEST_RUNNER_TS_LLM_URL=http://localhost:1234 TEST_RUNNER_TS_LLM_MODEL=qwen3-8b \
///     xcodebuild test -project TanqueStudio.xcodeproj -scheme TanqueStudio \
///       -only-testing:TanqueStudioTests/StudioTalkLiveTests
///
/// Never reads `AppSettings.shared`. Prints each raw reply and what the parser made of it.
@MainActor
final class StudioTalkLiveTests: XCTestCase {

    private func endpoint() throws -> TalkController.Endpoint {
        let env = ProcessInfo.processInfo.environment
        guard env["TS_LIVE_LLM"] == "1" else { throw XCTSkip("Set TS_LIVE_LLM=1 to run against a local LLM") }
        let provider = LLMProvider(rawValue: env["TS_LLM_PROVIDER"] ?? "") ?? .ollama
        let model = try XCTUnwrap(env["TS_LLM_MODEL"], "TS_LLM_MODEL is required")
        return .init(provider: provider, baseURL: env["TS_LLM_URL"] ?? provider.defaultBaseURL,
                     apiKey: "", model: model, displayName: provider.displayName)
    }

    private func ask(_ instruction: String) async throws {
        let endpoint = try endpoint()
        var config = DrawThingsGenerationConfig(model: "sd_xl_base_1.0_f16.ckpt")
        config.width = 1216; config.height = 832; config.steps = 20; config.guidanceScale = 7
        let context = TalkController.Context(
            current: RecipeState(config: config, randomizeSeed: true),
            prompt: "a lighthouse on a cliff at dusk, crashing waves, cinematic",
            negativePrompt: "blurry, lowres")
        var raw = ""
        let talk = TalkController(send: { request in
            raw = try await TalkController.liveSend(request)
            return raw
        })
        let started = Date()
        await talk.ask(instruction, context: context, endpoint: endpoint)?.value
        print("\n=== \(instruction) — \(endpoint.provider.rawValue) \(endpoint.model), \(String(format: "%.1f", Date().timeIntervalSince(started))) s ===")
        print("RAW:\n\(raw)")
        switch talk.phase {
        case .proposal(let p, _, _):
            print("NOTE: \(p.note)")
            for row in p.rows { print("ROW: \(row.label): \(row.old) -> \(row.new)") }
            if let prompt = p.prompt { print("PROMPT -> \(prompt)") }
            if let negative = p.negativePrompt { print("NEGATIVE -> \(negative)") }
            for note in p.adjustments { print("ADJUSTED: \(note)") }
        case .failed(let failure):
            XCTFail("failed: \(failure.message)")
        default:
            XCTFail("unexpected phase \(talk.phase)")
        }
    }

    func testWarmer() async throws { try await ask("warmer") }
    func testFourSeeds() async throws { try await ask("try 4 seeds") }
    func testPortrait() async throws { try await ask("make it portrait") }
    func testLessBusy() async throws { try await ask("less busy") }
}
