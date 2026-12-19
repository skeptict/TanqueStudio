import XCTest
@testable import Tanque_Studio

/// Pins the activity strip's arithmetic: which past renders count as history, the
/// time-left estimate before, during and after sampling, the still-moving vs
/// no-progress line, and the collapsed strip's words.
final class RenderETATests: XCTestCase {

    private let server = "localhost:7859"

    private func asked(model: String = "krea_2_turbo_q6p.ckpt", width: Int = 1024, height: Int = 1024,
                       steps: Int = 8, batchSize: Int = 1, hiresFix: Bool = false, hasSource: Bool = false,
                       seed: Int = 42) -> RenderAsked {
        RenderAsked(model: model, width: width, height: height, steps: steps, numFrames: 1, isVideo: false,
                    batchSize: batchSize, batchCount: 1, hiresFix: hiresFix, hasSource: hasSource,
                    hasMask: false, seed: seed, loraCount: 0)
    }

    /// A finished 8-step render: 2s text encoding, 16s of sampling, 4s decoding.
    private func stages(sampling: Double = 16, decoding: Double = 4) -> [StageSpan] {
        [StageSpan(name: "textEncoding", start: 1, duration: 2, events: 1),
         StageSpan(name: "sampling", start: 3, duration: sampling, events: 8),
         StageSpan(name: "imageDecoding", start: 3 + sampling, duration: decoding, events: 1)]
    }

    private func row(_ asked: RenderAsked? = nil, duration: Double = 23, stages: [StageSpan]? = nil,
                     outcome: RenderOutcome = .images(count: 1, width: 1024, height: 1024),
                     server: String? = nil) -> LedgerRow {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        return LedgerRow(
            id: UUID(), surface: .renderQueue, label: "Render Queue",
            startedAt: start, finishedAt: start.addingTimeInterval(duration),
            server: server ?? self.server, presetName: nil, asked: asked ?? self.asked(),
            outcome: outcome, modelListed: true, stages: stages ?? self.stages(),
            prompt: "", negativePrompt: "", configJSON: "{}", thumbnail: nil)
    }

    private func history(_ durations: [Double]) -> RenderHistory {
        RenderHistory(samples: durations.map { RenderHistory.Sample(duration: $0, stages: stages()) })!
    }

    private var key: RenderHistoryKey { RenderHistoryKey(asked: asked(), server: server) }

    // MARK: History

    func testKeyIgnoresSeedButSplitsOnSizeStepsBatchHiresSourceAndServer() {
        XCTAssertEqual(RenderHistoryKey(asked: asked(seed: 1), server: server), key)
        for other in [asked(width: 1152), asked(steps: 30), asked(batchSize: 4),
                      asked(hiresFix: true), asked(hasSource: true), asked(model: "flux.ckpt")] {
            XCTAssertNotEqual(RenderHistoryKey(asked: other, server: server), key)
        }
        XCTAssertNotEqual(RenderHistoryKey(asked: asked(), server: "otherhost:7859"), key)
    }

    func testHistoryTakesMatchingFinishedRowsNewestFirstUpToTen() {
        var rows = [row(asked(width: 512)),                      // other size
                    row(outcome: .timedOut(allowanceSeconds: 300, stage: "sampling", idleSeconds: 300)),
                    row(outcome: .empty),
                    row(server: "otherhost:7859")]
        rows += (1...12).map { row(duration: Double($0)) }
        let history = RenderHistory.matching(key, in: rows)
        XCTAssertEqual(history?.samples.map(\.duration), (1...10).map(Double.init))
    }

    func testAFlaggedSizeStillCountsAsHistory() {
        let rows = [row(outcome: .images(count: 1, width: 2048, height: 2048))]
        XCTAssertEqual(RenderHistory.matching(key, in: rows)?.samples.count, 1)
    }

    func testNoMatchingRowsMeansNoHistory() {
        XCTAssertNil(RenderHistory.matching(key, in: [row(asked(width: 512))]))
        XCTAssertNil(RenderHistory.matching(key, in: []))
    }

    func testPercentilesInterpolate() {
        let h = history([10, 20, 30, 40, 50])
        XCTAssertEqual(h.median, 30)
        XCTAssertEqual(h.p25, 20)
        XCTAssertEqual(h.p75, 40)
        XCTAssertEqual(history([10, 20]).median, 15)
        XCTAssertEqual(history([7]).p75, 7)
    }

    func testStageFiguresFromHistory() {
        let h = history([23, 23])
        XCTAssertEqual(h.medianEvents("sampling"), 8)
        XCTAssertEqual(h.medianAfter("sampling"), 4)      // 23 − (3 + 16)
        XCTAssertEqual(h.longestQuiet(in: "textEncoding"), 2)
        XCTAssertEqual(h.longestQuiet(in: "sampling"), 2)  // 16s over 8 steps
        XCTAssertEqual(h.longestQuiet(in: ""), 1)          // the wait before the first report
        XCTAssertNil(h.medianAfter("secondPassSampling"))
    }

    // MARK: Time left

    private func progress(elapsed: Double, idle: Double = 0, stage: String, stages: [StageSpan],
                          timeout: Int = 300) -> RenderProgress {
        RenderProgress(elapsed: elapsed, idle: idle, stage: stage, stages: stages, timeoutSeconds: timeout)
    }

    func testNoHistoryNoEstimate() {
        let p = progress(elapsed: 5, stage: "textEncoding",
                         stages: [StageSpan(name: "textEncoding", start: 1, duration: 4, events: 1)])
        XCTAssertEqual(RenderETA.estimate(p, history: nil), .unknown)
        XCTAssertNil(RenderETA.words(.unknown))
    }

    func testBeforeSamplingIsTheUsualTotalLessElapsed() {
        let p = progress(elapsed: 3, stage: "textEncoding",
                         stages: [StageSpan(name: "textEncoding", start: 1, duration: 2, events: 1)])
        XCTAssertEqual(RenderETA.estimate(p, history: history([20, 23, 26])), .remaining(seconds: 20))
    }

    func testPastTheUsualTotalReadsLongerThanUsual() {
        let p = progress(elapsed: 40, idle: 39, stage: "",
                         stages: [])
        let estimate = RenderETA.estimate(p, history: history([20, 23, 26]))
        XCTAssertEqual(estimate, .overdue(usual: 23))
        XCTAssertEqual(RenderETA.words(estimate), "longer than usual (usually 23s)")
    }

    func testSamplingExtrapolatesThisRunsPace() {
        // Slower than history: 5 step reports 12s apart end to end, so 3s a step, the
        // last 1s ago. 3 of the usual 8 left × 3s − 1s idle, plus the usual 4s after = 12s.
        let p = progress(elapsed: 16, idle: 1, stage: "sampling",
                         stages: [StageSpan(name: "textEncoding", start: 1, duration: 2, events: 1),
                                  StageSpan(name: "sampling", start: 3, duration: 13, events: 5)])
        XCTAssertEqual(p.stepInterval, 3)
        XCTAssertEqual(RenderETA.estimate(p, history: history([23, 23, 23])), .remaining(seconds: 12))
    }

    func testOneSamplingStepIsNotYetAPace() {
        let p = progress(elapsed: 4, stage: "sampling",
                         stages: [StageSpan(name: "textEncoding", start: 1, duration: 2, events: 1),
                                  StageSpan(name: "sampling", start: 3, duration: 1, events: 1)])
        XCTAssertNil(p.stepInterval)
        XCTAssertEqual(RenderETA.estimate(p, history: history([23])), .remaining(seconds: 19))
    }

    func testAfterSlowSamplingOnlyTheTailIsLeft() {
        // Sampling ran 30s instead of 16, so elapsed (34) is already past the usual 23s,
        // but decoding has 4s usual and 1s spent: 3s left, not "longer than usual".
        let p = progress(elapsed: 34, stage: "imageDecoding",
                         stages: [StageSpan(name: "textEncoding", start: 1, duration: 2, events: 1),
                                  StageSpan(name: "sampling", start: 3, duration: 30, events: 8),
                                  StageSpan(name: "imageDecoding", start: 33, duration: 1, events: 1)])
        XCTAssertEqual(RenderETA.estimate(p, history: history([23])), .remaining(seconds: 3))
    }

    func testAPastDueTailIsFinishingUntilTheTotalIsPastUsualToo() {
        let stagesNow = [StageSpan(name: "sampling", start: 3, duration: 10, events: 8),
                         StageSpan(name: "imageDecoding", start: 13, duration: 6, events: 1)]
        XCTAssertEqual(RenderETA.estimate(progress(elapsed: 19, stage: "imageDecoding", stages: stagesNow),
                                          history: history([23])), .remaining(seconds: 0))
        XCTAssertEqual(RenderETA.words(.remaining(seconds: 0)), "finishing")
        let later = [StageSpan(name: "sampling", start: 3, duration: 10, events: 8),
                     StageSpan(name: "imageDecoding", start: 13, duration: 20, events: 1)]
        XCTAssertEqual(RenderETA.estimate(progress(elapsed: 33, stage: "imageDecoding", stages: later),
                                          history: history([23])), .overdue(usual: 23))
    }

    func testWords() {
        XCTAssertEqual(RenderETA.words(.remaining(seconds: 40)), "about 40s left")
        XCTAssertEqual(RenderETA.words(.remaining(seconds: 600)), "about 10m 00s left")
    }

    func testShortWordsForTheStrip() {
        XCTAssertEqual(RenderETA.shortWords(.unknown, elapsed: 12), "12s")
        XCTAssertEqual(RenderETA.shortWords(.remaining(seconds: 40), elapsed: 12), "40s left")
        XCTAssertEqual(RenderETA.shortWords(.remaining(seconds: 0.4), elapsed: 12), "finishing")
        XCTAssertEqual(RenderETA.shortWords(.overdue(usual: 23), elapsed: 40), "over usual")
        XCTAssertEqual(RenderETA.briefWords(.unknown, elapsed: 12), "12s")
        XCTAssertEqual(RenderETA.briefWords(.remaining(seconds: 40), elapsed: 12), "~40s")
        XCTAssertEqual(RenderETA.briefWords(.remaining(seconds: 0.4), elapsed: 12), "now")
        XCTAssertEqual(RenderETA.briefWords(.overdue(usual: 23), elapsed: 40), "over")
    }

    func testBarIsEmptyBeforeSamplingFullAfterAndStepsBetween() {
        let before = progress(elapsed: 3, stage: "textEncoding",
                              stages: [StageSpan(name: "textEncoding", start: 1, duration: 2, events: 1)])
        XCTAssertEqual(RenderETA.fraction(before, history: nil, askedSteps: 8), 0)

        let during = progress(elapsed: 8, stage: "sampling",
                              stages: [StageSpan(name: "sampling", start: 3, duration: 5, events: 2)])
        XCTAssertEqual(RenderETA.fraction(during, history: nil, askedSteps: 8), 0.25)
        // History says the server really runs 4 steps here (img2img, say): 2 of 4.
        let fewer = RenderHistory(samples: [.init(duration: 12, stages: [
            StageSpan(name: "sampling", start: 3, duration: 6, events: 4)])])!
        XCTAssertEqual(RenderETA.fraction(during, history: fewer, askedSteps: 8), 0.5)

        let after = progress(elapsed: 20, stage: "imageDecoding",
                             stages: [StageSpan(name: "sampling", start: 3, duration: 16, events: 8),
                                      StageSpan(name: "imageDecoding", start: 19, duration: 1, events: 1)])
        XCTAssertEqual(RenderETA.fraction(after, history: nil, askedSteps: 8), 1)
    }

    func testStageWords() {
        XCTAssertEqual(RenderETA.stageWords(stage: "textEncoding", step: nil, askedSteps: 30), "text encoding")
        XCTAssertEqual(RenderETA.stageWords(stage: "sampling", step: 12, askedSteps: 30), "sampling, step 12 of 30")
        XCTAssertEqual(RenderETA.stageWords(stage: "secondPassSampling", step: 4, askedSteps: 30),
                       "second pass: sampling, step 4")
        XCTAssertEqual(RenderETA.stageWords(stage: "", step: nil, askedSteps: 30), "waiting for Draw Things")
    }

    func testUsualRangeNeedsThreeRenders() {
        XCTAssertNil(RenderETA.usualRange(history([20, 30])))
        XCTAssertEqual(RenderETA.usualRange(history([20, 30, 40])), "usually 25s to 35s here")
        XCTAssertEqual(RenderETA.usualRange(history([22, 22, 22])), "usually 22s here")
    }

    // MARK: Still moving

    func testRecentProgressIsMoving() {
        let p = progress(elapsed: 10, idle: 3, stage: "textEncoding",
                         stages: [StageSpan(name: "textEncoding", start: 7, duration: 3, events: 1)])
        let health = RenderHealth.classify(p, history: nil)
        XCTAssertEqual(health, .moving(lastUpdate: 3))
        XCTAssertEqual(health.words, "Still moving · last update 3s ago")
        XCTAssertFalse(health.needsAttention)
    }

    func testASlowPaceWidensMovingToThreeSteps() {
        // 10s a step: 25s of quiet is still under 3 steps.
        let p = progress(elapsed: 58, idle: 25, stage: "sampling",
                         stages: [StageSpan(name: "sampling", start: 3, duration: 55, events: 4)])
        XCTAssertEqual(p.stepInterval, 10)
        XCTAssertEqual(RenderHealth.classify(p, history: nil), .moving(lastUpdate: 25))
    }

    func testQuietButWithinWhatTheStageTookBefore() {
        // Text encoding once took 2 minutes here; 45s of quiet is within that.
        let slow = RenderHistory(samples: [.init(duration: 150, stages: [
            StageSpan(name: "textEncoding", start: 1, duration: 120, events: 1)])])!
        let p = progress(elapsed: 46, idle: 45, stage: "textEncoding",
                         stages: [StageSpan(name: "textEncoding", start: 1, duration: 45, events: 1)])
        let health = RenderHealth.classify(p, history: slow)
        XCTAssertEqual(health, .withinPast(longest: 120))
        XCTAssertEqual(health.words, "Within what this stage has taken before (up to 2m 00s)")
    }

    func testPastBothSaysHowLongAndWhenItGivesUp() {
        let p = progress(elapsed: 241, idle: 240, stage: "textEncoding",
                         stages: [StageSpan(name: "textEncoding", start: 1, duration: 240, events: 1)])
        let health = RenderHealth.classify(p, history: history([23]))
        XCTAssertEqual(health.words, "No new progress for 4m 00s in text encoding · gives up at 5m 00s")
        XCTAssertTrue(health.needsAttention)
        XCTAssertFalse(health.words.lowercased().contains("stuck"))
    }

    func testSilenceBeforeAnyStageNamesDrawThings() {
        let p = progress(elapsed: 30, idle: 30, stage: "", stages: [])
        XCTAssertEqual(RenderHealth.classify(p, history: nil).words,
                       "No word from Draw Things for 30s · gives up at 5m 00s")
    }

    // MARK: The collapsed strip

    func testSummaryWordsAndVisibility() {
        let busy = RenderActivitySummary(remaining: [4], flagged: 2)
        XCTAssertTrue(busy.isVisible)
        XCTAssertEqual(busy.activityText, "1 running · 4 queued")
        XCTAssertEqual(busy.runningText, "1 running")
        XCTAssertEqual(busy.flaggedText, "2 flagged")
        XCTAssertEqual(busy.spoken, "1 render running, 4 queued, 2 flagged")

        let two = RenderActivitySummary(remaining: [0, 3], flagged: 0)
        XCTAssertEqual(two.activityText, "2 running · 3 queued")
        XCTAssertEqual(two.spoken, "2 renders running, 3 queued")

        let flaggedOnly = RenderActivitySummary(remaining: [], flagged: 1)
        XCTAssertTrue(flaggedOnly.isVisible)
        XCTAssertNil(flaggedOnly.activityText)
        XCTAssertNil(flaggedOnly.runningText)

        let idle = RenderActivitySummary(remaining: [], flagged: 0)
        XCTAssertFalse(idle.isVisible)
        XCTAssertEqual(idle.spoken, "No renders running")
    }
}
