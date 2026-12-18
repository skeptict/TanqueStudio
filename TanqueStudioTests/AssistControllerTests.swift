import XCTest
import AppKit
@testable import Tanque_Studio

/// Assist's root-owned controller: a run belongs to it, not to the view, and Stop
/// is the only thing that ends one early. The LLM call is injected.
@MainActor
final class AssistControllerTests: XCTestCase {

    private func request(_ input: String = "a cat") -> AssistController.Request {
        .init(systemPrompt: "sys", input: input, model: "m", baseURL: "http://localhost",
              provider: .ollama, apiKey: "", images: [])
    }

    func testARunSetsTheResultAndClearsProcessing() async {
        let assist = AssistController(send: { "result for \($0.input)" })
        let task = assist.run(request())
        XCTAssertTrue(assist.isProcessing)
        await task?.value
        XCTAssertFalse(assist.isProcessing)
        XCTAssertEqual(assist.resultText, "result for a cat")
        XCTAssertNil(assist.errorText)
    }

    func testAFailureSetsTheError() async {
        struct Boom: LocalizedError { var errorDescription: String? { "boom" } }
        let assist = AssistController(send: { _ in throw Boom() })
        await assist.run(request())?.value
        XCTAssertEqual(assist.errorText, "boom")
        XCTAssertNil(assist.resultText)
        XCTAssertFalse(assist.isProcessing)
    }

    func testStopEndsTheRunWithNoResultAndNoError() async {
        let assist = AssistController(send: { _ in
            try await Task.sleep(for: .seconds(30))
            return "too late"
        })
        let task = assist.run(request())
        assist.stop()
        XCTAssertFalse(assist.isProcessing)
        await task?.value
        XCTAssertNil(assist.resultText)
        XCTAssertNil(assist.errorText)
    }

    /// A request that ignores cancellation and comes back after Stop must not
    /// land on top of the run started after it.
    func testALateReplyFromAStoppedRunDoesNotOverwriteTheNextRun() async {
        var calls = 0
        let assist = AssistController(send: { request in
            calls += 1
            if request.input == "first" {
                try? await Task.sleep(for: .milliseconds(200))
                return "stale"
            }
            return "fresh"
        })
        let first = assist.run(request("first"))
        assist.stop()
        await assist.run(request("second"))?.value
        await first?.value
        XCTAssertEqual(assist.resultText, "fresh")
        XCTAssertEqual(calls, 2)
    }

    func testASecondRunIsRefusedWhileOneIsGoing() async {
        let assist = AssistController(send: { _ in
            try await Task.sleep(for: .milliseconds(50))
            return "one"
        })
        let first = assist.run(request())
        XCTAssertNil(assist.run(request("again")))
        await first?.value
        XCTAssertEqual(assist.resultText, "one")
    }

    /// Discard, a new operation or a new gallery image clears a finished result —
    /// but never the run in progress.
    func testClearOutcomeLeavesARunningRequestAlone() async {
        let assist = AssistController(send: { _ in
            try await Task.sleep(for: .milliseconds(50))
            return "kept"
        })
        let task = assist.run(request())
        assist.clearOutcome()
        await task?.value
        XCTAssertEqual(assist.resultText, "kept")
        assist.clearOutcome()
        XCTAssertNil(assist.resultText)
    }

    func testFillInputPrefersTheImagesMetadataPrompt() {
        let assist = AssistController(send: { _ in "" })
        assist.reloadOperations()
        guard assist.currentOperation?.usesCurrentPrompt == true else {
            return XCTFail("expected the first built-in operation to start from the prompt")
        }
        XCTAssertFalse(assist.didFillInput)
        assist.fillInput(metadataPrompt: "from metadata", prompt: "from generate")
        XCTAssertEqual(assist.inputText, "from metadata")
        assist.fillInput(metadataPrompt: "", prompt: "from generate")
        XCTAssertEqual(assist.inputText, "from generate")
        XCTAssertTrue(assist.didFillInput)
    }
}
