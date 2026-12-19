import XCTest
@testable import Tanque_Studio

/// Pins how an axis's text box becomes values: one per line as before, and a line
/// of `---` between multi-paragraph prompts in Prompt and Negative Prompt axes.
@MainActor
final class RenderQueueAxisTextTests: XCTestCase {

    func testOnePerLineIsUnchanged() {
        let text = "a lighthouse\n\n  a harbour at dusk  \na fishing boat"
        XCTAssertEqual(RenderQueueAxisText.values(from: text, kind: .prompt),
                       ["a lighthouse", "a harbour at dusk", "a fishing boat"])
        XCTAssertEqual(RenderQueueAxisText.values(from: "20\n30", kind: .steps), ["20", "30"])
    }

    func testSeparatorKeepsParagraphsInsideOnePrompt() {
        let text = """
        A lighthouse on a cliff.

        Storm light, long exposure.
        ---
        A harbour at dusk.
        Boats returning.
        """
        XCTAssertEqual(RenderQueueAxisText.values(from: text, kind: .prompt), [
            "A lighthouse on a cliff.\n\nStorm light, long exposure.",
            "A harbour at dusk.\nBoats returning."])
    }

    func testSeparatorLinesTolerateSpacesAndSkipEmptyValues() {
        let text = "---\none\n  ---  \n\n---\ntwo\n---\n"
        XCTAssertEqual(RenderQueueAxisText.values(from: text, kind: .negativePrompt), ["one", "two"])
    }

    func testOnlyPromptAxesUseTheSeparator() {
        XCTAssertTrue(RenderQueueAxisText.usesSeparator("a\n---\nb", kind: .prompt))
        XCTAssertFalse(RenderQueueAxisText.usesSeparator("a\n---\nb", kind: .model))
        XCTAssertEqual(RenderQueueAxisText.values(from: "a\n---\nb", kind: .sampler), ["a", "---", "b"])
        // A dash inside a line is just text.
        XCTAssertFalse(RenderQueueAxisText.usesSeparator("a --- b", kind: .prompt))
    }

    func testLoRASetsKeepEveryLine() {
        XCTAssertEqual(RenderQueueAxisText.values(from: "a@0.5\n\nb@1", kind: .loraSet), ["a@0.5", "", "b@1"])
    }

    func testTextRoundTrips() {
        let multi = ["One.\n\nTwo.", "Three."]
        let text = RenderQueueAxisText.text(from: multi, kind: .prompt)
        XCTAssertEqual(text, "One.\n\nTwo.\n---\nThree.")
        XCTAssertEqual(RenderQueueAxisText.values(from: text, kind: .prompt), multi)

        let single = ["a", "b"]
        XCTAssertEqual(RenderQueueAxisText.text(from: single, kind: .prompt), "a\nb")
        XCTAssertEqual(RenderQueueAxisText.values(from: "a\nb", kind: .prompt), single)
    }

    func testIdeasAppendInTheBoxsMode() {
        XCTAssertEqual(RenderQueueAxisText.appending(["x", "y"], to: "", kind: .prompt), "x\ny")
        XCTAssertEqual(RenderQueueAxisText.appending(["x"], to: "a\nb", kind: .prompt), "a\nb\nx")
        XCTAssertEqual(RenderQueueAxisText.appending(["x", "y"], to: "A.\n\nB.\n---\nC.", kind: .prompt),
                       "A.\n\nB.\n---\nC.\n---\nx\n---\ny")
    }
}
