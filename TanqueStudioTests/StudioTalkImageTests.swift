import XCTest
import AppKit
@testable import Tanque_Studio

/// Talk sees the render (2026-12-20): the canvas image goes with the words only when the
/// bar's eye is on, and a model that can't take images is told apart from a server that
/// refuses JSON mode. The LLM is a fake `send`.
@MainActor
final class StudioTalkImageTests: XCTestCase {

    private let reply = #"{"changes":[{"key":"guidanceScale","value":4}],"note":"busy background, lower guidance"}"#

    private let endpoint = TalkController.Endpoint(provider: .ollama, baseURL: "http://localhost:11434",
                                                   apiKey: "", model: "qwen3-vl", displayName: "Home Ollama")

    private func context(image: NSImage? = nil) -> TalkController.Context {
        var config = DrawThingsGenerationConfig(model: "sd_xl_base_1.0_f16.ckpt")
        config.guidanceScale = 7
        return .init(current: RecipeState(config: config, randomizeSeed: true),
                     prompt: "a lighthouse at dusk", negativePrompt: "", image: image)
    }

    private func render() -> NSImage {
        NSImage(size: NSSize(width: 64, height: 64), flipped: false) { rect in
            NSColor.systemOrange.setFill(); rect.fill(); return true
        }
    }

    func testTheImageGoesOnlyWhenTheContextCarriesOne() async {
        var sent: [Int] = []
        var prompts: [String] = []
        let talk = TalkController(send: { request in
            sent.append(request.images.count)
            prompts.append(request.systemPrompt)
            return self.reply
        })
        await talk.ask("less busy", context: context(), endpoint: endpoint)?.value
        await talk.ask("less busy", context: context(image: render()), endpoint: endpoint)?.value
        XCTAssertEqual(sent, [0, 1])
        XCTAssertFalse(prompts[0].contains(StudioTalk.imageParagraph))
        XCTAssertTrue(prompts[1].contains(StudioTalk.imageParagraph))
        guard case .proposal(_, _, let ctx) = talk.phase else { return XCTFail("\(talk.phase)") }
        XCTAssertNotNil(ctx.image, "the card shows what was looked at")
    }

    /// A server that refuses JSON mode answers 400, which LLMService reports as
    /// modelRejectedImage once an image is attached. JSON mode goes first, image kept.
    func testAJSONModeRefusalWithAnImageRetriesKeepingTheImage() async {
        var calls: [(json: Bool, images: Int)] = []
        let talk = TalkController(send: { request in
            calls.append((request.responseFormat != nil, request.images.count))
            if request.responseFormat != nil { throw LLMError.modelRejectedImage("qwen3-vl") }
            return self.reply
        })
        await talk.ask("less busy", context: context(image: render()), endpoint: endpoint)?.value
        XCTAssertEqual(calls.map(\.json), [true, false])
        XCTAssertEqual(calls.map(\.images), [1, 1])
        guard case .proposal = talk.phase else { return XCTFail("\(talk.phase)") }
    }

    func testASecondRefusalIsTheImagesAndSaysSo() async {
        var calls = 0
        let talk = TalkController(send: { _ in
            calls += 1
            throw LLMError.modelRejectedImage("inkling")
        })
        await talk.ask("less busy", context: context(image: render()), endpoint: endpoint)?.value
        XCTAssertEqual(calls, 2, "once with JSON mode, once without; never a third time")
        guard case .failed(let failure) = talk.phase else { return XCTFail("\(talk.phase)") }
        XCTAssertTrue(failure.imageRejected)
        XCTAssertFalse(failure.unreachable)
        XCTAssertTrue(failure.message.contains("can\u{2019}t look at images"), failure.message)
    }

    func testAskWithoutTheImageResendsTheSameWordsAndTurnsTheEyeOff() async {
        var sent: [(input: String, images: Int)] = []
        let talk = TalkController(send: { request in
            sent.append((request.input, request.images.count))
            if !request.images.isEmpty { throw LLMError.modelRejectedImage("inkling") }
            return self.reply
        })
        talk.looksAtCanvas = true
        await talk.ask("less busy", context: context(image: render()), endpoint: endpoint)?.value
        await talk.askWithoutImage()?.value
        XCTAssertEqual(sent.map(\.input), ["less busy", "less busy", "less busy"])
        XCTAssertEqual(sent.map(\.images), [1, 1, 0])
        XCTAssertFalse(talk.looksAtCanvas)
        guard case .proposal(_, let instruction, let ctx) = talk.phase else { return XCTFail("\(talk.phase)") }
        XCTAssertEqual(instruction, "less busy")
        XCTAssertNil(ctx.image)
    }

    func testTheEyeIsOffUntilTurnedOn() {
        XCTAssertFalse(TalkController(send: { _ in "" }).looksAtCanvas)
    }

    // MARK: What the server says about images

    func testOllamaCapabilitiesAreRead() {
        let vision = #"{"capabilities":["completion","vision","tools","thinking"]}"#.data(using: .utf8)!
        let text = #"{"capabilities":["completion","tools"]}"#.data(using: .utf8)!
        let older = #"{"modelfile":"FROM x"}"#.data(using: .utf8)!
        XCTAssertEqual(LLMService.capabilitiesSayVision(vision), true)
        XCTAssertEqual(LLMService.capabilitiesSayVision(text), false)
        XCTAssertNil(LLMService.capabilitiesSayVision(older), "no list: unknown, not 'no'")
    }

    func testOnlyOllamaIsAskedAboutImages() async {
        let answer = await LLMService.seesImages(model: "qwen3-vl", baseURL: "http://localhost:1234",
                                                 provider: .lmStudio)
        XCTAssertNil(answer)
    }

    func testTheCheckIsMadeOncePerEndpointAndRemembered() async {
        var asked: [String] = []
        let talk = TalkController(send: { _ in "" }, checkImages: { endpoint in
            asked.append(endpoint.model)
            return endpoint.model == "qwen3-vl"
        })
        let textOnly = TalkController.Endpoint(provider: .ollama, baseURL: "http://localhost:11434",
                                               apiKey: "", model: "llama3", displayName: "Home Ollama")
        await talk.checkImageSupport(for: endpoint)?.value
        await talk.checkImageSupport(for: textOnly)?.value
        XCTAssertNil(talk.checkImageSupport(for: endpoint), "already asked")
        XCTAssertEqual(asked, ["qwen3-vl", "llama3"])
        XCTAssertFalse(talk.cannotSeeImages(endpoint))
        XCTAssertTrue(talk.cannotSeeImages(textOnly))
    }

    func testAServerThatDoesntSayLeavesItUnknown() async {
        let talk = TalkController(send: { _ in "" }, checkImages: { _ in nil })
        await talk.checkImageSupport(for: endpoint)?.value
        XCTAssertNil(talk.seesImages[endpoint.identity])
        XCTAssertFalse(talk.cannotSeeImages(endpoint), "unknown is not a no: the eye stays usable")
    }
}
