import XCTest
@testable import Tanque_Studio

/// Pins the ledger's JSONL file: round trips, output patches folding onto their rows,
/// a torn last line, compaction, and configs written by an older or newer build.
/// Every test works in its own temp folder — never the app's container.
@MainActor
final class RenderLedgerStoreTests: XCTestCase {

    private var folder: URL!
    private var store: RenderLedgerStore!

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("RenderLedgerStoreTests-\(UUID().uuidString)", isDirectory: true)
        store = RenderLedgerStore(folder: folder)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private func row(_ label: String = "Generate", thumbnail: String? = nil,
                     startedAt: Date = Date(timeIntervalSince1970: 1_800_000_000)) -> LedgerRow {
        LedgerRow(
            id: UUID(), surface: .generate, label: label,
            startedAt: startedAt, finishedAt: startedAt.addingTimeInterval(22.5),
            server: "localhost:7859", presetName: "Tanque2 (DT+ bridge)",
            asked: RenderAsked(model: "krea_2_turbo_q6p.ckpt", width: 1024, height: 1024, steps: 8, numFrames: 1,
                               isVideo: false, batchSize: 1, batchCount: 1, hiresFix: false, hasSource: false,
                               hasMask: false, seed: 7, loraCount: 0),
            outcome: .images(count: 1, width: 1024, height: 1024), modelListed: true,
            stages: [StageSpan(name: "textEncoding", start: 0.2, duration: 1.1, events: 1),
                     StageSpan(name: "sampling", start: 1.3, duration: 19.0, events: 8)],
            prompt: "a lighthouse", negativePrompt: "", configJSON: "{}", thumbnail: thumbnail)
    }

    func testAppendThenLoadRoundTrips() throws {
        let a = row("first"), b = row("second")
        try store.append(RenderLedgerStore.encode(.row(a)))
        try store.append(RenderLedgerStore.encode(.row(b)))
        let loaded = store.load()
        XCTAssertEqual(loaded, [a, b])
        XCTAssertEqual(loaded[0].duration, 22.5, accuracy: 0.001)
    }

    func testOutputLinesFoldOntoTheirRow() throws {
        let a = row()
        try store.append(RenderLedgerStore.encode(.row(a)))
        try store.append(RenderLedgerStore.encode(.output(id: a.id, path: "/tmp/out.png")))
        try store.append(RenderLedgerStore.encode(.output(id: a.id, path: "/tmp/out.png")))   // duplicate
        try store.append(RenderLedgerStore.encode(.output(id: UUID(), path: "/tmp/orphan.png")))
        XCTAssertEqual(store.load().first?.outputs, ["/tmp/out.png"])
    }

    /// A crash mid-append leaves half a line. It must cost that line, not the ledger.
    func testATornLastLineIsSkipped() throws {
        let a = row()
        try store.append(RenderLedgerStore.encode(.row(a)))
        try store.append(Data("{\"row\":{\"id\":\"trunc".utf8))
        XCTAssertEqual(store.load(), [a])
    }

    func testNoFileLoadsEmpty() {
        XCTAssertEqual(store.load(), [])
    }

    func testCompactionKeepsTheNewestAndRemovesOrphanThumbnails() throws {
        var rows: [LedgerRow] = []
        for i in 0..<5 {
            let r = row("r\(i)", thumbnail: "t\(i).jpg")
            rows.append(r)
            _ = store.writeThumbnail(Data([0xFF]), id: r.id)   // named by id, so orphans by construction…
            try Data([0xFF]).write(to: store.thumbnailURL("t\(i).jpg"))   // …and these are the referenced ones
        }
        let kept = try store.compact(rows, cap: 2)
        XCTAssertEqual(kept.map(\.label), ["r3", "r4"])
        XCTAssertEqual(store.load().map(\.label), ["r3", "r4"])
        let left = try FileManager.default.contentsOfDirectory(atPath: store.thumbsFolder.path).sorted()
        XCTAssertEqual(left, ["t3.jpg", "t4.jpg"])
    }

    /// A row's config is read back exactly when it decodes, and key by key when a later
    /// build added or renamed a field — the Render Queue's tolerant path.
    func testConfigReadsBackExactlyOrTolerantly() throws {
        var config = DrawThingsGenerationConfig()
        config.model = "z_image_turbo_1.0_q6p.ckpt"
        config.steps = 9
        config.seed = 1234
        var exact = row()
        exact.configJSON = String(data: try JSONEncoder().encode(config), encoding: .utf8)!
        let back = RenderLedger.config(for: exact)
        XCTAssertEqual(back.model, "z_image_turbo_1.0_q6p.ckpt")
        XCTAssertEqual(back.steps, 9)
        XCTAssertEqual(back.seed, 1234)

        var drifted = row()
        drifted.configJSON = #"{"model":"wan_2.2_q6p.ckpt","steps":30,"someFutureField":true}"#
        let tolerant = RenderLedger.config(for: drifted)
        XCTAssertEqual(tolerant.model, "wan_2.2_q6p.ckpt")
        XCTAssertEqual(tolerant.steps, 30)
    }
}
