import XCTest
@testable import Tanque_Studio

/// Pins `RenderVerdict.evaluate`, the asked-vs-got check every render in the app goes
/// through. Each case is one way Draw Things can quietly hand back something other
/// than what was asked for — or one way a naive check would cry wolf.
@MainActor
final class RenderLedgerVerdictTests: XCTestCase {

    private func asked(model: String = "krea_2_turbo_q6p.ckpt", width: Int = 1024, height: Int = 1024,
                       frames: Int = 1, isVideo: Bool = false, batchSize: Int = 1, batchCount: Int = 1) -> RenderAsked {
        RenderAsked(model: model, width: width, height: height, steps: 8, numFrames: frames, isVideo: isVideo,
                    batchSize: batchSize, batchCount: batchCount, hiresFix: false, hasSource: false,
                    hasMask: false, seed: 42, loraCount: 0)
    }

    private func kinds(_ v: RenderVerdict) -> [RenderFlag.Kind] { v.flags.map(\.kind) }

    // MARK: Stills

    func testOneStillForOneAskedIsOK() {
        let v = RenderVerdict.evaluate(asked: asked(), outcome: .images(count: 1, width: 1024, height: 1024),
                                       modelListed: true)
        XCTAssertEqual(v.status, .ok)
        XCTAssertEqual(v.summary, "ok")
        XCTAssertTrue(v.flags.isEmpty)
    }

    /// The substitution signature on record (2026-09-07): 1 asked, 9 returned.
    func testExtraStillsAreFlagged() {
        let v = RenderVerdict.evaluate(asked: asked(), outcome: .images(count: 9, width: 1024, height: 1024),
                                       modelListed: true)
        XCTAssertEqual(v.status, .flagged)
        XCTAssertEqual(kinds(v), [.extraImages])
    }

    func testBatchSizeTimesCountIsTheExpectation() {
        let a = asked(batchSize: 2, batchCount: 2)
        XCTAssertEqual(RenderVerdict.evaluate(asked: a, outcome: .images(count: 4, width: 1024, height: 1024),
                                              modelListed: nil).status, .ok)
        XCTAssertEqual(kinds(RenderVerdict.evaluate(asked: a, outcome: .images(count: 3, width: 1024, height: 1024),
                                                    modelListed: nil)), [.fewerImages])
    }

    /// The trap behind "771 of 798": a still model whose config carries a frame count
    /// must not be judged as a clip.
    func testAFrameCountOnAStillModelIsNotAClipCheck() {
        let a = asked(frames: 14, isVideo: false)
        let v = RenderVerdict.evaluate(asked: a, outcome: .images(count: 1, width: 1024, height: 1024), modelListed: true)
        XCTAssertEqual(v.status, .ok)
    }

    // MARK: Clips

    func testShortClipIsFlagged() {
        let a = asked(model: "ltx_2_19b_q6p.ckpt", frames: 121, isVideo: true)
        let v = RenderVerdict.evaluate(asked: a, outcome: .images(count: 97, width: 1024, height: 1024), modelListed: true)
        XCTAssertEqual(v.status, .flagged)
        XCTAssertEqual(kinds(v), [.shortClip])
        XCTAssertEqual(v.summary, "short clip")
        XCTAssertTrue(v.flags[0].text.contains("97 of 121"))
    }

    func testFullClipIsOK() {
        let a = asked(model: "wan_2.2_q6p.ckpt", frames: 81, isVideo: true)
        XCTAssertEqual(RenderVerdict.evaluate(asked: a, outcome: .images(count: 81, width: 1024, height: 1024),
                                              modelListed: true).status, .ok)
    }

    /// Draw Things floors an off-grid frame count: 120 on LTX comes back as 113.
    /// That's the grid, not a short render — but it's worth a note.
    func testOffGridFrameCountRoundsDownWithoutAFlag() {
        let a = asked(model: "ltx_2_19b_q6p.ckpt", frames: 120, isVideo: true)
        let v = RenderVerdict.evaluate(asked: a, outcome: .images(count: 113, width: 1024, height: 1024), modelListed: true)
        XCTAssertEqual(v.status, .ok)
        XCTAssertEqual(v.notes.count, 1)
        XCTAssertTrue(v.notes[0].contains("113"))
    }

    func testFrameGridMinimums() {
        XCTAssertEqual(DTFrameGrid.minimumFrames(asked: 121), 121)
        XCTAssertEqual(DTFrameGrid.minimumFrames(asked: 120), 113)
        XCTAssertEqual(DTFrameGrid.minimumFrames(asked: 81), 81)
        XCTAssertEqual(DTFrameGrid.minimumFrames(asked: 25), 25)
        XCTAssertEqual(DTFrameGrid.minimumFrames(asked: 1), 1)
        XCTAssertEqual(DTFrameGrid.minimumFrames(asked: 0), 1)
    }

    // MARK: Size

    func testSizeMismatchIsFlagged() {
        let v = RenderVerdict.evaluate(asked: asked(), outcome: .images(count: 1, width: 512, height: 512), modelListed: true)
        XCTAssertEqual(kinds(v), [.sizeMismatch])
    }

    /// Draw Things floors to a multiple of 64; that alone isn't a mismatch.
    func testSixtyFourFlooringIsNotAMismatch() {
        let a = asked(width: 1000, height: 1000)
        XCTAssertEqual(RenderVerdict.evaluate(asked: a, outcome: .images(count: 1, width: 960, height: 960),
                                              modelListed: true).status, .ok)
    }

    // MARK: Model list

    func testUnlistedModelAloneIsAMaybe() {
        let v = RenderVerdict.evaluate(asked: asked(), outcome: .images(count: 1, width: 1024, height: 1024), modelListed: false)
        XCTAssertEqual(v.status, .flagged)
        XCTAssertEqual(kinds(v), [.modelUnlisted])
    }

    /// An unknown list (never fetched, or empty) must never read as "not listed".
    func testUnknownModelListNeverFlags() {
        let v = RenderVerdict.evaluate(asked: asked(), outcome: .images(count: 1, width: 1024, height: 1024), modelListed: nil)
        XCTAssertEqual(v.status, .ok)
    }

    func testUnlistedPlusExtraImagesIsLikelySubstituted() {
        let v = RenderVerdict.evaluate(asked: asked(), outcome: .images(count: 9, width: 1024, height: 1024), modelListed: false)
        XCTAssertEqual(kinds(v), [.likelySubstituted, .extraImages, .modelUnlisted])
        XCTAssertEqual(v.summary, "likely substituted")
    }

    // MARK: No result

    func testEmptyResultFails() {
        let v = RenderVerdict.evaluate(asked: asked(), outcome: .empty, modelListed: true)
        XCTAssertEqual(v.status, .failed)
        XCTAssertEqual(kinds(v), [.empty])
        XCTAssertTrue(v.status.needsAttention)
    }

    func testTimeoutNamesTheStage() {
        let v = RenderVerdict.evaluate(asked: asked(),
                                       outcome: .timedOut(allowanceSeconds: 300, stage: "textEncoding", idleSeconds: 301),
                                       modelListed: nil)
        XCTAssertEqual(v.status, .failed)
        XCTAssertEqual(kinds(v), [.timedOut])
        XCTAssertTrue(v.flags[0].text.contains("text encoding"))
        XCTAssertTrue(v.flags[0].text.contains("5m"))
    }

    func testErrorFailsAndCarriesTheMessage() {
        let v = RenderVerdict.evaluate(asked: asked(), outcome: .failed(message: "Connection refused"), modelListed: nil)
        XCTAssertEqual(v.status, .failed)
        XCTAssertEqual(v.flags.first?.text, "Connection refused")
    }

    /// Pressing Stop is not a defect and must not land under Flagged.
    func testCancelIsNotFlagged() {
        let v = RenderVerdict.evaluate(asked: asked(), outcome: .cancelled, modelListed: false)
        XCTAssertEqual(v.status, .cancelled)
        XCTAssertFalse(v.status.needsAttention)
        XCTAssertTrue(v.flags.isEmpty)
    }

    // MARK: Stage names

    func testBothProgressPathsParseToOneStageName() {
        XCTAssertEqual(RenderStageName.parse("sampling(step: 3)").name, "sampling")
        XCTAssertEqual(RenderStageName.parse("sampling(step: 3)").step, 3)
        let signpost = "sampling(DrawThingsClient.ImageGenerationSignpostProto.Sampling:\nstep: 12\n)"
        XCTAssertEqual(RenderStageName.parse(signpost).name, "sampling")
        XCTAssertEqual(RenderStageName.parse(signpost).step, 12)
        XCTAssertEqual(RenderStageName.parse("textEncoded(DrawThingsClient.ImageGenerationSignpostProto.TextEncoded:\n)").name,
                       "textEncoding")
        XCTAssertEqual(RenderStageName.parse("imageDecoding").name, "imageDecoding")
        XCTAssertNil(RenderStageName.parse("imageDecoding").step)
    }
}
