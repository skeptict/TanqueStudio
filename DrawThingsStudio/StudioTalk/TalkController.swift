//
//  TalkController.swift
//  Tanque Studio
//
//  The running "talk to the studio" request: a sibling of AssistController with the same
//  rules — a generation counter so a late reply can't overwrite a newer one, a Stop that
//  cancels quietly, and an injectable `send` for tests. It only proposes; applying is the
//  bar's job, through the recipe drawer's own Replace.
//

import AppKit

@MainActor
@Observable
final class TalkController {

    /// The bar's controller. Lives past Focus Room's view, as Assist's does, so a request
    /// still running when you leave Generate is there when you come back.
    static let shared = TalkController()

    /// Which LLM to ask: the live LLM settings, and what to call them in an error.
    struct Endpoint {
        let provider: LLMProvider
        let baseURL: String
        let apiKey: String
        let model: String
        /// The preset's name, or "Ollama · host:port" for a hand-entered endpoint.
        let displayName: String

        /// Which server and model this is: what a failure is "about". The key is left
        /// out so it never sits in a view's change tracking.
        var identity: String { "\(provider.rawValue)|\(baseURL)|\(model)" }

        @MainActor
        static func live() -> Endpoint {
            let settings = AppSettings.shared
            let url = LLMPresets.effective(settings.llmBaseURL, settings.llmProvider)
            let name = settings.activeLLMPreset?.name
                ?? LLMPreset(name: "", provider: settings.llmProvider, baseURL: url).summary
            return Endpoint(provider: settings.llmProvider, baseURL: url, apiKey: settings.llmAPIKey,
                            model: settings.llmModelName, displayName: name)
        }
    }

    /// What one request sends. Snapshotted when it starts.
    struct Request {
        let systemPrompt: String
        let input: String
        let model: String
        let baseURL: String
        let provider: LLMProvider
        let apiKey: String
        let responseFormat: [String: Any]?
        /// The canvas image when the bar's eye is on; empty otherwise.
        var images: [NSImage] = []

        /// The same request with no `response_format`, for a server that refuses it. The
        /// image stays: that retry is about JSON mode, not about the picture.
        func withoutResponseFormat() -> Request {
            Request(systemPrompt: systemPrompt, input: input, model: model, baseURL: baseURL,
                    provider: provider, apiKey: apiKey, responseFormat: nil, images: images)
        }
    }

    /// A thinking model (qwen3-vl on an M4) spends 60–90 s reasoning before it answers,
    /// so URLSession's 60 s default cut real replies off. Stop is always there.
    static let requestTimeout: TimeInterval = 180

    /// Generate's settings and prompts at the moment of asking.
    struct Context {
        let current: RecipeState
        let prompt: String
        let negativePrompt: String
        /// What the canvas shows, sent with the words when the bar's eye is on.
        var image: NSImage? = nil
    }

    struct Failure: Equatable {
        let message: String
        /// The server didn't answer at all: the bar offers a Settings link.
        let unreachable: Bool
        /// The model can't take images: the bar offers Ask without the image, and Settings.
        var imageRejected = false
    }

    enum Phase {
        case idle
        case working(instruction: String)
        case proposal(StudioTalk.Proposal, instruction: String, context: Context)
        case failed(Failure)
    }

    private(set) var phase: Phase = .idle
    /// Whether the canvas bar is showing.
    var isOpen = false
    /// When the request in flight began, for the bar's elapsed seconds.
    private(set) var startedAt: Date?
    /// The bar's eye: send the canvas image with the next ask. Off by default and kept
    /// for the session only (an image costs time, many presets can't read one, and some
    /// vision models refuse adult content, so it is never a surprise).
    var looksAtCanvas = false
    /// Whether the ask in flight (or the last one) carried an image, for the working line.
    private(set) var isLookingNow = false
    /// What each endpoint's server says about reading images, by `Endpoint.identity`:
    /// true or false from Ollama's model capabilities, absent while unknown.
    private(set) var seesImages: [String: Bool] = [:]

    var isWorking: Bool { if case .working = phase { return true } else { return false } }

    /// The endpoint the last ask went to, so a failure can be dropped once the user
    /// points Talk somewhere else (Settings… and back) instead of naming the old model.
    @ObservationIgnored private var askedEndpoint: String?
    /// The last ask, for Ask without the image.
    @ObservationIgnored private var lastAsk: (instruction: String, context: Context, endpoint: Endpoint)?
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private let send: (Request) async throws -> String
    @ObservationIgnored private let checkImages: (Endpoint) async -> Bool?
    @ObservationIgnored private var checkedImages: Set<String> = []

    init(send: @escaping (Request) async throws -> String = TalkController.liveSend,
         checkImages: @escaping (Endpoint) async -> Bool? = TalkController.liveCheckImages) {
        self.send = send
        self.checkImages = checkImages
    }

    static func liveCheckImages(_ endpoint: Endpoint) async -> Bool? {
        await LLMService.seesImages(model: endpoint.model, baseURL: endpoint.baseURL,
                                    provider: endpoint.provider, apiKey: endpoint.apiKey)
    }

    /// Asks the server, once per endpoint, whether its model reads images. The bar calls
    /// it whenever the endpoint changes; a server that doesn't say leaves it unknown.
    @discardableResult
    func checkImageSupport(for endpoint: Endpoint) -> Task<Void, Never>? {
        let id = endpoint.identity
        guard !checkedImages.contains(id) else { return nil }
        checkedImages.insert(id)
        return Task { [weak self, checkImages] in
            let answer = await checkImages(endpoint)
            guard let self, let answer else { return }
            self.seesImages[id] = answer
        }
    }

    /// False only when the server said the model can't read images.
    func cannotSeeImages(_ endpoint: Endpoint) -> Bool { seesImages[endpoint.identity] == false }

    static func liveSend(_ request: Request) async throws -> String {
        try await LLMService.runOperation(
            systemPrompt: request.systemPrompt, input: request.input, model: request.model,
            baseURL: request.baseURL, provider: request.provider, apiKey: request.apiKey,
            images: request.images, responseFormat: request.responseFormat, timeout: requestTimeout)
    }

    /// Asks for a proposal. A run already in flight is stopped first: the newest request wins.
    @discardableResult
    func ask(_ instruction: String, context: Context, endpoint: Endpoint) -> Task<Void, Never>? {
        let text = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        stop()
        askedEndpoint = endpoint.identity
        lastAsk = (text, context, endpoint)
        isLookingNow = context.image != nil
        guard !endpoint.model.trimmingCharacters(in: .whitespaces).isEmpty else {
            phase = .failed(Failure(message: "No LLM model is picked for \(endpoint.displayName). Choose one in Settings.",
                                    unreachable: true))
            return nil
        }
        let request = Request(
            systemPrompt: StudioTalk.systemPrompt(current: context.current, prompt: context.prompt,
                                                  negativePrompt: context.negativePrompt,
                                                  lookingAtImage: context.image != nil),
            input: text, model: endpoint.model, baseURL: endpoint.baseURL,
            provider: endpoint.provider, apiKey: endpoint.apiKey,
            responseFormat: StudioTalk.responseFormat(for: endpoint.provider),
            images: context.image.map { [$0] } ?? [])

        generation += 1
        let run = generation
        phase = .working(instruction: text)
        startedAt = Date()

        let task = Task { [weak self, send] in
            let outcome: Result<String, Error>
            do {
                outcome = .success(try await Self.sendAllowingNoJSONMode(request, send: send))
            } catch { outcome = .failure(error) }
            guard let self, self.generation == run else { return }
            switch outcome {
            case .success(let reply):
                switch StudioTalk.parse(reply, current: context.current, prompt: context.prompt,
                                        negativePrompt: context.negativePrompt) {
                case .success(let proposal):
                    self.phase = .proposal(proposal, instruction: text, context: context)
                case .failure(let error):
                    self.phase = .failed(Failure(message: error.localizedDescription, unreachable: false))
                }
            case .failure(let error):
                if Self.isCancellation(error) {
                    self.phase = .idle
                } else {
                    self.phase = .failed(Self.failure(for: error, endpoint: endpoint))
                }
            }
            self.runTask = nil
        }
        runTask = task
        return task
    }

    /// Sends `request`; if it asked for JSON mode and the server answers 400, asks once
    /// more without it. A preset labelled Ollama can point at another OpenAI-compatible
    /// server ("Structured output is not supported"), and the system prompt already asks
    /// for JSON, which the parser finds even inside prose.
    ///
    /// With an image attached, `LLMService` reports any 400 as `modelRejectedImage`, so
    /// the two refusals look alike. JSON mode goes first, keeping the image; a second
    /// refusal is the image's, and reaches the user as "can't look at images".
    static func sendAllowingNoJSONMode(_ request: Request,
                                       send: (Request) async throws -> String) async throws -> String {
        do {
            return try await send(request)
        } catch where request.responseFormat != nil && isBadRequest(error) {
            try Task.checkCancellation()
            return try await send(request.withoutResponseFormat())
        }
    }

    private static func isBadRequest(_ error: Error) -> Bool {
        switch error {
        case LLMError.httpError(400), LLMError.modelRejectedImage: return true
        default: return false
        }
    }

    /// Asks the last request again with no image: after a model that can't take one.
    @discardableResult
    func askWithoutImage() -> Task<Void, Never>? {
        guard let last = lastAsk else { return nil }
        looksAtCanvas = false
        var context = last.context
        context.image = nil
        return ask(last.instruction, context: context, endpoint: last.endpoint)
    }

    /// Cancels the request in flight. Shows nothing afterwards.
    func stop() {
        generation += 1
        runTask?.cancel()
        runTask = nil
        if isWorking { phase = .idle }
    }

    /// Drops a proposal or error (Cancel, Esc, or after Apply).
    func dismiss() {
        stop()
        phase = .idle
    }

    /// Drops a failure about some other server or model than `endpoint`: the user has
    /// changed the LLM since, so the message no longer applies. A proposal is kept.
    func dropFailure(unlessFor endpoint: Endpoint) {
        guard case .failed = phase, askedEndpoint != endpoint.identity else { return }
        phase = .idle
    }

    private static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    static func failure(for error: Error, endpoint: Endpoint) -> Failure {
        if let url = error as? URLError {
            switch url.code {
            case .timedOut:
                return Failure(message: "\(endpoint.displayName) didn\u{2019}t answer within \(Int(requestTimeout / 60)) minutes. \u{201C}\(endpoint.model)\u{201D} may be loading or thinking at length \u{2014} try again, or a smaller model.",
                               unreachable: false)
            case .cannotConnectToHost, .cannotFindHost, .networkConnectionLost,
                 .notConnectedToInternet, .dnsLookupFailed, .badURL, .unsupportedURL:
                return Failure(message: "Can\u{2019}t reach \(endpoint.displayName). Is the server running?",
                               unreachable: true)
            default: break
            }
        }
        if case LLMError.httpError(404) = error {
            return Failure(message: "\(endpoint.displayName) answered 404 \u{2014} the model \u{201C}\(endpoint.model)\u{201D} may not be installed there.",
                           unreachable: true)
        }
        if case LLMError.modelRejectedImage = error {
            return Failure(message: "\u{201C}\(endpoint.model)\u{201D} can\u{2019}t look at images. Ask without the image, or pick a vision model (qwen3-vl, gemma3, llava) in Settings.",
                           unreachable: false, imageRejected: true)
        }
        if case LLMError.invalidURL = error {
            return Failure(message: "The address for \(endpoint.displayName) isn\u{2019}t a valid URL.", unreachable: true)
        }
        return Failure(message: "\(endpoint.displayName): \(error.localizedDescription)", unreachable: false)
    }
}
