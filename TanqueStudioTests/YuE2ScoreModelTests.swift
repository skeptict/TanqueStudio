import XCTest
import AVFoundation
@testable import Tanque_Studio

/// Score this clip, phase 2: the YuE2 side of the sheet, against a stubbed
/// server. Never touches AppSettings.shared (it shares Ned's real settings).
@MainActor
final class YuE2ScoreModelTests: XCTestCase {

    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("YuE2ScoreModelTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratch)
    }

    // MARK: — Fixtures

    /// Routes requests by method and path; records them.
    final class Server: @unchecked Sendable {
        private let lock = NSLock()
        private var routes: [String: (Int, Data)] = [:]
        private(set) var sent: [(String, String, [String: Any]?)] = []

        func on(_ method: String, _ path: String, _ status: Int, _ body: String) {
            routes["\(method) \(path)"] = (status, Data(body.utf8))
        }
        func on(_ method: String, _ path: String, data: Data) {
            routes["\(method) \(path)"] = (200, data)
        }

        func transport(_ request: URLRequest) throws -> (Data, URLResponse) {
            lock.lock(); defer { lock.unlock() }
            let url = request.url!
            let method = request.httpMethod ?? "GET"
            let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            sent.append((method, url.path, body))
            guard let (status, data) = routes["\(method) \(url.path)"] else { throw URLError(.cannotConnectToHost) }
            return (data, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    private func job(_ id: String, status: String) -> String {
        #"{"id":"\#(id)","kind":"create","status":"\#(status)","seed":777,"params":{"style":"warm pad, 70 BPM","lyrics":"x","title":null},"title":"kite (ab12cd34)","created_at":"x","error":null,"timing":{"e2e":60.0,"audio_seconds":10.0},"progress":null,"artifacts":{"audio":\#(status == "done")},"position":0,"take":{"track_id":"t1","project_id":"p1","track_name":"kite (ab12cd34)"}}"#
    }

    private func flac(seconds: Double) throws -> Data {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let frames = AVAudioFrameCount(seconds * 48_000)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for i in 0..<Int(frames) {
            buffer.floatChannelData![0][i] = 0.3 * Float(sin(2 * .pi * 440 * Double(i) / 48_000))
            buffer.floatChannelData![1][i] = buffer.floatChannelData![0][i]
        }
        let url = scratch.appendingPathComponent("song.flac")
        do {
            let file = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatFLAC, AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 24])
            try file.write(from: buffer)
        }
        return try Data(contentsOf: url)
    }

    private final class Saved: @unchecked Sendable { var ids: [String] = [] }

    private func model(server: Server, projectID: String = "", saved: Saved = Saved(),
                       lines: @escaping YuE2Client.LineStream = { _ in throw URLError(.networkConnectionLost) })
        -> YuE2ScoreModel {
        let store = YuE2ScoreModel.Store(address: "", projectID: projectID,
                                         saveProjectID: { saved.ids.append($0) })
        return YuE2ScoreModel(clipDuration: 2, clipPrompt: "a kite over dunes", trackName: "kite (ab12cd34)",
                              store: store, makeClient: { _ in
            YuE2Client(baseURL: URL(string: "http://127.0.0.1:8765")!,
                       transport: { try server.transport($0) }, lines: lines)
        })
    }

    private func song(seconds: Double) -> YuE2ScoreModel.Song {
        let count = Int(seconds * 48_000)
        let job = try! JSONDecoder.yue2.decode(YuE2Job.self, from: Data(self.job("c7f1c2c16e604b78", status: "done").utf8))
        return .init(job: job, stereo: ScoreFitter.Stereo(mono: (0..<count).map { Float($0) / Float(count) }))
    }

    private func waitUntil(_ condition: @MainActor () -> Bool, timeout: Double = 5) async {
        let end = Date().addingTimeInterval(timeout)
        while !condition() && Date() < end { try? await Task.sleep(for: .milliseconds(20)) }
    }

    // MARK: — The excerpt

    func testTheLabelNamesTheJobAndTheSpan() {
        let model = model(server: Server())
        XCTAssertEqual(model.label, "no YuE2 score yet")
        model.setSong(song(seconds: 47))
        model.start = 42
        XCTAssertEqual(model.label, "YuE2 score (job c7f1c2c1, 0:42–0:44)")
    }

    func testAStartTooLateIsMovedBackAndNudgesStopAtTheEnd() {
        let model = model(server: Server())
        model.setSong(song(seconds: 10))
        model.start = 9
        XCTAssertEqual(model.effectiveStart, 8)
        model.start = 0
        model.nudge(by: 5)
        XCTAssertEqual(model.start, 5)
        model.nudge(by: 5)
        XCTAssertEqual(model.start, 8)
        XCTAssertEqual(model.excerpt()?.count, 96_000)
    }

    func testTheRecordCarriesWhatIsNeededToReCutTheScore() {
        let model = model(server: Server())
        model.setSong(song(seconds: 47))
        model.start = 5
        let record = model.record
        XCTAssertEqual(record["source"] as? String, "yue2")
        XCTAssertEqual(record["jobID"] as? String, "c7f1c2c16e604b78")
        XCTAssertEqual(record["seed"] as? Int, 777)
        XCTAssertEqual(record["style"] as? String, "warm pad, 70 BPM")
        XCTAssertEqual(record["start"] as? Double, 5)
        XCTAssertEqual(record["duration"] as? Double, 2)
        XCTAssertEqual(record["server"] as? String, "http://127.0.0.1:8765")
    }

    func testABadSeedBlocksGenerating() {
        let model = model(server: Server())
        XCTAssertFalse(model.canGenerate)
        model.style = "warm pad"
        XCTAssertTrue(model.canGenerate)
        model.seedText = "12x"
        XCTAssertFalse(model.canGenerate)
        model.seedText = "42"
        XCTAssertTrue(model.canGenerate)
        XCTAssertEqual(model.pinnedSeed, 42)
    }

    // MARK: — Generate, end to end against the stub

    func testGenerateFilesATakeOnTheClipsTrackAndLoadsTheSong() async throws {
        let server = Server()
        server.on("GET", "/api/projects", 200, #"{"projects":[{"id":"p1","name":"Tanque Studio scores"}]}"#)
        server.on("GET", "/api/projects/p1", 200,
                  #"{"project":{"id":"p1","name":"Tanque Studio scores","tracks":[{"id":"t1","project_id":"p1","name":"kite (ab12cd34)"}]}}"#)
        server.on("POST", "/api/jobs", 201, #"{"job":\#(job("j1", status: "queued"))}"#)
        server.on("GET", "/api/songs/j1/audio.flac", data: try flac(seconds: 3))
        let done = job("j1", status: "done")
        let lines: YuE2Client.LineStream = { _ in
            AsyncThrowingStream { c in
                c.yield("event: done"); c.yield(#"data: {"job":\#(done)}"#); c.finish()
            }
        }
        let saved = Saved()
        let model = model(server: server, saved: saved, lines: lines)
        model.style = "warm pad, 70 BPM"
        model.generate()
        await waitUntil { !model.isWorking && model.song != nil || model.error != nil }

        XCTAssertNil(model.error)
        XCTAssertEqual(model.song?.job.id, "j1")
        XCTAssertEqual(model.song?.stereo.count, 144_000)
        XCTAssertEqual(saved.ids, ["p1"], "the found project id is cached")
        let submit = server.sent.first { $0.0 == "POST" && $0.1 == "/api/jobs" }
        XCTAssertEqual(submit?.2?["track_id"] as? String, "t1", "the clip's existing track is reused")
        XCTAssertNil((submit?.2?["params"] as? [String: Any])?["seed"])
        XCTAssertFalse(server.sent.contains { $0.0 == "POST" && $0.1 == "/api/projects/p1/tracks" })
    }

    func testAFailedJobIsReportedNotLoaded() async {
        let server = Server()
        server.on("GET", "/api/projects/p1", 200, #"{"project":{"id":"p1","name":"Tanque Studio scores","tracks":[]}}"#)
        server.on("POST", "/api/projects/p1/tracks", 201, #"{"track":{"id":"t2","project_id":"p1","name":"kite (ab12cd34)"}}"#)
        server.on("POST", "/api/jobs", 201, #"{"job":\#(job("j2", status: "queued"))}"#)
        let failed = job("j2", status: "failed")
        let lines: YuE2Client.LineStream = { _ in
            AsyncThrowingStream { c in c.yield("event: done"); c.yield(#"data: {"job":\#(failed)}"#); c.finish() }
        }
        let model = model(server: server, projectID: "p1", lines: lines)
        model.style = "x"
        model.generate()
        await waitUntil { !model.isWorking }
        XCTAssertNil(model.song)
        XCTAssertEqual(model.error, "YuE2 job j2 ended failed.")
    }

    func testOnlyStageEventsMoveTheStatusLine() async throws {
        let server = Server()
        server.on("GET", "/api/projects/p1", 200, #"{"project":{"id":"p1","name":"Tanque Studio scores","tracks":[{"id":"t1","project_id":"p1","name":"kite (ab12cd34)"}]}}"#)
        server.on("POST", "/api/jobs", 201, #"{"job":\#(job("j3", status: "queued"))}"#)
        // A stream that never ends, so the job stays running while we look.
        let lines: YuE2Client.LineStream = { _ in AsyncThrowingStream { _ in } }
        let model = model(server: server, projectID: "p1", lines: lines)
        model.style = "x"
        model.generate()
        await waitUntil { model.runningJobID != nil }
        let decode = { (json: String) in try JSONDecoder.yue2.decode(YuE2Progress.self, from: Data(json.utf8)) }
        model.show(try decode(#"{"type":"stage","stage":"plan","label":"Planning score","completed":927,"total":null,"unit":"tokens","status":"running"}"#))
        XCTAssertEqual(model.stage, "Planning score · 927 tokens")
        model.show(try decode(#"{"type":"token","stage":null,"label":null,"completed":null,"total":null}"#))
        model.show(try decode(#"{"type":"abc","stage":null,"label":null,"text":"X:1"}"#))
        XCTAssertEqual(model.stage, "Planning score · 927 tokens")
        model.show(try decode(#"{"type":"stage","stage":"synthesize","label":"Synthesizing","completed":3,"total":8,"unit":"steps"}"#))
        XCTAssertEqual(model.stage, "Synthesizing")
        XCTAssertEqual(model.fraction, 0.375)
        model.stopWaiting()
    }

    // MARK: — In the sheet

    func testTheSheetExportsTheExcerptWithTheYuE2Record() {
        let yue2 = model(server: Server())
        let sheet = ScoreClipModel(frameCount: 50, fps: 25, drawThingsAudio: nil,
                                   library: LoopScoreSource(folder: scratch.appendingPathComponent("Loops")),
                                   yue2: yue2)
        XCTAssertEqual(sheet.source, .yue2, "with no loops, the sheet opens on YuE2")
        XCTAssertFalse(sheet.hasScore)
        XCTAssertNil(sheet.soundtrack())
        yue2.setSong(song(seconds: 47))
        let soundtrack = sheet.soundtrack()
        XCTAssertEqual(soundtrack?.label, "YuE2 score (job c7f1c2c1, 0:00–0:02)")
        XCTAssertEqual(soundtrack?.record["source"] as? String, "yue2")
        XCTAssertEqual(soundtrack?.audio.sampleRate, 48_000)
        // 16-bit stereo WAV: 44-byte header + 2 s × 48 kHz × 2 ch × 2 bytes.
        XCTAssertEqual(soundtrack?.audio.wav.count, 44 + 96_000 * 4)
    }
}

private extension JSONDecoder {
    static var yue2: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }
}
