import XCTest
import TanqueLoopsCore
@testable import Tanque_Studio

/// Score this clip, phase 0: a TanqueLoops loop rendered and repeated to a
/// clip's length. Every timing assertion compares against the core's own
/// `renderMono`, so these tests pin *our* repeat logic, not the synth.
final class LoopScoreSourceTests: XCTestCase {

    private var scratch: URL!
    private let rate = LoopScoreSource.sampleRate
    /// "dusk loop 04": 112 bpm, chain A A B D. At 48 kHz a bar is 102,857.14
    /// samples, deliberately not a whole number, so seam rounding is exercised.
    private let demo = LoopDocument.demo

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("loopscore-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratch)
    }

    private func pass(_ source: ExportSource) -> [Float] {
        LoopRenderer.renderMono(document: demo, source: source, normalize: false, sampleRate: rate)
    }

    // MARK: — Render and repeat

    func testLengthMatchesTheClipExactly() {
        for duration in [0.5, 4.84, 7.3, 30.0] {
            let out = LoopScoreSource.render(document: demo, source: .chain, duration: duration)
            XCTAssertEqual(out.count, Int((duration * rate).rounded()), "duration \(duration)")
        }
    }

    func testOnePassMatchesTheCoreRendererSampleForSample() {
        let passSeconds = LoopScoreSource.passSeconds(document: demo, source: .chain)
        let out = LoopScoreSource.render(document: demo, source: .chain, duration: passSeconds,
                                         fadeOut: 0, normalize: false)
        let reference = pass(.chain)
        XCTAssertGreaterThan(out.count, 0)
        XCTAssertEqual(out, Array(reference.prefix(out.count)))
    }

    func testTheTailRingsIntoTheNextPassInsteadOfBeingCut() {
        let source = ExportSource.pattern(.A)
        let one = pass(source)
        let passSeconds = LoopScoreSource.passSeconds(document: demo, source: source)
        let seam = Int((passSeconds * rate).rounded())
        let tail = one.count - seam
        XCTAssertGreaterThan(tail, Int(0.5 * rate), "renderer should append a ~0.6 s tail")
        // The control: if the tail were silent, this test could pass with a cut seam.
        XCTAssertGreaterThan(one[seam..<one.count].reduce(0) { max($0, abs($1)) }, 0.001)

        let out = LoopScoreSource.render(document: demo, source: source, duration: passSeconds * 2,
                                         fadeOut: 0, normalize: false)
        for i in 0..<tail {
            XCTAssertEqual(out[seam + i], 0 + one[seam + i] + one[i], "sample \(i) past the seam")
            if out[seam + i] != 0 + one[seam + i] + one[i] { break }
        }
        // And the second pass is otherwise just the first pass again.
        XCTAssertEqual(out[(seam + tail)...], one[tail..<(out.count - seam)])
    }

    func testSeamsDoNotDriftOverManyPasses() {
        let source = ExportSource.pattern(.A)
        let one = pass(source)
        let passSeconds = LoopScoreSource.passSeconds(document: demo, source: source)
        let out = LoopScoreSource.render(document: demo, source: source, duration: passSeconds * 12,
                                         fadeOut: 0, normalize: false)
        // The 11th seam sits where its own exact time rounds to, not at 11 × a
        // rounded pass length, which would be 2 samples late by now.
        let seam = Int((11 * passSeconds * rate).rounded())
        let tail = one.count - Int((passSeconds * rate).rounded())
        let probe = tail + 1_000   // past the previous tail, so only this pass sounds
        XCTAssertEqual(out[seam + probe], one[probe])
    }

    func testStartBarBeginsMidLoopWithThePreviousTailSounding() {
        let bar = LoopScoreSource.barSeconds(bpm: demo.bpm)
        let full = LoopScoreSource.render(document: demo, source: .chain, duration: bar * 6,
                                          fadeOut: 0, normalize: false)
        let fromBar2 = LoopScoreSource.render(document: demo, source: .chain, duration: bar * 3,
                                              startBar: 2, fadeOut: 0, normalize: false)
        let offset = Int((2 * bar * rate).rounded())
        XCTAssertEqual(fromBar2, Array(full[offset..<(offset + fromBar2.count)]))
    }

    func testNormalizesOnceAfterRepeatingAndFadesToSilence() {
        let out = LoopScoreSource.render(document: demo, source: .chain, duration: 20)
        let peak = out.reduce(0) { max($0, abs($1)) }
        XCTAssertEqual(peak, LoopRenderer.normalizeTarget, accuracy: 0.0001)
        XCTAssertEqual(out.last, 0)
        XCTAssertLessThan(abs(out[out.count - Int(0.05 * rate)]), peak * 0.11)
    }

    func testTrackIsA48kStereoWAVOfTheClipLength() {
        let audio = LoopScoreSource.track(document: demo, source: .chain, duration: 5)
        XCTAssertEqual(audio.channels, 2)
        XCTAssertEqual(audio.sampleRate, 48_000)
        XCTAssertEqual(String(decoding: audio.wav.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertEqual(audio.wav.count, 44 + 240_000 * 2 * 2)
    }

    // MARK: — Library

    private func write(_ text: String, as name: String) throws -> URL {
        let url = scratch.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    private var library: LoopScoreSource {
        LoopScoreSource(folder: scratch.appendingPathComponent("Loops", isDirectory: true))
    }

    func testImportCopiesALoopIntoTheLibraryAndListsIt() throws {
        let url = scratch.appendingPathComponent("dusk-loop-04.tanque.json")
        try demo.jsonData().write(to: url)

        let item = try library.importLoop(from: url)
        XCTAssertEqual(item.url.lastPathComponent, "dusk-loop-04.tanque.json")
        XCTAssertEqual(item.document, demo)
        XCTAssertEqual(try Data(contentsOf: item.url), try Data(contentsOf: url), "copied byte for byte")

        let listing = library.list()
        XCTAssertEqual(listing.items.map(\.document.name), ["dusk loop 04"])
        XCTAssertEqual(listing.refused, [])
    }

    func testReimportingIsIdempotentButANameClashIsNumbered() throws {
        let url = scratch.appendingPathComponent("dusk-loop-04.tanque.json")
        try demo.jsonData().write(to: url)
        let first = try library.importLoop(from: url)
        XCTAssertEqual(try library.importLoop(from: url).url, first.url)

        var changed = demo
        changed.bpm = 90
        try changed.jsonData().write(to: url)
        let second = try library.importLoop(from: url)
        XCTAssertEqual(second.url.lastPathComponent, "dusk-loop-04 2.tanque.json")
        XCTAssertEqual(library.list().items.count, 2)
    }

    func testAMalformedFileIsRefusedByName() throws {
        let url = try write("this is not json", as: "broken.tanque.json")
        XCTAssertThrowsError(try library.importLoop(from: url)) {
            XCTAssertEqual($0 as? LoopScoreError, .notALoop("broken.tanque.json"))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.folder.path + "/broken.tanque.json"))
    }

    func testAnyJSONThatWouldPlaySilenceIsRefused() throws {
        // The core's lenient import accepts this as a blank "imported loop".
        let url = try write("{}", as: "package.json")
        XCTAssertNoThrow(try LoopDocument.importing(Data("{}".utf8)))
        XCTAssertThrowsError(try library.importLoop(from: url)) {
            XCTAssertEqual($0 as? LoopScoreError, .silent("package.json"))
        }
    }

    func testAFileDroppedStraightIntoTheFolderIsListedAsRefused() throws {
        try FileManager.default.createDirectory(at: library.folder, withIntermediateDirectories: true)
        try Data("nope".utf8).write(to: library.folder.appendingPathComponent("junk.tanque.json"))
        try demo.jsonData().write(to: library.folder.appendingPathComponent("good.tanque.json"))
        let listing = library.list()
        XCTAssertEqual(listing.items.count, 1)
        XCTAssertEqual(listing.refused, ["junk.tanque.json"])
    }

    // MARK: — Metadata

    func testALoopRoundTripsThroughTheMetadataJSON() throws {
        var edited = demo
        edited.kit = Kit.glass.id
        let record = LoopScoreSource.Record(document: edited, source: .pattern(.B), startBar: 2)
        let json = try record.json()

        let back = try XCTUnwrap(LoopScoreSource.Record.from(json: json))
        XCTAssertEqual(back, record)
        XCTAssertEqual(back.loop, edited)
        XCTAssertEqual(back.exportSource, .pattern(.B))
        XCTAssertEqual(back.part, "pattern B")
        XCTAssertTrue(json.contains("\"source\":\"tanqueloops\""))

        // The point of carrying the loop: the soundtrack re-renders identically.
        XCTAssertEqual(
            LoopScoreSource.render(document: back.loop, source: back.exportSource!, duration: 3, startBar: back.startBar),
            LoopScoreSource.render(document: edited, source: .pattern(.B), duration: 3, startBar: 2))
    }
}
