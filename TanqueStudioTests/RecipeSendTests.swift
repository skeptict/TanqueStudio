import XCTest
import AppKit
@testable import Tanque_Studio

/// The other screens' Send to Generate, as the recipe drawer sees it: a send writes at
/// once and leaves a toast whose Undo puts back the settings, the prompts and the
/// img2img source.
///
/// Nothing here reads `RecipeSession.state(of:)` or applies a state to a view model:
/// both go through Randomize, which lives in the user's real AppSettings.
@MainActor
final class RecipeSendTests: XCTestCase {

    private func state(steps: Int = 20, model: String = "flux_1_dev_q8p.ckpt",
                       randomize: Bool = false) -> RecipeState {
        var config = DrawThingsGenerationConfig(model: model)
        config.steps = steps
        config.seed = 42
        return RecipeState(config: config, randomizeSeed: randomize)
    }

    private func sent(_ prompt: String = "before") -> RecipeSession.SentFields {
        RecipeSession.SentFields(prompt: prompt, negativePrompt: "blurry", sourceImage: nil)
    }

    // MARK: — The toast

    func testTheToastSaysHowManySettingsASendReplaced() {
        XCTAssertEqual(RecipeSession.sendMessage(rows: 7, screen: "Project Browser"),
                       "Replaced 7 settings from Project Browser")
        XCTAssertEqual(RecipeSession.sendMessage(rows: 1, screen: "Library"),
                       "Replaced 1 setting from Library")
        XCTAssertEqual(RecipeSession.sendMessage(rows: 0, screen: "Story Studio"),
                       "Sent from Story Studio \u{00B7} settings already matched")
    }

    func testASendCountsOnlyTheSettingsItChanged() {
        let (toast, _) = RecipeSession.afterSend(from: "Style Browser", previous: state(),
                                                 after: state(steps: 8), previousLoad: nil, sent: sent())
        XCTAssertEqual(toast.message, "Replaced 1 setting from Style Browser")

        let (same, _) = RecipeSession.afterSend(from: "Style Browser", previous: state(),
                                                after: state(), previousLoad: nil, sent: sent())
        XCTAssertEqual(same.message, "Sent from Style Browser \u{00B7} settings already matched")
        XCTAssertNotNil(same.undoState, "the prompt may still have changed, so Undo stays")
    }

    func testUndoGoesBackToEverythingBeforeTheSend() throws {
        let previous = state()
        let earlier = RecipeSession.LoadRecord(provenance: "From recipe \u{201C}Harbor\u{201D}", state: previous)
        let (toast, load) = RecipeSession.afterSend(from: "Project Browser", previous: previous,
                                                    after: state(steps: 8, model: "sd_xl_base_1.0_f16.ckpt"),
                                                    previousLoad: earlier, sent: sent("a harbor at dusk"))
        let undo = try XCTUnwrap(toast.undoState)
        XCTAssertTrue(RecipeDiff.changes(from: undo, to: previous).isEmpty)
        XCTAssertEqual(toast.undoLoad?.provenance, earlier.provenance)
        XCTAssertEqual(toast.undoSent?.prompt, "a harbor at dusk")
        XCTAssertEqual(load.provenance, "Sent from Project Browser")
        XCTAssertEqual(load.state.config.steps, 8)
    }

    func testSentFieldsPutBackThePromptsAndTheSource() {
        let vm = GenerateViewModel()
        let before = NSImage(size: NSSize(width: 8, height: 8))
        vm.prompt = "a lighthouse"
        vm.negativePrompt = "blurry"
        vm.sourceImage = before
        let snapshot = RecipeSession.SentFields(of: vm)

        vm.prompt = "a fox"
        vm.negativePrompt = ""
        vm.sourceImage = NSImage(size: NSSize(width: 4, height: 4))
        snapshot.restore(to: vm)

        XCTAssertEqual(vm.prompt, "a lighthouse")
        XCTAssertEqual(vm.negativePrompt, "blurry")
        XCTAssertTrue(vm.sourceImage === before)
    }
}
