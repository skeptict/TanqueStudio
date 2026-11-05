import XCTest
@testable import Tanque_Studio

/// Score this clip, phase 2: the YuE2 Studio client against a stubbed transport.
/// The JSON fixtures are cut from real responses of YuE2 Studio 0.1.0
/// (see YuE2-Studio/docs/API.md for the contract).
final class YuE2ClientTests: XCTestCase {

    // MARK: — Stub

    /// Answers requests from a script and records what was sent.
    final class Stub: @unchecked Sendable {
        struct Sent { var method: String; var path: String; var body: [String: Any]? }
        private let lock = NSLock()
        private var replies: [(Int, String)]
        private(set) var sent: [Sent] = []

        init(_ replies: [(Int, String)]) { self.replies = replies }

        func transport(_ request: URLRequest) throws -> (Data, URLResponse) {
            lock.lock(); defer { lock.unlock() }
            let url = request.url!
            let path = url.path + (url.query.map { "?" + $0 } ?? "")
            let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            sent.append(Sent(method: request.httpMethod ?? "GET", path: path, body: body))
            guard !replies.isEmpty else { throw URLError(.cannotConnectToHost) }
            let (status, json) = replies.removeFirst()
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
            return (Data(json.utf8), response)
        }
    }

    private func client(_ stub: Stub, lines: YuE2Client.LineStream? = nil) -> YuE2Client {
        YuE2Client(baseURL: URL(string: "http://127.0.0.1:8765")!,
                   transport: { try stub.transport($0) },
                   lines: lines ?? { _ in throw URLError(.networkConnectionLost) })
    }

    private func job(_ id: String = "c7f1c2c16e604b78b3531f686dc8d72f", status: String = "queued",
                     position: String = "0", take: String = "null") -> String {
        """
        {"id":"\(id)","kind":"create","status":"\(status)","group_id":null,"parent_id":null,"preset":"fast",
         "precision":"8bit","ode_steps":8,"loras":[],"seed":1145241633,
         "params":{"style":"ambient synth pad, slow, warm","lyrics":"[Intro]\\n\\n[Verse]\\n\\n[Outro]\\n","cot":"full",
                   "seed":1145241633,"cfg_scale":null,"abc":null,"title":"Kite"},
         "title":"Kite","created_at":"2026-09-30T18:21:18.303Z","started_at":null,"finished_at":null,"error":null,
         "timing":{"plan":11.4,"semantic":18.1,"synthesize":27.3,"decode":4.0,"transcribe":null,"e2e":62.183,
                   "abc_tps":48.62,"semantic_tps":65.16,"audio_seconds":47.159},
         "truncated":null,"progress":null,"artifacts":{"audio":\(status == "done"),"score":false,"plan":false,
         "transcription":false,"hum":false},"position":\(position),"seq":1,"take":\(take)}
        """
    }

    // MARK: — Request bodies

    func testAScoreIsATagsOnlyFastCreateFiledOnItsTrack() {
        let body = YuE2Client.scoreBody(style: "ambient pad", seed: 42, trackID: "t1", title: "Kite")
        XCTAssertEqual(body["kind"] as? String, "create")
        XCTAssertEqual(body["preset"] as? String, "fast")
        XCTAssertEqual(body["track_id"] as? String, "t1")
        let params = body["params"] as? [String: Any]
        XCTAssertEqual(params?["style"] as? String, "ambient pad")
        XCTAssertEqual(params?["lyrics"] as? String, "[Intro]\n\n[Verse]\n\n[Outro]\n")
        XCTAssertEqual(params?["seed"] as? Int, 42)
        XCTAssertEqual(params?["title"] as? String, "Kite")
        XCTAssertEqual(params?["cot"] as? String, "full")
    }

    func testAnUnpinnedSeedIsLeftToTheServer() {
        let body = YuE2Client.scoreBody(style: "x", seed: nil, trackID: nil, title: nil)
        let params = body["params"] as? [String: Any]
        XCTAssertNil(params?["seed"])
        XCTAssertNil(params?["title"])
        XCTAssertNil(body["track_id"])
    }

    func testSubmitPostsTheBodyAndReadsTheQueuedJob() async throws {
        let take = #"{"track_id":"t1","project_id":"p1","track_name":"kite clip","project_name":"Tanque Studio scores","thumb":null,"stars":null,"note":"","added_at":"x","chosen":false}"#
        let stub = Stub([(201, #"{"job":\#(job(position: "2", take: take))}"#)])
        let job = try await client(stub).submitScore(style: "ambient pad", seed: nil, trackID: "t1", title: "Kite")
        XCTAssertEqual(stub.sent.first?.method, "POST")
        XCTAssertEqual(stub.sent.first?.path, "/api/jobs")
        XCTAssertEqual(stub.sent.first?.body?["track_id"] as? String, "t1")
        XCTAssertEqual(job.status, "queued")
        XCTAssertEqual(job.position, 2)
        XCTAssertEqual(job.seed, 1145241633)
        XCTAssertEqual(job.take?.trackId, "t1")
        XCTAssertEqual(job.params?.style, "ambient synth pad, slow, warm")
        XCTAssertEqual(job.timing?.audioSeconds, 47.159)
        XCTAssertFalse(job.isTerminal)
    }

    // MARK: — The scores project

    func testACachedProjectIdIsUsedWhenItStillExists() async throws {
        let stub = Stub([(200, #"{"project":{"id":"p1","name":"Tanque Studio scores","tracks":[]}}"#)])
        let project = try await client(stub).scoresProject(cachedID: "p1")
        XCTAssertEqual(project.id, "p1")
        XCTAssertEqual(stub.sent.map(\.path), ["/api/projects/p1"])
    }

    func testAMissingCachedProjectIsFoundByName() async throws {
        let stub = Stub([
            (404, #"{"error":{"code":"not_found","message":"unknown project"}}"#),
            (200, #"{"projects":[{"id":"a","name":"Album"},{"id":"p9","name":"Tanque Studio scores"}]}"#),
        ])
        let project = try await client(stub).scoresProject(cachedID: "gone")
        XCTAssertEqual(project.id, "p9")
        XCTAssertEqual(stub.sent.map(\.path), ["/api/projects/gone", "/api/projects"])
    }

    func testTheProjectIsCreatedWhenNoneHasTheName() async throws {
        let stub = Stub([
            (200, #"{"projects":[{"id":"a","name":"Album"}]}"#),
            (201, #"{"project":{"id":"new","name":"Tanque Studio scores","tracks":[]}}"#),
        ])
        let project = try await client(stub).scoresProject(cachedID: nil)
        XCTAssertEqual(project.id, "new")
        XCTAssertEqual(stub.sent.last?.method, "POST")
        XCTAssertEqual(stub.sent.last?.path, "/api/projects")
        XCTAssertEqual(stub.sent.last?.body?["name"] as? String, "Tanque Studio scores")
    }

    func testAClipsExistingTrackIsReused() async throws {
        let stub = Stub([(200, #"{"project":{"id":"p1","name":"Tanque Studio scores","tracks":[{"id":"t7","project_id":"p1","project_name":"Tanque Studio scores","name":"kite-clip","position":0,"chosen_job_id":null,"created_at":"x","takes":[],"chosen":null}]}}"#)])
        let track = try await client(stub).scoreTrack(projectID: "p1", name: "kite-clip")
        XCTAssertEqual(track.id, "t7")
        XCTAssertEqual(stub.sent.map(\.method), ["GET"])
    }

    func testANewClipGetsANewTrack() async throws {
        let stub = Stub([
            (200, #"{"project":{"id":"p1","name":"Tanque Studio scores","tracks":[]}}"#),
            (201, #"{"track":{"id":"t8","project_id":"p1","project_name":"Tanque Studio scores","name":"kite-clip","position":0,"chosen_job_id":null,"created_at":"x","takes":[]}}"#),
        ])
        let track = try await client(stub).scoreTrack(projectID: "p1", name: "kite-clip")
        XCTAssertEqual(track.id, "t8")
        XCTAssertEqual(stub.sent.last?.path, "/api/projects/p1/tracks")
        XCTAssertEqual(stub.sent.last?.body?["name"] as? String, "kite-clip")
    }

    func testFinishedScoresAreFilteredByProject() async throws {
        let stub = Stub([(200, #"{"jobs":[\#(job(status: "done", position: "null"))],"total":1}"#)])
        let jobs = try await client(stub).finishedScores(projectID: "p1")
        XCTAssertEqual(stub.sent.first?.path, "/api/jobs?status=done&project=p1&limit=100")
        XCTAssertEqual(jobs.count, 1)
        XCTAssertTrue(jobs[0].hasAudio)
    }

    // MARK: — Errors

    func testTheServersErrorBodyIsDecoded() async {
        let stub = Stub([(503, #"{"error":{"code":"engine_unavailable","message":"models missing"}}"#)])
        do {
            _ = try await client(stub).submitScore(style: "x", seed: nil, trackID: nil, title: nil)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? YuE2Error, .server(status: 503, code: "engine_unavailable", message: "models missing"))
            XCTAssertTrue(error.localizedDescription.contains("isn’t ready"))
        }
    }

    func testAStoppedServerSaysHowToStartIt() async {
        let stub = Stub([])
        do {
            _ = try await client(stub).status()
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? YuE2Error, .unreachable("http://127.0.0.1:8765"))
            XCTAssertTrue(error.localizedDescription.contains("launchctl kickstart"))
        }
    }

    func testAnAddressIsNormalised() {
        XCTAssertEqual(YuE2Client.url(from: "")?.absoluteString, "http://127.0.0.1:8765")
        XCTAssertEqual(YuE2Client.url(from: "192.168.1.2:8765/")?.absoluteString, "http://192.168.1.2:8765")
        XCTAssertEqual(YuE2Client.url(from: " https://studio.local ")?.absoluteString, "https://studio.local")
    }

    // MARK: — Progress

    func testTheEventStreamIsFramedAsTheContractSays() throws {
        var parser = YuE2EventParser()
        let progress = #"{"type":"stage","job_id":"j","ts":"t","stage":"semantic","label":"Planning","completed":1200,"total":null,"unit":"tokens","status":"running","phase":null,"tokens":null,"tps":65.1,"seconds":3.2,"text":null,"partial":null,"message":null}"#
        let lines = [
            "event: progress", "data: \(progress)", "",
            ": keepalive", "",
            "event: something-new", #"data: {"x":1}"#, "",
            "event: done", #"data: {"job":\#(job(status: "done", position: "null").replacingOccurrences(of: "\n", with: ""))}"#,
        ]
        let events = try lines.compactMap { try parser.feed($0) }
        XCTAssertEqual(events.count, 2)
        guard case .progress(let p) = events[0], case .done(let finished) = events[1] else {
            return XCTFail("wrong events: \(events)")
        }
        XCTAssertEqual(p.stage, "semantic")
        XCTAssertEqual(p.completed, 1200)
        XCTAssertNil(p.total)
        XCTAssertEqual(finished.status, "done")
    }

    func testWaitingFollowsTheStreamToDone() async throws {
        let done = job(status: "done", position: "null").replacingOccurrences(of: "\n", with: "")
        let lines: YuE2Client.LineStream = { _ in
            AsyncThrowingStream { c in
                c.yield("event: progress")
                c.yield(#"data: {"type":"stage","job_id":"j","ts":"t","stage":"decode","status":"running"}"#)
                c.yield("event: done")
                c.yield(#"data: {"job":\#(done)}"#)
                c.finish()
            }
        }
        let stages = Stages()
        let job = try await client(Stub([]), lines: lines).waitUntilFinished("j", onProgress: { stages.add($0.stage) })
        XCTAssertEqual(job.status, "done")
        XCTAssertEqual(stages.all, ["decode"])
    }

    func testWaitingFallsBackToPollingWhenTheStreamDrops() async throws {
        let stub = Stub([(200, #"{"job":\#(job(status: "done", position: "null"))}"#)])
        let job = try await client(stub).waitUntilFinished("c7f1c2c16e604b78b3531f686dc8d72f", onProgress: { _ in })
        XCTAssertEqual(job.status, "done")
        XCTAssertEqual(stub.sent.map(\.path), ["/api/jobs/c7f1c2c16e604b78b3531f686dc8d72f"])
    }

    final class Stages: @unchecked Sendable {
        private let lock = NSLock()
        private var stages: [String?] = []
        func add(_ s: String?) { lock.lock(); stages.append(s); lock.unlock() }
        var all: [String?] { lock.lock(); defer { lock.unlock() }; return stages }
    }
}
