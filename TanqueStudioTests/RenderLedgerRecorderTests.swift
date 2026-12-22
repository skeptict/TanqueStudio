import XCTest
import AppKit
@testable import Tanque_Studio

/// Pins the recorder the funnel drives: begin → observe → finish gives the right row,
/// the bound ticket says who asked, and a save elsewhere links back to its render.
/// Uses its own in-memory ledger with an injected clock — never `RenderLedger.shared`.
@MainActor
final class RenderLedgerRecorderTests: XCTestCase {

    private final class Clock { var now = Date(timeIntervalSince1970: 1_800_000_000) }

    private func makeLedger(_ clock: Clock, store: RenderLedgerStore? = nil) -> RenderLedger {
        RenderLedger(store: store, now: { clock.now })
    }

    private func config(model: String = "krea_2_turbo_q6p.ckpt", frames: Int = 0) -> DrawThingsGenerationConfig {
        var c = DrawThingsGenerationConfig()
        c.model = model
        c.width = 512
        c.height = 512
        c.steps = 4
        c.numFrames = frames
        c.batchCount = 1
        c.batchSize = 1
        return c
    }

    private func begin(_ ledger: RenderLedger, _ config: DrawThingsGenerationConfig? = nil) -> LiveRender {
        ledger.begin(config: config ?? self.config(), prompt: "a lighthouse", host: "localhost", port: 7859,
                     presetName: "Tanque2", hasSource: false, hasMask: false, timeoutSeconds: 300)
    }

    private func image(_ w: Int, _ h: Int) -> NSImage {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let img = NSImage(size: NSSize(width: w, height: h))
        img.addRepresentation(rep)
        return img
    }

    func testUnseenAttentionIsNewFlagsUntilTheLedgerIsShown() {
        let clock = Clock()
        let ledger = makeLedger(clock)
        clock.now += 1; begin(ledger).finish(images: [])                  // nothing came back: flagged
        clock.now += 1; begin(ledger).finish(images: [image(512, 512)])   // as asked: ok
        XCTAssertEqual(ledger.unseenAttention.count, 1)

        clock.now += 1; ledger.markAttentionSeen()
        XCTAssertTrue(ledger.unseenAttention.isEmpty)

        clock.now += 1; begin(ledger).finishFailed("Draw Things closed the connection.")
        XCTAssertEqual(ledger.unseenAttention.map(\.label), ["Other"])
    }

    func testRowsLoadedFromDiskAreNeverNews() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("RenderLedgerUnseen-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = Clock()
        let first = makeLedger(clock, store: RenderLedgerStore(folder: folder))
        clock.now += 1; begin(first).finish(images: [])
        first.flush()

        clock.now += 60
        let relaunched = makeLedger(clock, store: RenderLedgerStore(folder: folder))
        let deadline = Date().addingTimeInterval(5)
        while !relaunched.isLoaded, Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(relaunched.isLoaded)
        XCTAssertEqual(relaunched.rows.count, 1)
        XCTAssertTrue(relaunched.unseenAttention.isEmpty)
    }

    func testClearForgetsFinishedRendersOnDiskButKeepsRunningOnes() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("RenderLedgerClear-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = Clock()
        let store = RenderLedgerStore(folder: folder)
        let ledger = makeLedger(clock, store: store)
        clock.now += 1; begin(ledger).finish(images: [image(512, 512)])
        let running = begin(ledger)
        ledger.flush()
        XCTAssertEqual(store.load().count, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.thumbsFolder.path).count, 1)

        try await ledger.clear()
        XCTAssertTrue(ledger.rows.isEmpty)
        XCTAssertTrue(store.load().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.thumbsFolder.path))

        clock.now += 1; running.finish(images: [image(512, 512)])
        ledger.flush()
        XCTAssertEqual(store.load().map(\.id), [running.id])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.thumbsFolder.path).count, 1)
        try await ledger.clear()   // again, and with nothing there
        try await ledger.clear()
        XCTAssertTrue(store.load().isEmpty)
    }

    /// Clearing before the file has loaded must not let the old rows back in.
    func testClearWinsOverRowsStillLoading() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("RenderLedgerClear-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = Clock()
        let first = makeLedger(clock, store: RenderLedgerStore(folder: folder))
        clock.now += 1; begin(first).finish(images: [])
        first.flush()

        let relaunched = makeLedger(clock, store: RenderLedgerStore(folder: folder))
        try await relaunched.clear()
        let deadline = Date().addingTimeInterval(5)
        while !relaunched.isLoaded, Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(relaunched.isLoaded)
        XCTAssertTrue(relaunched.rows.isEmpty)
    }

    func testStagesBecomeSpansWithDurations() {
        let clock = Clock()
        let ledger = makeLedger(clock)
        let entry = begin(ledger)
        XCTAssertEqual(ledger.live.count, 1)

        clock.now += 1;   entry.observe("textEncoding")
        clock.now += 2;   entry.observe("sampling(step: 1)")
        clock.now += 1;   entry.observe("sampling(step: 2)")
        clock.now += 1;   entry.observe("sampling(step: 2)")     // a repeat is not progress
        clock.now += 1;   entry.observe("imageDecoding")
        XCTAssertEqual(entry.stage, "imageDecoding")
        clock.now += 0.5; entry.finish(images: [image(512, 512)])

        XCTAssertTrue(ledger.live.isEmpty)
        let row = try! XCTUnwrap(ledger.rows.first)
        XCTAssertEqual(row.stages.map(\.name), ["textEncoding", "sampling", "imageDecoding"])
        XCTAssertEqual(row.stages.map(\.events), [1, 2, 1])
        XCTAssertEqual(row.stages[0].duration, 2, accuracy: 0.001)
        XCTAssertEqual(row.stages[1].duration, 3, accuracy: 0.001)
        XCTAssertEqual(row.stages[2].duration, 0.5, accuracy: 0.001)
        XCTAssertEqual(row.duration, 6.5, accuracy: 0.001)
        XCTAssertEqual(row.outcome, .images(count: 1, width: 512, height: 512))
        XCTAssertEqual(row.verdict.status, .ok)
        XCTAssertEqual(row.server, "localhost:7859")
        XCTAssertEqual(row.presetName, "Tanque2")
    }

    func testIdleTimeCountsFromTheLastChange() {
        let clock = Clock()
        let ledger = makeLedger(clock)
        let entry = begin(ledger)
        clock.now += 3; entry.observe("textEncoding")
        clock.now += 10; entry.observe("textEncoding")          // same description: still idle
        XCTAssertEqual(entry.idleSeconds(at: clock.now), 10, accuracy: 0.001)
    }

    func testTheBoundTicketSaysWhoAsked() async {
        let ledger = makeLedger(Clock())
        let ticket = RenderTicket(surface: .renderQueue, label: "Render Queue · 3 of 5", remaining: 2)
        let entry = await ticket.run { begin(ledger) }
        XCTAssertEqual(entry.id, ticket.id)
        XCTAssertEqual(entry.ticket.label, "Render Queue · 3 of 5")
        XCTAssertEqual(entry.ticket.remaining, 2)
        entry.finish(images: [])
        XCTAssertEqual(ledger.rows.first?.surface, .renderQueue)
        XCTAssertEqual(ledger.rows.first?.outcome, .empty)
    }

    func testNoTicketRecordsAsOther() {
        let ledger = makeLedger(Clock())
        let entry = begin(ledger)
        entry.finishFailed("boom")
        XCTAssertEqual(ledger.rows.first?.surface, .other)
        XCTAssertEqual(ledger.rows.first?.label, "Other")
    }

    /// The funnel's `defer` calls `finishIfOpen` after an arm already finished: one row only.
    func testOnlyTheFirstFinishCounts() {
        let ledger = makeLedger(Clock())
        let entry = begin(ledger)
        entry.finishCancelled()
        entry.finishIfOpen()
        entry.finishFailed("late")
        XCTAssertEqual(ledger.rows.count, 1)
        XCTAssertEqual(ledger.rows.first?.outcome, .cancelled)
    }

    func testFinishIfOpenLeavesAFailedRow() {
        let ledger = makeLedger(Clock())
        begin(ledger).finishIfOpen()
        XCTAssertEqual(ledger.rows.first?.verdict.status, .failed)
    }

    func testTimeoutRecordsTheStageItWentQuietIn() {
        let clock = Clock()
        let ledger = makeLedger(clock)
        let entry = begin(ledger)
        clock.now += 1; entry.observe("textEncoding")
        clock.now += 300; entry.finishTimedOut(allowanceSeconds: 300)
        XCTAssertEqual(ledger.rows.first?.outcome, .timedOut(allowanceSeconds: 300, stage: "textEncoding", idleSeconds: 300))
    }

    /// The client builds images with `NSImage(cgImage:size:)`, whose rep reports the
    /// backing scale: on a Retina Mac `pixelsWide` says 2304 for a 1152-wide render. The
    /// first real ledger row read "size differs" because of it.
    func testPixelSizeIsTheCGImageNotTheRepsBackingScale() {
        let ctx = CGContext(data: nil, width: 1152, height: 2048, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let img = NSImage(cgImage: ctx.makeImage()!, size: NSSize(width: 1152, height: 2048))
        let size = LiveRender.pixelSize(img)
        XCTAssertEqual(size.width, 1152)
        XCTAssertEqual(size.height, 2048)
    }

    func testAVideoModelWithNoFrameCountAsksForDrawThingsDefault() {
        let ledger = makeLedger(Clock())
        let entry = begin(ledger, config(model: "ltx_2_19b_q6p.ckpt", frames: 0))
        XCTAssertTrue(entry.asked.isVideo)
        XCTAssertEqual(entry.asked.numFrames, 14)
        let still = begin(ledger, config(frames: 0))
        XCTAssertFalse(still.asked.isVideo)
        XCTAssertEqual(still.asked.numFrames, 1)
    }

    func testModelListIsPerServerAndEmptyMeansUnknown() {
        let ledger = makeLedger(Clock())
        XCTAssertNil(ledger.modelListed("krea_2_turbo_q6p.ckpt", server: "localhost:7859"))
        ledger.noteModelList([DrawThingsModel(name: "Krea", filename: "krea_2_turbo_q6p.ckpt")], host: "localhost", port: 7859)
        XCTAssertEqual(ledger.modelListed("krea_2_turbo_q6p.ckpt", server: "localhost:7859"), true)
        XCTAssertEqual(ledger.modelListed("nonsense.ckpt", server: "localhost:7859"), false)
        XCTAssertNil(ledger.modelListed("krea_2_turbo_q6p.ckpt", server: "neds-macbook-pro:7859"))
        ledger.noteModelList([], host: "localhost", port: 7859)
        XCTAssertNil(ledger.modelListed("nonsense.ckpt", server: "localhost:7859"))

        ledger.noteModelList([DrawThingsModel(name: "Krea", filename: "krea_2_turbo_q6p.ckpt")], host: "localhost", port: 7859)
        let entry = begin(ledger, config(model: "nonsense.ckpt"))
        entry.finish(images: [image(512, 512)])
        XCTAssertEqual(ledger.rows.first?.verdict.summary, "model not listed")
    }

    /// Generate, the Render Queue and a later manual Save all go through
    /// `ImageStorageManager.createAndInsert`, which reports here: the same image
    /// instance links the file to its render; any other image is ignored.
    func testASaveOfTheRendersImageLinksItsOutput() {
        let ledger = makeLedger(Clock())
        let entry = begin(ledger)
        let first = image(512, 512)
        entry.finish(images: [first])
        ledger.noteSaved(image(512, 512), path: "/tmp/someone-else.png")
        ledger.noteSaved(first, path: "/tmp/render.png")
        XCTAssertEqual(ledger.rows.first?.outputs, ["/tmp/render.png"])
    }

    func testRowsPersistToTheStoreAndReload() {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("RenderLedgerRecorderTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = RenderLedgerStore(folder: folder)

        let ledger = makeLedger(Clock(), store: store)
        let entry = begin(ledger)
        let first = image(64, 64)
        entry.finish(images: [first])
        ledger.attachOutput(entry.id, path: "/tmp/a.png")
        ledger.flush()

        let reloaded = store.load()
        XCTAssertEqual(reloaded.count, 1)
        XCTAssertEqual(reloaded.first?.id, entry.id)
        XCTAssertEqual(reloaded.first?.outputs, ["/tmp/a.png"])
        let thumb = try! XCTUnwrap(reloaded.first?.thumbnail)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.thumbnailURL(thumb).path))
    }
}
