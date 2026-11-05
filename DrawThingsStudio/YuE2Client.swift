//
//  YuE2Client.swift
//  TanqueStudio
//
//  Score this clip (Docs/yue2-score-clip-spec.md): talks to YuE2 Studio, the
//  local song generator, over its HTTP + SSE API (YuE2-Studio/docs/API.md).
//  It submits instrumental scores, follows their progress, cancels them,
//  downloads the audio and files them in the "Tanque Studio scores" project.
//
//  It never deletes YuE2 jobs or songs.
//

import Foundation

nonisolated enum YuE2Error: LocalizedError, Equatable {
    /// The server didn't answer at all (stopped, wrong address).
    case unreachable(String)
    /// The server answered with its `{"error": {"code", "message"}}` body.
    case server(status: Int, code: String, message: String)
    /// The server answered with something this client can't read.
    case badResponse(String)

    static let startCommand = "launchctl kickstart gui/$(id -u)/com.tanque.yue2-studio"

    var errorDescription: String? {
        switch self {
        case .unreachable(let address):
            "YuE2 Studio isn’t answering at \(address). If it runs on this Mac, start it with: \(Self.startCommand)"
        case .server(let status, let code, let message):
            code == "engine_unavailable"
                ? "YuE2’s engine isn’t ready (\(message))."
                : "YuE2 refused the request (\(status) \(code)): \(message)"
        case .badResponse(let what):
            "YuE2 sent something unexpected: \(what)"
        }
    }
}

// MARK: - Models (only the fields Tanque Studio reads; unknown keys are ignored)

nonisolated struct YuE2Status: Decodable, Equatable, Sendable {
    struct Engine: Decodable, Equatable, Sendable { var state: String }
    struct Models: Decodable, Equatable, Sendable { var present: Bool }
    struct Queue: Decodable, Equatable, Sendable { var queued: Int; var running: String? }
    var engine: Engine
    var models: Models
    var queue: Queue
    var version: String?

    var summary: String {
        var text = models.present ? "models present, engine \(engine.state)" : "models MISSING"
        if queue.running != nil || queue.queued > 0 {
            text += ", \(queue.running == nil ? 0 : 1) running, \(queue.queued) queued"
        }
        if let version { text += " (v\(version))" }
        return text
    }
}

nonisolated struct YuE2Progress: Decodable, Equatable, Sendable {
    var type: String
    var stage: String?
    var label: String?
    var completed: Int?
    var total: Int?
    var unit: String?
    var status: String?
    var message: String?
}

nonisolated struct YuE2Job: Decodable, Equatable, Sendable, Identifiable {
    struct Params: Decodable, Equatable, Sendable {
        var style: String?
        var lyrics: String?
        var title: String?
    }
    struct Timing: Decodable, Equatable, Sendable {
        var e2e: Double?
        var audioSeconds: Double?
    }
    struct Artifacts: Decodable, Equatable, Sendable { var audio: Bool }
    struct Take: Decodable, Equatable, Sendable {
        var trackId: String
        var projectId: String
        var trackName: String
    }

    var id: String
    var kind: String
    var status: String
    var seed: Int
    var title: String?
    var params: Params?
    var createdAt: String?
    var error: String?
    var timing: Timing?
    var progress: YuE2Progress?
    var artifacts: Artifacts?
    var position: Int?
    var take: Take?

    var isTerminal: Bool { ["done", "failed", "cancelled"].contains(status) }
    var hasAudio: Bool { status == "done" && artifacts?.audio == true }
}

nonisolated struct YuE2Project: Decodable, Equatable, Sendable {
    var id: String
    var name: String
    /// Only in `GET /api/projects/{id}`; the list omits it.
    var tracks: [YuE2Track]?
}

nonisolated struct YuE2Track: Decodable, Equatable, Sendable {
    var id: String
    var projectId: String
    var name: String
}

nonisolated enum YuE2Event: Equatable, Sendable {
    case progress(YuE2Progress)
    case done(YuE2Job)
}

/// Turns the lines of a `GET /api/jobs/{id}/events` stream into events.
///
/// Each frame is `event: <name>` then one `data: <single-line JSON>` line. The
/// event is dispatched on its data line rather than on the blank line that
/// ends it, because line readers such as `URLSession.AsyncBytes.lines` drop
/// blank lines. Comments (`: keepalive`) and unknown event names are skipped.
nonisolated struct YuE2EventParser {
    private var event = "message"

    mutating func feed(_ line: String) throws -> YuE2Event? {
        if line.hasPrefix(":") || line.isEmpty { return nil }
        if line.hasPrefix("event:") {
            event = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
            return nil
        }
        guard line.hasPrefix("data:") else { return nil }
        let data = Data(line.dropFirst(5).trimmingCharacters(in: .whitespaces).utf8)
        defer { event = "message" }
        switch event {
        case "progress":
            return .progress(try YuE2Client.decode(YuE2Progress.self, from: data))
        case "done":
            struct Done: Decodable { var job: YuE2Job }
            return .done(try YuE2Client.decode(Done.self, from: data).job)
        default:
            return nil
        }
    }
}

// MARK: - Client

actor YuE2Client {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)
    typealias LineStream = @Sendable (URLRequest) async throws -> AsyncThrowingStream<String, Error>

    static let defaultAddress = "http://127.0.0.1:8765"
    static let scoresProjectName = "Tanque Studio scores"
    /// Section tags only: YuE2 renders a lyric with no sung lines as an instrumental.
    static let instrumentalLyrics = "[Intro]\n\n[Verse]\n\n[Outro]\n"

    let baseURL: URL
    private let transport: Transport
    private let lines: LineStream

    init(baseURL: URL,
         transport: @escaping Transport = { try await URLSession.shared.data(for: $0) },
         lines: @escaping LineStream = YuE2Client.urlSessionLines) {
        self.baseURL = baseURL
        self.transport = transport
        self.lines = lines
    }

    /// Accepts "127.0.0.1:8765" as well as a full URL.
    static func url(from address: String) -> URL? {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { text = defaultAddress }
        if !text.contains("://") { text = "http://" + text }
        while text.hasSuffix("/") { text.removeLast() }
        guard let url = URL(string: text), url.host != nil else { return nil }
        return url
    }

    // MARK: Requests

    func status() async throws -> YuE2Status {
        try await get("/api/status")
    }

    /// The body of a score submission. Separate so tests can check it exactly.
    static func scoreBody(style: String, seed: Int?, trackID: String?, title: String?) -> [String: Any] {
        var params: [String: Any] = ["style": style, "lyrics": instrumentalLyrics, "cot": "full"]
        if let seed { params["seed"] = seed }
        if let title, !title.isEmpty { params["title"] = title }
        var body: [String: Any] = ["kind": "create", "preset": "fast", "params": params]
        if let trackID { body["track_id"] = trackID }
        return body
    }

    func submitScore(style: String, seed: Int?, trackID: String?, title: String?) async throws -> YuE2Job {
        struct Reply: Decodable { var job: YuE2Job }
        let body = Self.scoreBody(style: style, seed: seed, trackID: trackID, title: title)
        return try await send("POST", "/api/jobs", body: body, as: Reply.self).job
    }

    func job(_ id: String) async throws -> YuE2Job {
        struct Reply: Decodable { var job: YuE2Job }
        return try await get("/api/jobs/\(id)", as: Reply.self).job
    }

    /// Finished takes in a project, newest first.
    func finishedScores(projectID: String, limit: Int = 100) async throws -> [YuE2Job] {
        struct Reply: Decodable { var jobs: [YuE2Job] }
        let query = "?status=done&project=\(projectID)&limit=\(limit)"
        return try await get("/api/jobs" + query, as: Reply.self).jobs
    }

    func cancel(_ id: String) async throws -> YuE2Job {
        struct Reply: Decodable { var job: YuE2Job }
        return try await send("POST", "/api/jobs/\(id)/cancel", body: nil, as: Reply.self).job
    }

    func audioFLAC(_ id: String) async throws -> Data {
        let (data, response) = try await perform(request("GET", "/api/songs/\(id)/audio.flac"))
        try Self.check(data, response)
        return data
    }

    /// The scores project: the cached id if it still exists, else the project
    /// with that name, else a new one.
    func scoresProject(cachedID: String?) async throws -> YuE2Project {
        struct One: Decodable { var project: YuE2Project }
        struct List: Decodable { var projects: [YuE2Project] }
        if let cachedID, !cachedID.isEmpty {
            do { return try await get("/api/projects/\(cachedID)", as: One.self).project }
            catch YuE2Error.server(404, _, _) { /* deleted in YuE2: look it up by name */ }
        }
        let projects = try await get("/api/projects", as: List.self).projects
        if let found = projects.first(where: { $0.name == Self.scoresProjectName }) { return found }
        let body: [String: Any] = [
            "name": Self.scoresProjectName,
            "description": "Scores made for clips by Tanque Studio. One track per clip; each score is a take."
        ]
        return try await send("POST", "/api/projects", body: body, as: One.self).project
    }

    /// The clip's track in the scores project: the existing one with that name,
    /// so scoring a clip again adds a take rather than a second track.
    func scoreTrack(projectID: String, name: String) async throws -> YuE2Track {
        struct One: Decodable { var project: YuE2Project }
        let project = try await get("/api/projects/\(projectID)", as: One.self).project
        if let track = project.tracks?.first(where: { $0.name == name }) { return track }
        return try await createTrack(projectID: projectID, name: name)
    }

    func createTrack(projectID: String, name: String) async throws -> YuE2Track {
        struct Reply: Decodable { var track: YuE2Track }
        let trimmed = String(name.prefix(200))
        return try await send("POST", "/api/projects/\(projectID)/tracks",
                              body: ["name": trimmed.isEmpty ? "Clip" : trimmed], as: Reply.self).track
    }

    // MARK: Waiting

    /// Follows a job until it ends, reporting each progress event. Uses the
    /// event stream; if that drops before `done`, polls every 3 s instead.
    func waitUntilFinished(_ id: String,
                           onProgress: @Sendable (YuE2Progress) -> Void,
                           onPosition: @Sendable (Int) -> Void = { _ in }) async throws -> YuE2Job {
        do {
            for try await event in events(id) {
                switch event {
                case .progress(let progress): onProgress(progress)
                case .done(let job): return job
                }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Stream failed: fall through to polling.
        }
        while true {
            try Task.checkCancellation()
            let current = try await job(id)
            if current.isTerminal { return current }
            if let position = current.position { onPosition(position) }
            if let progress = current.progress { onProgress(progress) }
            try await Task.sleep(for: .seconds(3))
        }
    }

    func events(_ id: String) -> AsyncThrowingStream<YuE2Event, Error> {
        let request = request("GET", "/api/jobs/\(id)/events")
        let lines = self.lines
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var parser = YuE2EventParser()
                    for try await line in try await lines(request) {
                        if let event = try parser.feed(line) {
                            continuation.yield(event)
                            if case .done = event { break }
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static let urlSessionLines: LineStream = { request in
        var request = request
        request.timeoutInterval = 60 * 60
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw YuE2Error.server(status: http.statusCode, code: "http_\(http.statusCode)", message: "event stream refused")
        }
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await line in bytes.lines { continuation.yield(line) }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Plumbing

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do { return try decoder.decode(type, from: data) }
        catch { throw YuE2Error.badResponse("\(T.self): \(error)") }
    }

    /// Throws the server's own error for any non-2xx answer.
    static func check(_ data: Data, _ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw YuE2Error.badResponse("not HTTP") }
        guard !(200..<300).contains(http.statusCode) else { return }
        struct Envelope: Decodable { struct Body: Decodable { var code: String; var message: String }; var error: Body }
        if let envelope = try? JSONDecoder().decode(Envelope.self, from: data) {
            throw YuE2Error.server(status: http.statusCode, code: envelope.error.code, message: envelope.error.message)
        }
        throw YuE2Error.server(status: http.statusCode, code: "http_\(http.statusCode)",
                               message: String(decoding: data.prefix(200), as: UTF8.self))
    }

    private func request(_ method: String, _ path: String) -> URLRequest {
        var request = URLRequest(url: URL(string: baseURL.absoluteString + path)!)
        request.httpMethod = method
        request.timeoutInterval = 30
        return request
    }

    private func perform(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do { return try await transport(request) }
        catch let error as URLError where [.cannotConnectToHost, .cannotFindHost, .timedOut,
                                           .networkConnectionLost, .notConnectedToInternet].contains(error.code) {
            throw YuE2Error.unreachable(baseURL.absoluteString)
        }
    }

    private func get<T: Decodable>(_ path: String, as type: T.Type = T.self) async throws -> T {
        try await send("GET", path, body: nil, as: type)
    }

    private func send<T: Decodable>(_ method: String, _ path: String, body: [String: Any]?, as type: T.Type) async throws -> T {
        var request = request(method, path)
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        }
        let (data, response) = try await perform(request)
        try Self.check(data, response)
        return try Self.decode(type, from: data)
    }
}
