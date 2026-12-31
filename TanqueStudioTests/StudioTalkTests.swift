import XCTest
@testable import Tanque_Studio

/// "Talk to the studio": the reply parser and the request controller. The LLM is a fake
/// `send` returning what a local model plausibly says; the parser must never trust it.
@MainActor
final class StudioTalkTests: XCTestCase {

    private func state(_ edit: (inout DrawThingsGenerationConfig) -> Void = { _ in },
                       randomize: Bool = true) -> RecipeState {
        var config = DrawThingsGenerationConfig(model: "sd_xl_base_1.0_f16.ckpt")
        config.seed = 1234
        edit(&config)
        return RecipeState(config: config, randomizeSeed: randomize)
    }

    private let prompt = "a lighthouse on a cliff at dusk"
    private let negative = "blurry"

    private func context(_ s: RecipeState? = nil) -> TalkController.Context {
        .init(current: s ?? state(), prompt: prompt, negativePrompt: negative)
    }

    private let endpoint = TalkController.Endpoint(provider: .ollama, baseURL: "http://localhost:11434",
                                                   apiKey: "", model: "qwen3", displayName: "Home Ollama")

    private func parse(_ reply: String, _ s: RecipeState? = nil) -> Result<StudioTalk.Proposal, StudioTalk.ParseError> {
        StudioTalk.parse(reply, current: s ?? state(), prompt: prompt, negativePrompt: negative)
    }

    private func proposal(_ reply: String, _ s: RecipeState? = nil,
                          file: StaticString = #filePath, line: UInt = #line) -> StudioTalk.Proposal? {
        switch parse(reply, s) {
        case .success(let p): return p
        case .failure(let e):
            XCTFail("expected a proposal, got \(e.localizedDescription)", file: file, line: line)
            return nil
        }
    }

    // MARK: — The asks

    func testWarmerIsAPromptEditWithTheNoteKept() throws {
        let p = try XCTUnwrap(proposal(#"""
        {"changes":[], "prompt":"a lighthouse on a cliff at dusk, warm golden light, amber tones",
         "negativePrompt":null, "renders":null, "note":"Warmed the lighting in the prompt."}
        """#))
        XCTAssertEqual(p.prompt, "a lighthouse on a cliff at dusk, warm golden light, amber tones")
        XCTAssertNil(p.negativePrompt)
        XCTAssertTrue(p.rows.isEmpty)
        XCTAssertEqual(p.note, "Warmed the lighting in the prompt.")
        XCTAssertEqual(p.changeCount, 1)
    }

    func testFourSeedsIsFourRendersAndLeavesTheSeedAlone() throws {
        let p = try XCTUnwrap(proposal(#"{"changes":[],"prompt":null,"negativePrompt":null,"renders":4,"note":"Four variations."}"#))
        XCTAssertEqual(p.renders, 4)
        XCTAssertEqual(p.state.config.batchSize, 1)
        XCTAssertTrue(p.state.randomizeSeed)
        XCTAssertEqual(p.rows.map(\.id), ["batchCount"])
        XCTAssertEqual(p.rows.first?.new, "4")
    }

    func testPortraitFlipsTheCanvasAtTheSamePixelCount() throws {
        let landscape = state { $0.width = 1216; $0.height = 832 }
        let p = try XCTUnwrap(proposal(#"{"changes":[{"key":"aspect","value":"portrait"}],"note":"Portrait."}"#, landscape))
        XCTAssertEqual(p.state.config.width, 832)
        XCTAssertEqual(p.state.config.height, 1216)
        XCTAssertEqual(p.rows.map(\.id), ["size"])
    }

    func testPortraitOnASquareIsTheDrawersThreeByFour() throws {
        let p = try XCTUnwrap(proposal(#"{"changes":[{"key":"aspect","value":"portrait"}],"note":""}"#))
        let expected = CanvasSizing.dimensions(ratio: 3.0 / 4.0, area: 1024 * 1024)
        XCTAssertEqual(p.state.config.width, expected.w)
        XCTAssertEqual(p.state.config.height, expected.h)
        XCTAssertLessThan(p.state.config.width, p.state.config.height)
    }

    // MARK: — Checks

    func testCFGIsClampedAndSaysSo() throws {
        let p = try XCTUnwrap(proposal(#"{"changes":[{"key":"guidanceScale","value":35}],"note":"Stronger."}"#))
        XCTAssertEqual(p.state.config.guidanceScale, 20)
        XCTAssertEqual(p.adjustments.count, 1)
        XCTAssertTrue(p.adjustments[0].contains("Text Guidance 35"), p.adjustments[0])
        XCTAssertTrue(p.adjustments[0].contains("set to 20"), p.adjustments[0])
    }

    func testAnUnknownKeyIsDroppedAndTheRestKept() throws {
        let p = try XCTUnwrap(proposal(#"{"changes":[{"key":"model","value":"flux.ckpt"},{"key":"steps","value":30}],"note":""}"#))
        XCTAssertEqual(p.state.config.model, "sd_xl_base_1.0_f16.ckpt")
        XCTAssertEqual(p.state.config.steps, 30)
        XCTAssertEqual(p.rows.map(\.id), ["steps"])
        XCTAssertTrue(p.adjustments.contains { $0.contains("\u{201C}model\u{201D}") }, "\(p.adjustments)")
    }

    func testJSONWrappedInProseAndFencesStillParses() throws {
        let reply = """
        Sure! Here's what I'd change to make it less busy:

        ```json
        {"changes":[{"key":"cfg","value":"5.5"}],"prompt":null,"negativePrompt":"blurry, clutter, busy background","note":"Calmer."}
        ```
        Let me know if you want more {tweaks}.
        """
        let p = try XCTUnwrap(proposal(reply))
        XCTAssertEqual(p.state.config.guidanceScale, 5.5)
        XCTAssertEqual(p.negativePrompt, "blurry, clutter, busy background")
    }

    func testAThinkBlockIsSkipped() throws {
        let reply = "<think>maybe {\"changes\": oops</think>{\"changes\":[{\"key\":\"steps\",\"value\":12}],\"note\":\"\"}"
        XCTAssertEqual(try XCTUnwrap(proposal(reply)).state.config.steps, 12)
    }

    func testANonJSONReplyIsAPlainError() {
        guard case .failure(let error) = parse("I think it would look warmer with golden light.") else {
            return XCTFail("expected an error")
        }
        XCTAssertEqual(error, .notJSON)
        XCTAssertFalse(error.localizedDescription.isEmpty)
    }

    func testAReplyWithNothingValidSaysWhy() {
        guard case .failure(let error) = parse(#"{"changes":[{"key":"sampler","value":"Magic 9000"}],"note":"New sampler."}"#) else {
            return XCTFail("expected an error")
        }
        let message = error.localizedDescription
        XCTAssertTrue(message.contains("Nothing in the reply"), message)
        XCTAssertTrue(message.contains("Magic 9000"), message)
        XCTAssertTrue(message.contains("New sampler."), message)
    }

    func testSamplerMatchesDisplayNameAndSeedLocks() throws {
        let p = try XCTUnwrap(proposal(#"{"changes":[{"key":"sampler","value":"euler ancestral"},{"key":"seed","value":42}],"note":""}"#))
        XCTAssertEqual(p.state.config.sampler, "Euler a")
        XCTAssertFalse(p.state.randomizeSeed)
        XCTAssertEqual(p.state.config.seed, 42)
    }

    func testShiftIsDroppedWhileResolutionDependentShiftIsOn() throws {
        let rds = state { $0.resolutionDependentShift = true; $0.steps = 20 }
        let p = try XCTUnwrap(proposal(#"{"changes":[{"key":"shift","value":5},{"key":"steps","value":25}],"note":""}"#, rds))
        XCTAssertEqual(p.state.config.shift, rds.config.shift)
        XCTAssertTrue(p.adjustments.contains { $0.contains("Resolution Dpt. Shift") })
    }

    func testOnlyLoadedLoRAsCanBeReweighted() throws {
        let withLoRA = state { $0.loras = [.init(file: "detail_tweaker_f16.ckpt", weight: 0.6)] }
        let p = try XCTUnwrap(proposal(#"{"changes":[{"key":"lora:detail_tweaker_f16","value":2},{"key":"lora:other","value":0.5}],"note":""}"#, withLoRA))
        XCTAssertEqual(p.state.config.loras.count, 1)
        XCTAssertEqual(p.state.config.loras[0].weight, 1.5)
        XCTAssertTrue(p.adjustments.contains { $0.contains("isn\u{2019}t loaded") })
    }

    func testSizeSnapsToTheGrid() throws {
        let p = try XCTUnwrap(proposal(#"{"changes":[{"key":"size","value":"1000x1500"}],"note":""}"#))
        XCTAssertEqual(p.state.config.width, 1024)
        XCTAssertEqual(p.state.config.height, 1472)
        XCTAssertTrue(p.adjustments.contains { $0.contains("64-pixel grid") })
    }

    func testRepeatingThePromptIsNoChange() throws {
        let p = try XCTUnwrap(proposal("{\"changes\":[{\"key\":\"steps\",\"value\":30}],\"prompt\":\"\(prompt)\",\"note\":\"\"}"))
        XCTAssertNil(p.prompt)
    }

    func testResponseFormatIsOllamaOnly() {
        XCTAssertNotNil(StudioTalk.responseFormat(for: .ollama))
        for provider in [LLMProvider.lmStudio, .jan, .splash, .localCode] {
            XCTAssertNil(StudioTalk.responseFormat(for: provider), provider.rawValue)
        }
    }

    func testTheSystemPromptListsOnlyAllowedSettingsWithCurrentValues() {
        let s = StudioTalk.systemPrompt(current: state { $0.steps = 17 }, prompt: prompt, negativePrompt: negative)
        XCTAssertTrue(s.contains("now 17"))
        XCTAssertTrue(s.contains(prompt))
        XCTAssertFalse(s.contains("- model:"))
        XCTAssertTrue(s.contains("Never change the model"))
    }

    // MARK: — The controller

    func testAskSendsTheSnapshotAndShowsTheProposal() async throws {
        var sent: TalkController.Request?
        let talk = TalkController(send: { request in
            sent = request
            return #"{"changes":[],"renders":4,"note":"Four."}"#
        })
        await talk.ask("4 seeds", context: context(), endpoint: endpoint)?.value
        let request = try XCTUnwrap(sent)
        XCTAssertEqual(request.input, "4 seeds")
        XCTAssertEqual(request.model, "qwen3")
        XCTAssertEqual(request.responseFormat?["type"] as? String, "json_object")
        guard case .proposal(let p, let instruction, _) = talk.phase else { return XCTFail("\(talk.phase)") }
        XCTAssertEqual(p.renders, 4)
        XCTAssertEqual(instruction, "4 seeds")
    }

    func testStopEndsQuietly() async {
        let talk = TalkController(send: { _ in
            try await Task.sleep(for: .seconds(30))
            return "{}"
        })
        let task = talk.ask("warmer", context: context(), endpoint: endpoint)
        XCTAssertTrue(talk.isWorking)
        talk.stop()
        await task?.value
        guard case .idle = talk.phase else { return XCTFail("\(talk.phase)") }
    }

    func testANewerAskWinsOverALateReply() async {
        let talk = TalkController(send: { request in
            if request.input == "first" {
                try? await Task.sleep(for: .milliseconds(200))
                return #"{"changes":[{"key":"steps","value":99}],"note":""}"#
            }
            return #"{"changes":[{"key":"steps","value":11}],"note":""}"#
        })
        let first = talk.ask("first", context: context(), endpoint: endpoint)
        await talk.ask("second", context: context(), endpoint: endpoint)?.value
        await first?.value
        guard case .proposal(let p, _, _) = talk.phase else { return XCTFail("\(talk.phase)") }
        XCTAssertEqual(p.state.config.steps, 11)
    }

    func testAnUnreachableServerIsNamedWithASettingsLink() async {
        let talk = TalkController(send: { _ in throw URLError(.cannotConnectToHost) })
        await talk.ask("warmer", context: context(), endpoint: endpoint)?.value
        guard case .failed(let failure) = talk.phase else { return XCTFail("\(talk.phase)") }
        XCTAssertTrue(failure.unreachable)
        XCTAssertTrue(failure.message.contains("Home Ollama"), failure.message)
    }

    /// What qwen3-vl actually sent for "try 4 seeds": renders in the list *and* beside it.
    func testRendersInsideChangesIsAcceptedWithoutAWarning() throws {
        let p = try XCTUnwrap(proposal(#"{"changes":[{"key":"renders","value":4}],"prompt":null,"negativePrompt":null,"renders":4,"note":"4 variations"}"#))
        XCTAssertEqual(p.renders, 4)
        XCTAssertTrue(p.adjustments.isEmpty, "\(p.adjustments)")
        let listOnly = try XCTUnwrap(proposal(#"{"changes":[{"key":"renders","value":3}],"note":""}"#))
        XCTAssertEqual(listOnly.renders, 3)
    }

    /// What qwen3-vl sent for "less busy": the prompt in the list as well as beside it.
    func testPromptInsideChangesIsAcceptedWithoutAWarning() throws {
        let p = try XCTUnwrap(proposal(#"{"changes":[{"key":"prompt","value":"a lighthouse on a cliff at dusk, calm waves"}],"prompt":"a lighthouse on a cliff at dusk, calm waves","negativePrompt":"blurry","note":""}"#))
        XCTAssertEqual(p.prompt, "a lighthouse on a cliff at dusk, calm waves")
        XCTAssertNil(p.negativePrompt)
        XCTAssertTrue(p.adjustments.isEmpty, "\(p.adjustments)")
        let listOnly = try XCTUnwrap(proposal(#"{"changes":[{"key":"negativePrompt","value":"blurry, clutter"}],"note":""}"#))
        XCTAssertEqual(listOnly.negativePrompt, "blurry, clutter")
    }

    func testAFailureGoesOnceTheModelChangesButStaysForTheSameOne() async {
        let talk = TalkController(send: { _ in throw LLMError.httpError(404) })
        await talk.ask("warmer", context: context(), endpoint: endpoint)?.value
        talk.dropFailure(unlessFor: endpoint)
        guard case .failed = talk.phase else { return XCTFail("same endpoint: \(talk.phase)") }
        let other = TalkController.Endpoint(provider: .ollama, baseURL: "http://localhost:11434",
                                            apiKey: "", model: "qwen3-vl", displayName: "Home Ollama")
        talk.dropFailure(unlessFor: other)
        guard case .idle = talk.phase else { return XCTFail("other model: \(talk.phase)") }
    }

    func testATimeoutIsSlowNotUnreachable() async {
        let talk = TalkController(send: { _ in throw URLError(.timedOut) })
        await talk.ask("warmer", context: context(), endpoint: endpoint)?.value
        guard case .failed(let failure) = talk.phase else { return XCTFail("\(talk.phase)") }
        XCTAssertFalse(failure.unreachable)
        XCTAssertTrue(failure.message.contains("didn\u{2019}t answer within 3 minutes"), failure.message)
    }

    func testNoModelPickedFailsWithoutSending() {
        var calls = 0
        let talk = TalkController(send: { _ in calls += 1; return "{}" })
        let noModel = TalkController.Endpoint(provider: .lmStudio, baseURL: "http://localhost:1234",
                                              apiKey: "", model: "", displayName: "LM Studio")
        XCTAssertNil(talk.ask("warmer", context: context(), endpoint: noModel))
        XCTAssertEqual(calls, 0)
        guard case .failed(let failure) = talk.phase else { return XCTFail("\(talk.phase)") }
        XCTAssertTrue(failure.unreachable)
    }

    // MARK: What lands (Part B)

    /// Settings changed while the model thought survive: only what Talk changes is copied.
    func testLandingKeepsEditsMadeWhileWaiting() throws {
        let asked = state { $0.width = 1216; $0.height = 832 }
        let p = try XCTUnwrap(proposal(#"{"changes":[{"key":"aspect","value":"portrait"}],"note":""}"#, asked))
        let now = state { $0.width = 1216; $0.height = 832; $0.steps = 42 }
        let landing = StudioTalk.landing(p, onto: now, prompt: prompt, negativePrompt: negative)
        XCTAssertEqual(landing.state.config.steps, 42)
        XCTAssertEqual(landing.state.config.width, 832)
        XCTAssertEqual(landing.state.config.height, 1216)
        XCTAssertEqual(landing.rows.map(\.id), ["size"])
        XCTAssertTrue(landing.promptRows.isEmpty)
    }

    func testLandingCountsThePromptAndRendersAsRows() throws {
        let p = try XCTUnwrap(proposal(#"{"changes":[],"renders":4,"prompt":"a lighthouse on a cliff at dusk, warm light","note":"warm"}"#))
        let landing = StudioTalk.landing(p, onto: state(), prompt: prompt, negativePrompt: negative)
        XCTAssertEqual(landing.renders, 4)
        XCTAssertEqual(landing.allRows.map(\.id), ["batchCount", TalkMarks.promptID])
        XCTAssertEqual(landing.promptRows.first?.old, prompt)
        XCTAssertEqual(landing.prompt, "a lighthouse on a cliff at dusk, warm light")
        XCTAssertNil(landing.negativePrompt)
    }

    /// A change already made by hand leaves nothing to apply.
    func testLandingIsEmptyWhenGenerateAlreadyMatches() throws {
        let p = try XCTUnwrap(proposal(#"{"changes":[{"key":"steps","value":30}],"note":""}"#))
        let landing = StudioTalk.landing(p, onto: state { $0.steps = 30 }, prompt: prompt, negativePrompt: negative)
        XCTAssertTrue(landing.isEmpty)
    }

    func testAMarkLastsUntilTheFieldIsEdited() throws {
        let marks = TalkMarks()
        let p = try XCTUnwrap(proposal(#"{"changes":[{"key":"steps","value":30}],"prompt":"a lighthouse, warm","note":""}"#))
        let landing = StudioTalk.landing(p, onto: state(), prompt: prompt, negativePrompt: negative)
        marks.record(landing.allRows)
        XCTAssertTrue(marks.isMarked("steps", in: landing.state))
        XCTAssertTrue(marks.isMarked(section: .parameters, in: landing.state))
        XCTAssertFalse(marks.isMarked(section: .canvasSize, in: landing.state))
        XCTAssertTrue(marks.isPromptMarked("a lighthouse, warm"))
        XCTAssertTrue(marks.anyMarked(in: landing.state, prompt: prompt, negativePrompt: negative))

        var edited = landing.state
        edited.config.steps = 31
        XCTAssertFalse(marks.isMarked("steps", in: edited))
        XCTAssertFalse(marks.isPromptMarked("a lighthouse, warm, edited"))
        XCTAssertFalse(marks.anyMarked(in: edited, prompt: prompt, negativePrompt: negative))

        marks.clear()
        XCTAssertFalse(marks.isMarked("steps", in: landing.state))
        XCTAssertTrue(marks.isEmpty)
    }

    /// A preset labelled Ollama can front a server that refuses JSON mode with a 400.
    func testA400ForJSONModeRetriesOnceWithoutIt() async {
        var formats: [Bool] = []
        let talk = TalkController(send: { request in
            formats.append(request.responseFormat != nil)
            if request.responseFormat != nil { throw LLMError.httpError(400) }
            return #"Sure: {"changes":[],"renders":4,"note":"four seeds"}"#
        })
        await talk.ask("try 4 seeds", context: context(), endpoint: endpoint)?.value
        XCTAssertEqual(formats, [true, false])
        guard case .proposal(let p, _, _) = talk.phase else { return XCTFail("\(talk.phase)") }
        XCTAssertEqual(p.renders, 4)
    }

    func testA400WithoutJSONModeIsNotRetried() async {
        var calls = 0
        let talk = TalkController(send: { _ in calls += 1; throw LLMError.httpError(400) })
        let lmStudio = TalkController.Endpoint(provider: .lmStudio, baseURL: "http://localhost:1234",
                                               apiKey: "", model: "m", displayName: "LM Studio")
        await talk.ask("warmer", context: context(), endpoint: lmStudio)?.value
        XCTAssertEqual(calls, 1)
        guard case .failed = talk.phase else { return XCTFail("\(talk.phase)") }
    }
}
