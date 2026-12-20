import XCTest
@testable import Tanque_Studio

/// `interrogate` runs natively on the user's LLM preset (2026-12-20). The network call
/// itself is `LLMService.runOperation(images:)`, covered by Assist's tests; these pin
/// the parts that are StoryFlow's own: Draw Things' append rule and the preflight.
final class StoryFlowInterrogateTests: XCTestCase {

    /// Reference JS: `concat = concat + answer`, no separator.
    func testTheAnswerIsAppendedRawLikeDrawThings() {
        XCTAssertEqual(StoryFlowEngine.appendingInterrogateAnswer("a red fox", to: "a photograph of "),
                       "a photograph of a red fox")
        XCTAssertEqual(StoryFlowEngine.appendingInterrogateAnswer("fox", to: "a photograph of"),
                       "a photograph offox", "spacing is the author's, as with concat")
    }

    func testThinkingAndSurroundingWhitespaceAreDropped() {
        let raw = "<think>It looks like a fox in snow.</think>\n\n  a red fox in snow \n"
        XCTAssertEqual(StoryFlowEngine.appendingInterrogateAnswer(raw, to: "subject: "),
                       "subject: a red fox in snow")
    }

    func testAnEmptyAnswerLeavesTheAccumulatorAlone() {
        XCTAssertEqual(StoryFlowEngine.appendingInterrogateAnswer("  \n", to: "a photograph of "),
                       "a photograph of ")
    }

    /// Preflight's skipped-step banner and the engine must agree on what runs.
    func testPreflightCountsInterrogateAsRunHere() {
        XCTAssertTrue(StoryFlowRunPreflight.nativelyExecuted.contains("interrogate"))
    }

    /// A model its server says can't see would answer from the question alone, and that
    /// answer would go into the prompt. Unknown (any non-Ollama server) still asks.
    func testOnlyAModelKnownNotToSeeIsSkipped() {
        let reason = StoryFlowEngine.interrogateSkipReason(seesImages: false, model: "llama3")
        XCTAssertNotNil(reason)
        XCTAssertTrue(reason?.contains("llama3") == true)
        XCTAssertTrue(reason?.contains("skipped") == true)
        XCTAssertNil(StoryFlowEngine.interrogateSkipReason(seesImages: true, model: "qwen3-vl"))
        XCTAssertNil(StoryFlowEngine.interrogateSkipReason(seesImages: nil, model: "inkling"))
    }

    func testTheSystemPromptAsksForTheBareAnswer() {
        let prompt = StoryFlowEngine.interrogateSystemPrompt
        XCTAssertTrue(prompt.contains("answer only"))
        XCTAssertTrue(prompt.contains("no markdown"))
    }
}

/// The same `LLMService` call the engine makes, against a real vision model. Skipped unless
/// `TS_LIVE_LLM=1`; never reads `AppSettings.shared`. For example:
///
///     TEST_RUNNER_TS_LIVE_LLM=1 TEST_RUNNER_TS_LLM_MODEL=qwen3-vl:latest \
///     TEST_RUNNER_TS_LLM_URL=http://<ollama-host>:11434 \
///     xcodebuild test … -only-testing:TanqueStudioTests/StoryFlowInterrogateLiveTests
final class StoryFlowInterrogateLiveTests: XCTestCase {

    /// A red disc on a blue ground: an answer nobody can get from the question alone.
    private func redDiscOnBlue() -> NSImage {
        NSImage(size: NSSize(width: 512, height: 512), flipped: false) { rect in
            NSColor.systemBlue.setFill(); rect.fill()
            NSColor.systemRed.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 128, dy: 128)).fill()
            return true
        }
    }

    func testAVisionModelAnswersAboutTheCanvas() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["TS_LIVE_LLM"] == "1" else { throw XCTSkip("Set TS_LIVE_LLM=1 to run against a local LLM") }
        let provider = LLMProvider(rawValue: env["TS_LLM_PROVIDER"] ?? "") ?? .ollama
        let model = try XCTUnwrap(env["TS_LLM_MODEL"], "TS_LLM_MODEL is required")
        let started = Date()
        let raw = try await LLMService.runOperation(
            systemPrompt: StoryFlowEngine.interrogateSystemPrompt,
            input: "What colour is the circle? One word.",
            model: model, baseURL: env["TS_LLM_URL"] ?? provider.defaultBaseURL, provider: provider,
            images: [redDiscOnBlue()], timeout: StoryFlowEngine.interrogateTimeout)
        let concat = StoryFlowEngine.appendingInterrogateAnswer(raw, to: "a ")
        print("\n=== interrogate — \(model), \(String(format: "%.1f", Date().timeIntervalSince(started))) s ===\nRAW: \(raw)\nCONCAT: \(concat)")
        XCTAssertTrue(concat.lowercased().contains("red"), concat)
    }
}
