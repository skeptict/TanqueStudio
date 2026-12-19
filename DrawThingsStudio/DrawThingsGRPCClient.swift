//
//  DrawThingsGRPCClient.swift
//  DrawThingsStudio
//
//  gRPC client implementation for Draw Things using DT-gRPC-Swift-Client
//

import Foundation
import AppKit
import OSLog
import DrawThingsClient

/// gRPC-based client for Draw Things image generation
@MainActor
final class DrawThingsGRPCClient: DrawThingsProvider {

    let transport: DrawThingsTransport = .grpc

    private let logger = Logger(subsystem: "com.tanquestudio", category: "drawthings-grpc")

    private let host: String
    private let port: Int
    /// Optional Draw Things server shared secret, sent on echo and generate requests.
    /// nil when the server has no secret configured.
    private let sharedSecret: String?
    /// Whether the most recent echo reply came back with `sharedSecretMissing == true`
    /// (server reachable, but our secret is missing/wrong so it withheld the file list).
    /// `fetchModels()`/`fetchLoRAs()` return an empty-but-successful result in this case,
    /// which looks identical to a genuinely empty inventory — callers that need to tell
    /// the difference (e.g. the "connected" health signal) should check this after fetching.
    private(set) var lastEchoSecretMissing: Bool = false
    private var client: DrawThingsClient?
    private var service: DrawThingsService?
    /// Hints built from moodboard entries; set by GenerateViewModel before generation, cleared after.
    var moodboardHints: [HintProto] = []

    /// Build HintProto array from moodboard (image, weight) pairs using HintBuilder.
    /// Call this before generateImage() when moodboard entries are present.
    func setMoodboard(_ entries: [(NSImage, Float)]) {
        let builder = HintBuilder()
        for (image, weight) in entries {
            if let data = image.tiffRepresentation {
                builder.addMoodboardImage(data, weight: weight)
            }
        }
        moodboardHints = builder.build()
    }

    init(host: String = "127.0.0.1", port: Int = 7859, sharedSecret: String? = nil) {
        self.host = host
        self.port = port
        self.sharedSecret = sharedSecret
    }

    // MARK: - Connection

    /// Bounded wait for the echo RPC. Draw Things (or the network) can stall a call
    /// indefinitely; without this the whole asset-fetch/connection path hangs forever.
    private static let echoTimeout: Duration = .seconds(15)

    /// Result of an authenticated connection probe.
    enum ConnectionHealth {
        case connected          // echo succeeded and the server accepted our secret (or needs none)
        case secretMissing      // echo succeeded but the server still wants a (correct) shared secret
        case failed(String)     // unreachable, RPC error, or timed out
    }

    func checkConnection() async -> Bool {
        if case .connected = await checkConnectionHealth() { return true }
        return false
    }

    /// Fresh, authenticated connection probe with a real success criterion:
    /// echo must not just return without throwing — the server must actually accept
    /// our shared secret (`sharedSecretMissing == false`). Used by Settings' Test
    /// Connection so a missing/wrong secret is reported, not a false-positive success.
    func checkConnectionHealth() async -> ConnectionHealth {
        do {
            let reply = try await performEcho()
            let address = "\(host):\(port)"
            if client == nil {
                client = try DrawThingsClient(address: address, useTLS: true)
            }
            await client?.connect(sharedSecret: sharedSecret)
            return reply.sharedSecretMissing ? .secretMissing : .connected
        } catch {
            logger.error("Connection check failed: \(error.localizedDescription)")
            return .failed(error.localizedDescription)
        }
    }

    // MARK: - Generation timeout

    // The render RPC had no client-side bound until v0.9.32. A Draw Things server
    // that accepts the connection but never answers the generate call left every
    // caller — the Generate panel, inpaint, and StoryFlowEngine.executeGenerate —
    // awaiting forever with nothing surfaced. Observed 2026-07-27 against a remote
    // server: the same request that succeeded 3/3 locally hung 3/3 remotely, ran
    // past five minutes, and eventually returned zero images.
    //
    // `echo` solves the same problem with `echoTimeout`, but its 15s is nowhere near
    // enough here: a legitimate render takes minutes, and a long video render takes
    // hours. So the bound is derived from the request rather than fixed. Everything
    // below is deliberately pessimistic — overshooting costs a longer wait before an
    // error appears, undershooting kills a healthy render, and those are not
    // symmetric mistakes.

    /// Cost of one megapixel-step, in seconds. Far slower than any real hardware:
    /// this is a watchdog budget, not an ETA.
    private static let secondsPerMegapixelStep: Double = 8

    /// Fixed allowance for everything that isn't sampling — model load, weight paging
    /// on a cold server, VAE decode, and shipping the result back over the wire.
    private static let generateTimeoutBaseSeconds: Double = 120

    /// Never fire before this. Even a trivially small render can sit behind a
    /// multi-gigabyte model load on a server that has just started.
    private static let generateTimeoutFloorSeconds: Double = 300        // 5 min

    /// Absolute ceiling, so "bounded" stays literally true even for a 450-frame
    /// video whose derived budget would otherwise run past it.
    private static let generateTimeoutCeilingSeconds: Double = 6 * 3600 // 6 h

    /// UserDefaults key holding a manual override of the watchdog, in minutes.
    /// Absent or <= 0 means "derive it from the request".
    ///
    /// There is deliberately no UI for this. It exists so a user whose renders
    /// legitimately outrun the derived budget can raise it without waiting for a
    /// build:
    ///
    ///     defaults write tanque.org.TanqueStudio tanqueStudio.dtGenerateTimeoutMinutes -int 90
    ///
    /// Promoting it to a real setting is a follow-up, not a prerequisite — the
    /// derived budget is meant to be right for essentially every render.
    static let generateTimeoutOverrideKey = "tanqueStudio.dtGenerateTimeoutMinutes"

    /// The watchdog budget for one render, derived from the work the request asks for.
    ///
    /// Pure and `static` so it can be asserted directly, the same way `tileUnits` is:
    /// the risk in this whole change is a budget that is too *short*, and that failure
    /// mode is a healthy render killed mid-flight, which no build or smoke test catches.
    /// See `GenerateTimeoutTests`.
    static func generateTimeoutBudget(for config: DrawThingsGenerationConfig) -> Duration {
        let megapixels = Double(max(config.width, 1) * max(config.height, 1)) / 1_000_000

        // numFrames 0 means "let Draw Things pick", and `convertConfig` sends DT's own
        // 14 in that case — but only a video model acts on it, so only a video model
        // should be charged for it here. Charging every still 14x would inflate the
        // ordinary case to the point where the watchdog stops being useful.
        let frames = config.numFrames > 0 ? config.numFrames : (config.isVideoModel ? 14 : 1)

        // Hires fix is a second sampling pass over the same canvas. A flat doubling is
        // coarse, but it errs long, which is the safe direction.
        let passes = config.hiresFix ? 2.0 : 1.0

        let units = megapixels
            * Double(max(config.steps, 1))
            * Double(frames)
            * Double(max(config.batchSize, 1))
            * Double(max(config.batchCount, 1))

        let seconds = generateTimeoutBaseSeconds + units * passes * secondsPerMegapixelStep
        let clamped = min(max(seconds, generateTimeoutFloorSeconds), generateTimeoutCeilingSeconds)
        return .seconds(clamped)
    }

    /// `generateTimeoutBudget(for:)` unless the user has set an explicit override.
    /// Separated from the defaults read so both halves stay testable.
    static func resolveGenerateTimeout(for config: DrawThingsGenerationConfig,
                                       overrideMinutes: Double) -> Duration {
        guard overrideMinutes > 0 else { return generateTimeoutBudget(for: config) }
        return .seconds(overrideMinutes * 60)
    }

    // MARK: - Progress heartbeat

    /// Last time Draw Things reported *different* progress.
    ///
    /// The watchdog used to budget total elapsed time, which forces one number to cover two
    /// unrelated things: how long the work legitimately takes, and how long silence should be
    /// tolerated. Those have nothing to do with each other — a 233-frame clip is hours of
    /// legitimate work, and thirty seconds of total silence from a server that already said
    /// "sampling step 4" is still fine.
    ///
    /// Keyed on the FULL stage description, not the collapsed name `StageTrace` records:
    /// `sampling(step: 3)` → `sampling(step: 4)` is progress, and that is the only signal a long
    /// sampling run emits. Collapsing it to "sampling" would make an hour of healthy work look
    /// identical to an hour of nothing.
    final class ProgressHeartbeat: @unchecked Sendable {
        private let lock = NSLock()
        private var lastChange = Date()
        private var lastDescription = ""
        private var currentStage = ""

        /// Record a stage observation. Only a *change* counts as progress.
        func observe(_ description: String) {
            lock.lock()
            defer { lock.unlock() }
            guard description != lastDescription else { return }
            lastDescription = description
            currentStage = String(description.prefix { $0 != "(" })
            lastChange = Date()
        }

        /// Seconds since progress last changed, and the stage it has been sitting in.
        func idle() -> (seconds: Double, stage: String) {
            lock.lock()
            defer { lock.unlock() }
            return (Date().timeIntervalSince(lastChange), currentStage.isEmpty ? "no stage reported" : currentStage)
        }
    }

    /// How long Draw Things may report nothing new before the render is called dead.
    ///
    /// Deliberately the same derived budget as before, now measured from the last progress event
    /// rather than from the start. That makes the change strictly more permissive: every render
    /// that survives today still survives, and one that keeps reporting progress can now run
    /// arbitrarily long without being killed for it. The previous behaviour is the special case
    /// where a render reports nothing at all.
    ///
    /// It does NOT make a genuinely silent render wait longer — the still that stalled in
    /// `imageEncoding` for 284s and never reached `sampling` still fires at the same 300s floor,
    /// because it really had made no progress. Raise `generateTimeoutOverrideKey` for a server
    /// that queues (DT+ cloud), which is a different problem from a hung one.
    static let heartbeatCheckInterval: Duration = .seconds(2)

    /// Carries a non-Sendable payload ([NSImage]) out of the task group below.
    /// Nothing actually crosses an isolation domain — the producing child task and
    /// the consuming caller are both on the main actor — so this only exists to
    /// satisfy `TaskGroup`'s `ChildTaskResult: Sendable` requirement.
    private struct MainActorBox<T>: @unchecked Sendable {
        let value: T
    }

    /// Races `operation` against a sleep, the same shape as `performEcho`, for the
    /// same reason: the package builds its own `CallOptions` internally and exposes
    /// no deadline to callers, so the bound has to be enforced on this side.
    ///
    /// Cancelling the group does not stop the server — Draw Things keeps rendering.
    /// What this guarantees is only that *we* stop waiting.
    ///
    /// Internal rather than private so the race itself can be exercised against a
    /// deliberately hanging operation — a budget that is correct on paper proves
    /// nothing about whether the group actually unblocks. See `GenerateTimeoutTests`.
    /// - Parameter heartbeat: when supplied, `timeout` is the allowance for *silence* rather than
    ///   for the whole render, and the clock restarts every time Draw Things reports something
    ///   new. Omit it to keep the old total-elapsed behaviour.
    func withGenerateTimeout<T>(
        _ timeout: Duration,
        heartbeat: ProgressHeartbeat? = nil,
        checkInterval: Duration = DrawThingsGRPCClient.heartbeatCheckInterval,
        operation: @escaping @MainActor () async throws -> T
    ) async throws -> T {
        let seconds = Int(timeout.components.seconds)
        return try await withThrowingTaskGroup(of: MainActorBox<T>.self) { group in
            group.addTask { @MainActor in MainActorBox(value: try await operation()) }
            group.addTask {
                guard let heartbeat else {
                    try await Task.sleep(for: timeout)
                    throw DrawThingsError.generationTimedOut(seconds: seconds)
                }
                // Poll rather than sleep-to-deadline: the deadline moves every time progress
                // arrives, so there is nothing fixed to sleep until.
                // Fractional, not `components.seconds`: that truncates, so any sub-second
                // allowance becomes 0 and the watchdog fires on its first check. Production
                // allowances are minutes and would never have shown it — the tests did.
                let parts = timeout.components
                let allowance = Double(parts.seconds) + Double(parts.attoseconds) / 1e18
                while true {
                    try await Task.sleep(for: checkInterval)
                    let (idle, stage) = heartbeat.idle()
                    if idle >= allowance {
                        RequestLogger.shared.logGRPCStall(stage: stage, seconds: Int(idle))
                        throw DrawThingsError.generationTimedOut(seconds: seconds)
                    }
                }
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else {
                throw DrawThingsError.generationTimedOut(seconds: seconds)
            }
            return first.value
        }
    }

    // MARK: - Image Generation

    func generateImage(
        prompt: String,
        sourceImage: NSImage?,
        mask: NSImage?,
        config: DrawThingsGenerationConfig,
        onProgress: ((GenerationProgress) -> Void)?
    ) async throws -> [NSImage] {
        // `DrawThingsProvider` fixes this signature and Swift does not match default arguments
        // against a protocol requirement, so the stage-reporting variant is an overload rather
        // than an extra defaulted parameter.
        try await generateImage(prompt: prompt, sourceImage: sourceImage, mask: mask,
                                config: config, onProgress: onProgress, onStage: nil)
    }

    /// Turn Draw Things' returned tensors into frames, or say plainly why not.
    ///
    /// The bare library error for an undecodable tensor is *"Failed to convert
    /// image to desired format"*, which surfaces to the user as
    /// `Request failed (-1): Failed to convert image to desired format` — a
    /// sentence that names no cause and suggests no action. It is what a 121-frame
    /// LTX request looks like when Draw Things hands back **one** tensor that is
    /// not a finished image, which is what an overloaded server does: seen on a
    /// laptop rendering 1024×1024 × 121 frames with hires fix, while the same
    /// request on a bigger machine returned all 121.
    ///
    /// Short returns are not new and are not rare — they appear in this app's own
    /// request log from April onwards — so the failure is worth naming properly
    /// rather than passing through.
    static func decodeFrames(_ tensors: [Data], expected: Int) throws -> [NSImage] {
        do {
            let frames = try tensors.map { try ImageHelpers.dtTensorToImage($0) }
            if expected > 1 && frames.count < expected {
                // Decodable, but fewer than asked for. Not fatal — a short clip is
                // still a clip — but the user asked for a length and did not get it,
                // and silently keeping 25 of 121 frames is how a bad render looks
                // exactly like a good one.
                Logger(subsystem: "tanque.org.TanqueStudio", category: "DrawThingsGRPC")
                    .warning("Draw Things returned \(frames.count) of \(expected) frames")
            }
            return frames
        } catch {
            guard expected > 1, tensors.count < expected else { throw error }
            // ⚠️ Do NOT report this as "N of M frames". When the stream ends with no
            // finished images, DT-gRPC-Swift-Client substitutes the last *preview*
            // — an internal latent, not a picture ("No generatedImages received,
            // using last preview image as result"). So one undecodable tensor for a
            // many-frame request means Draw Things produced **nothing**, and saying
            // "1 of 121" invents a partial render that never happened. It sent me
            // hunting a truncation for an afternoon.
            let substituted = tensors.count == 1
            throw DrawThingsError.requestFailed(-1, substituted ? """
                Draw Things finished the render but produced no frames — the single \
                item it returned is an internal preview, not an image, which is what \
                the client falls back to when nothing usable arrives. The first pass \
                ran; it stopped early in the second (Hires Fix) pass. Try turning off \
                Hires Fix, fewer frames, or a smaller canvas.
                """ : """
                Draw Things returned \(tensors.count) of \(expected) frames and they \
                will not decode. The render stopped part way rather than failing \
                outright — try fewer frames, a smaller canvas, or turning off Hires Fix.
                """)
        }
    }

    /// The audio-capturing requirement from `DrawThingsProvider`. Overrides the
    /// protocol extension's silent default — this client can capture, because it
    /// can reach the low-level service.
    func generateImage(
        prompt: String,
        sourceImage: NSImage?,
        mask: NSImage?,
        config: DrawThingsGenerationConfig,
        onProgress: ((GenerationProgress) -> Void)?,
        onAudio: ((Data) -> Void)?
    ) async throws -> [NSImage] {
        try await generateImage(prompt: prompt, sourceImage: sourceImage, mask: mask,
                                config: config, onProgress: onProgress, onStage: nil,
                                onAudio: onAudio)
    }

    /// As above, plus `onStage`: the raw Draw Things stage name on every change, including the
    /// encoding stages `mapStage` drops. Callers that want to show *what* a long render is doing
    /// — rather than only how far a mapped stage has got — use this one.
    func generateImage(
        prompt: String,
        sourceImage: NSImage?,
        mask: NSImage?,
        config: DrawThingsGenerationConfig,
        onProgress: ((GenerationProgress) -> Void)?,
        onStage: ((String) -> Void)?,
        onAudio: ((Data) -> Void)? = nil
    ) async throws -> [NSImage] {

        // Ensure we have a connected client
        if client == nil || client?.isConnected != true {
            let connected = await checkConnection()
            guard connected else {
                throw DrawThingsError.connectionFailed("Failed to connect to Draw Things via gRPC")
            }
        }

        guard let client = client else {
            throw DrawThingsError.connectionFailed("No gRPC client available")
        }

        // Convert our config to DrawThingsConfiguration
        let grpcConfig = convertConfig(config)
        RequestLogger.shared.logGRPCRequest(host: host, port: port, config: grpcConfig,
                                            prompt: prompt, negativePrompt: config.negativePrompt,
                                            sourceImage: sourceImage, mask: mask)

        let timeout = Self.resolveGenerateTimeout(
            for: config,
            overrideMinutes: UserDefaults.standard.double(forKey: Self.generateTimeoutOverrideKey)
        )
        let timeoutSeconds = Int(timeout.components.seconds)
        RequestLogger.shared.logGRPCDeadline(seconds: timeoutSeconds)
        // Render ledger: one asked-vs-got row for every render, from every surface.
        let ledgerEntry = RenderLedger.shared.begin(
            config: config, prompt: prompt, host: host, port: port,
            presetName: RenderLedger.presetName(host: host, port: port),
            hasSource: sourceImage != nil, hasMask: mask != nil, timeoutSeconds: timeoutSeconds)

        onProgress?(.starting)

        // Real step progress. GenerationProgress has always had .sampling and
        // .decoding cases wired through to the progress bar, but nothing ever
        // emitted them — every render sat at 0% for its whole duration, which
        // made a slow render indistinguishable from a dead connection.
        //
        // The high-level client publishes its stage on `currentProgress`, so the
        // txt2img/img2img path just needs watching. The inpaint path bypasses
        // that client and talks to the service directly, so it gets an explicit
        // progressHandler below instead.
        let totalSteps = config.steps
        // Record the raw stage sequence before `mapStage` filters it. A render
        // that returns no image is diagnosed by *where it stopped*, and the
        // unmapped stages are the informative ones. See `logGRPCStages`.
        let stageTrace = StageTrace()
        // Feeds the watchdog. Distinct from stageTrace, which collapses `sampling(step:)`
        // down to `sampling` for readability — exactly the detail the watchdog needs.
        let heartbeat = ProgressHeartbeat()
        let progressPoller = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard let stage = self?.client?.currentProgress?.stage else { continue }
                let description = String(describing: stage)
                stageTrace.record(description)
                heartbeat.observe(description)
                ledgerEntry.observe(description)
                // Surface the raw stage name even for stages `mapStage` drops. Those are
                // precisely the ones a stall sits in — the render that hung sat in
                // `imageEncoding`, which carries no step count and so reported nothing at all.
                onStage?(String(description.prefix { $0 != "(" }))
                guard let mapped = Self.mapStage(stage, totalSteps: totalSteps) else { continue }
                onProgress?(mapped)
            }
        }
        // In `defer` so the trace is written on every exit path — success, an
        // empty result, a timeout, or a thrown error.
        defer {
            progressPoller.cancel()
            RequestLogger.shared.logGRPCStages(stageTrace.summary())
            ledgerEntry.finishIfOpen()
        }

        let isImg2Img = sourceImage != nil
        logger.info("Starting \(isImg2Img ? "img2img" : "txt2img") generation")

        do {
            // Generate the image - pass source image, mask, and moodboard hints if set
            let hints = moodboardHints
            moodboardHints = []   // clear before await so concurrent calls don't double-use
            // Hoisted for the timeout-race closures below, which would otherwise need
            // an explicit `self.` capture — same reason `performEcho` takes a local copy.
            let secret = sharedSecret

            // Inpainting: the high-level client encodes the mask with the image-tensor
            // format (imageToDTTensor), which is the wrong shape for a mask and crashes
            // Draw Things in isInpainting(). Route masked renders through the low-level
            // service with the correct createMaskFromAlpha encoding (1 byte/pixel,
            // alpha<255 = inpaint, alpha=255 = preserve).
            //
            // The same branch also serves any render that wants **audio**. The
            // high-level client hard-codes a no-op audio handler, so a soundtrack
            // can only be captured by talking to the service — which is why every
            // clip this app produced before 0.9.47 was silent.
            //
            // ⚠️ Gated on `numFrames > 1`, not merely on `onAudio` being set. Every
            // caller now passes a handler, so testing the handler alone would route
            // **every still in the app** down this branch — swapping the progress
            // mechanism and the request-building code for millions of renders that
            // can never produce a note of audio. Only video models emit any, so only
            // video renders need the service.
            let wantsAudio = onAudio != nil && config.numFrames > 1
            if wantsAudio || (mask != nil && sourceImage != nil) {
                guard let service = service else {
                    throw DrawThingsError.connectionFailed("No gRPC service available")
                }
                let configData = try grpcConfig.toFlatBufferData()
                // Both optional now: an audio render is usually plain text-to-video
                // with neither. The mask encoding is still the reason this branch
                // exists at all, so it stays exactly as it was when one is present.
                let imageData = try sourceImage.map { try ImageHelpers.imageToDTTensor($0, forceRGB: true) }
                let maskData = try mask.map { try ImageHelpers.createMaskFromAlpha($0) }
                let resultData = try await withGenerateTimeout(timeout, heartbeat: heartbeat) {
                    try await service.generateImage(
                        prompt: prompt,
                        negativePrompt: config.negativePrompt,
                        configuration: configData,
                        image: imageData,
                        mask: maskData,
                        hints: hints,
                        sharedSecret: secret,
                        progressHandler: { signpost in
                            // Raw signposts, straight off the wire on this path.
                            if let raw = signpost?.signpost {
                                let description = String(describing: raw)
                                stageTrace.record(description)
                                heartbeat.observe(description)
                                let name = String(description.prefix { $0 != "(" })
                                await MainActor.run {
                                    ledgerEntry.observe(description)
                                    onStage?(name)
                                }
                            }
                            guard let mapped = Self.mapSignpost(signpost, totalSteps: totalSteps) else { return }
                            await MainActor.run { onProgress?(mapped) }
                        },
                        audioHandler: { data in
                            await MainActor.run { onAudio?(data) }
                        }
                    )
                }
                onProgress?(.complete)
                RequestLogger.shared.logGRPCResponse(imageCount: resultData.count)
                let frames = try Self.decodeFrames(resultData, expected: config.numFrames)
                ledgerEntry.finish(images: frames)
                return frames
            }

            let images = try await withGenerateTimeout(timeout, heartbeat: heartbeat) {
                try await client.generateImage(
                    prompt: prompt,
                    negativePrompt: config.negativePrompt,
                    configuration: grpcConfig,
                    image: sourceImage,
                    mask: mask,
                    hints: hints,
                    sharedSecret: secret
                )
            }

            onProgress?(.complete)
            RequestLogger.shared.logGRPCResponse(imageCount: images.count)
            ledgerEntry.finish(images: images)

            for (idx, img) in images.enumerated() {
                logger.debug("Image \(idx): \(img.pixelWidth)x\(img.pixelHeight) pixels")
            }
            logger.info("Generated \(images.count) image(s) via \(isImg2Img ? "img2img" : "txt2img")")
            // Same short-return check the service path gets from `decodeFrames`.
            // These tensors are already decoded by the library, so only the count
            // is checkable here — but a 25-of-121 clip is worth saying out loud.
            if config.numFrames > 1 && images.count < Int(config.numFrames) {
                logger.warning("Draw Things returned \(images.count) of \(config.numFrames) frames")
            }

            // PlatformImage is NSImage on macOS, so we can return directly
            return images

        } catch is CancellationError {
            // The caller's task was cancelled (user hit Cancel, or left paint mode
            // mid-inpaint). This only started surfacing here once the timeout race
            // added a `Task.sleep` child — cancellation reaches the sleep long before
            // the gRPC call notices. Rethrow it as-is: both GenerateViewModel paths
            // have a `catch is CancellationError` arm that resets state quietly, and
            // rewrapping it as `.requestFailed` would route a deliberate cancel into
            // the red-error arm instead.
            ledgerEntry.finishCancelled()
            throw CancellationError()
        } catch let error as DrawThingsError {
            // Notably `.generationTimedOut` — its message is the whole point, and
            // callers surface `localizedDescription` directly. Rewrapping would bury
            // it inside "Request failed (-1): …" and destroy the case for anyone
            // wanting to match on it.
            if case .generationTimedOut(let seconds) = error {
                logger.error("Generation timed out after \(seconds)s with no response")
                RequestLogger.shared.logGRPCTimeout(after: seconds)
                ledgerEntry.finishTimedOut(allowanceSeconds: seconds)
            } else if Task.isCancelled {
                ledgerEntry.finishCancelled()
            } else {
                ledgerEntry.finishFailed(error.localizedDescription)
            }
            onProgress?(.failed(error.localizedDescription))
            throw error
        } catch {
            if Task.isCancelled { ledgerEntry.finishCancelled() } else { ledgerEntry.finishFailed(error.localizedDescription) }
            onProgress?(.failed(error.localizedDescription))
            throw DrawThingsError.requestFailed(-1, error.localizedDescription)
        }
    }

    // MARK: - Fetch Models

    /// The server's model inventory. Also handed to the render ledger, which checks
    /// each render's model against the list of the server it went to.
    func fetchModels() async throws -> [DrawThingsModel] {
        let models = try await fetchModelInventory()
        RenderLedger.shared.noteModelList(models, host: host, port: port)
        return models
    }

    private func fetchModelInventory() async throws -> [DrawThingsModel] {
        cachedEchoReply = nil // Force fresh fetch
        let echoReply = try await fetchEchoReply()

        // Strategy 1: Check if files array contains model filenames
        let modelExtensions = [".ckpt", ".safetensors"]
        let filesModels = echoReply.files.filter { file in
            let lower = file.lowercased()
            return modelExtensions.contains(where: { lower.hasSuffix($0) }) &&
                   !lower.contains("lora") // Exclude LoRAs from model list
        }

        if !filesModels.isEmpty {
            logger.info("Found \(filesModels.count) models from files array")
            return filesModels.map { DrawThingsModel(filename: $0) }
        }

        // Strategy 2: Parse binary override data (offloaded to background — scanning large Data on main actor is slow)
        if echoReply.hasOverride && !echoReply.override.models.isEmpty {
            let data = echoReply.override.models
            let modelNames = await Task.detached(priority: .userInitiated) {
                self.extractStrings(from: data, withExtensions: modelExtensions)
            }.value
            if !modelNames.isEmpty {
                logger.info("Found \(modelNames.count) models from override data")
                return modelNames.map { DrawThingsModel(filename: $0) }
            }
        }

        logger.info("No models found in gRPC echo response")
        return []
    }

    // MARK: - Fetch LoRAs

    func fetchLoRAs() async throws -> [DrawThingsLoRA] {
        let echoReply = try await fetchEchoReply()

        // Strategy 1: Check if files array contains LoRA filenames (path must contain "lora")
        let loraExtensions = [".safetensors", ".ckpt"]
        let filesLoRAs = echoReply.files.filter { file in
            let lower = file.lowercased()
            return lower.contains("lora") && loraExtensions.contains(where: { lower.hasSuffix($0) })
        }

        if !filesLoRAs.isEmpty {
            logger.info("Found \(filesLoRAs.count) LoRAs from files array")
            return filesLoRAs.map { DrawThingsLoRA(filename: $0) }
        }

        // Diagnostic: log what files[] actually contains when strategy 1 returns nothing
        let totalExtFiles = echoReply.files.filter { f in
            let l = f.lowercased(); return loraExtensions.contains(where: { l.hasSuffix($0) })
        }.count
        if totalExtFiles > 0 {
            let sample = echoReply.files.prefix(5).joined(separator: ", ")
            logger.warning("Strategy 1: 0 LoRAs — \(totalExtFiles) .safetensors/.ckpt files found but none contain 'lora' in path. Sample files: \(sample)")
        }

        // Strategy 2: Parse binary override data (offloaded to background — scanning large Data on main actor is slow)
        if echoReply.hasOverride && !echoReply.override.loras.isEmpty {
            let data = echoReply.override.loras
            let loraNames = await Task.detached(priority: .userInitiated) {
                self.extractStrings(from: data, withExtensions: loraExtensions)
            }.value
            if !loraNames.isEmpty {
                logger.info("Found \(loraNames.count) LoRAs from override data")
                return loraNames.map { DrawThingsLoRA(filename: $0) }
            }
        }

        logger.info("No LoRAs found in gRPC echo response (files: \(echoReply.files.count), hasOverride: \(echoReply.hasOverride))")
        return []
    }

    // MARK: - Echo

    private var cachedEchoReply: EchoReply?

    private func fetchEchoReply() async throws -> EchoReply {
        if let cached = cachedEchoReply {
            return cached
        }
        let reply = try await performEcho()
        cachedEchoReply = reply
        lastEchoSecretMissing = reply.sharedSecretMissing
        logger.debug("Echo response received: files=\(reply.files.count), hasOverride=\(reply.hasOverride)")
        return reply
    }

    /// Runs the echo RPC with a bounded timeout, racing the real call against a sleep.
    /// The package's `echo` builds its own `CallOptions` internally and doesn't expose a
    /// deadline to callers, so we enforce one here rather than modifying the package.
    /// Throws `DrawThingsError.timeout` if the server doesn't respond within `echoTimeout`.
    private func performEcho() async throws -> EchoReply {
        let address = "\(host):\(port)"
        if service == nil {
            service = try DrawThingsService(address: address, useTLS: true)
        }
        guard let service = service else {
            throw DrawThingsError.connectionFailed("Failed to create gRPC service")
        }
        let secret = sharedSecret
        return try await withThrowingTaskGroup(of: EchoReply.self) { group in
            group.addTask { try await service.echo(sharedSecret: secret) }
            group.addTask {
                try await Task.sleep(for: Self.echoTimeout)
                throw DrawThingsError.timeout
            }
            defer { group.cancelAll() }
            guard let reply = try await group.next() else {
                throw DrawThingsError.timeout
            }
            return reply
        }
    }

    // MARK: - FlatBuffer String Extraction

    /// Extract readable filenames from FlatBuffer binary data.
    /// FlatBuffer strings are stored as: [uint32 length][utf8 bytes][null terminator]
    /// We scan for strings that end with known file extensions.
    private nonisolated func extractStrings(from data: Data, withExtensions extensions: [String]) -> [String] {
        guard data.count > 4 else { return [] }

        var results: [String] = []
        let bytes = [UInt8](data)

        // Strategy 1: Scan for uint32 length-prefixed strings (FlatBuffer format)
        var i = 0
        while i < bytes.count - 4 {
            let len = Int(bytes[i]) | (Int(bytes[i+1]) << 8) | (Int(bytes[i+2]) << 16) | (Int(bytes[i+3]) << 24)

            // Reasonable string length (1-500 chars) and must fit in remaining data
            if len > 0 && len < 500 && i + 4 + len <= bytes.count {
                if let str = String(bytes: bytes[(i+4)..<(i+4+len)], encoding: .utf8) {
                    let lower = str.lowercased()
                    if extensions.contains(where: { lower.hasSuffix($0) }) && !results.contains(str) {
                        results.append(str)
                        // Skip past this string to avoid re-matching
                        i += 4 + len
                        continue
                    }
                }
            }
            i += 1
        }

        // Strategy 2: If no results, try scanning for null-terminated strings
        if results.isEmpty {
            var currentString = Data()
            for byte in bytes {
                if byte == 0 {
                    if let str = String(data: currentString, encoding: .utf8), !str.isEmpty {
                        let lower = str.lowercased()
                        if extensions.contains(where: { lower.hasSuffix($0) }) && !results.contains(str) {
                            results.append(str)
                        }
                    }
                    currentString = Data()
                } else if byte >= 32 && byte < 127 { // Printable ASCII
                    currentString.append(byte)
                } else {
                    currentString = Data() // Reset on non-printable
                }
            }
        }

        // Strategy 3: If still no results, try to find extension patterns in raw bytes
        if results.isEmpty {
            let dataString = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) ?? ""
            // Use regex to find potential filenames
            let pattern = "[a-zA-Z0-9_\\-./]+\\.(?:safetensors|ckpt)"
            if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
                let range = NSRange(dataString.startIndex..., in: dataString)
                let matches = regex.matches(in: dataString, range: range)
                for match in matches {
                    if let swiftRange = Range(match.range, in: dataString) {
                        let filename = String(dataString[swiftRange])
                        if !results.contains(filename) {
                            results.append(filename)
                        }
                    }
                }
            }
        }

        return results.sorted()
    }

    // MARK: - Config Conversion

    // MARK: - Progress mapping

    /// Ordered record of the stages Draw Things reported during one render,
    /// collapsing consecutive repeats of the same stage into one entry with a
    /// count and the elapsed time it first appeared.
    ///
    /// Deliberately takes a pre-rendered `String` rather than the stage type:
    /// the polling path and the inpaint path report two different types for the
    /// same underlying idea, and this only ever needs their description.
    private final class StageTrace: @unchecked Sendable {
        private let lock = NSLock()
        private let start = Date()
        private var entries: [(name: String, firstSeen: TimeInterval, count: Int)] = []

        func record(_ description: String) {
            // "sampling(step: 3)" → "sampling", so repeats collapse.
            let name = String(description.prefix { $0 != "(" })
            lock.lock()
            defer { lock.unlock() }
            if entries.last?.name == name {
                entries[entries.count - 1].count += 1
            } else {
                entries.append((name, Date().timeIntervalSince(start), 1))
            }
        }

        func summary() -> String {
            lock.lock()
            defer { lock.unlock() }
            let elapsed = Int(Date().timeIntervalSince(start) * 1000)
            guard !entries.isEmpty else {
                return "stages:                   (none — Draw Things reported no progress at all in \(elapsed)ms)"
            }
            let path = entries
                .map { "\($0.name)@\(Int($0.firstSeen * 1000))ms×\($0.count)" }
                .joined(separator: " → ")
            return "stages:                   \(path)  [total \(elapsed)ms]"
        }
    }

    /// Client stage → TanqueStudio progress. Returns nil for stages that carry
    /// no step count (encoding, face restore, upscale) so the bar holds its last
    /// value rather than snapping back to 0.
    private nonisolated static func mapStage(_ stage: GenerationStage, totalSteps: Int) -> GenerationProgress? {
        switch stage {
        case .sampling(let step), .secondPassSampling(let step):
            return .sampling(step: step, totalSteps: max(totalSteps, 1))
        case .imageDecoding, .secondPassImageDecoding:
            return .decoding
        default:
            return nil
        }
    }

    /// Same mapping for the inpaint path, which receives raw signposts off the
    /// wire instead of the client's digested stage.
    private nonisolated static func mapSignpost(_ signpost: ImageGenerationSignpostProto?,
                                                totalSteps: Int) -> GenerationProgress? {
        guard let signpost = signpost?.signpost else { return nil }
        switch signpost {
        // Distinct associated types upstream, so these can't share a case.
        case .sampling(let sampling):
            return .sampling(step: Int(sampling.step), totalSteps: max(totalSteps, 1))
        case .secondPassSampling(let sampling):
            return .sampling(step: Int(sampling.step), totalSteps: max(totalSteps, 1))
        case .imageDecoded, .secondPassImageDecoded:
            return .decoding
        default:
            return nil
        }
    }

    private func convertConfig(_ config: DrawThingsGenerationConfig) -> DrawThingsConfiguration {
        // Map sampler string to SamplerType
        let sampler = mapSampler(config.sampler)

        // Convert LoRAs
        let loras = config.loras.map { lora in
            LoRAConfig(
                file: lora.file,
                weight: Float(lora.weight),
                mode: mapLoRAMode(lora.mode)
            )
        }

        // Detect model family for text encoder and shift defaults
        let modelFamily = LatentModelFamily.detect(from: config.model)
        let modelLower = config.model.lowercased()

        // T5 text encoder: needed for Flux, zImage, and SD3 families
        // Note: ltx23 falls through to default (no T5, no resDependentShift) — same requirements as ltx2
        let useT5: Bool
        switch modelFamily {
        case .flux, .zImage, .sd3:
            useT5 = true
        default:
            useT5 = false
        }

        // Resolution-dependent shift: use config value if set, otherwise auto-detect.
        // Both Flux and SD3 are rectified-flow families and use resolution-dependent shift.
        // NOTE: The FlatBuffer library writes `false` as an absent field (uses `def: false`),
        // but DT's read-side default for this field is `true`. This means the value `false`
        // cannot be reliably transmitted to DT via the current DT-gRPC-Swift-Client library.
        // This is an upstream issue in the library, not fixable here.
        let useResolutionDependentShift: Bool
        if let explicit = config.resolutionDependentShift {
            useResolutionDependentShift = explicit
        } else {
            switch modelFamily {
            case .flux, .sd3:
                useResolutionDependentShift = true
            default:
                useResolutionDependentShift = false
            }
        }

        // CFG Zero Star: use config value if set, otherwise auto-detect
        // Turbo/distilled models typically need cfgZeroStar for correct low-guidance output
        let useCfgZeroStar: Bool
        if let explicit = config.cfgZeroStar {
            useCfgZeroStar = explicit
        } else {
            useCfgZeroStar = modelLower.contains("turbo")
        }

        // When resolution-dependent shift is enabled, compute the effective shift using the
        // community formula rather than sending the manual value alongside the flag. DT's UI
        // treats an explicit Shift change as disabling resolutionDependentShift, so pre-computing
        // here ensures DT receives and uses the correct resolution-scaled value.
        let effectiveShift: Float
        if useResolutionDependentShift {
            effectiveShift = Float(DrawThingsGenerationConfig.rdsComputedShift(
                width: config.width, height: config.height
            ))
        } else {
            effectiveShift = Float(config.shift)
        }

        logger.debug("Model config: model=\(config.model), family=\(modelFamily.rawValue), sampler=\(config.sampler), gamma=\(config.stochasticSamplingGamma), t5=\(useT5), resDependentShift=\(useResolutionDependentShift), shift=\(effectiveShift), cfgZeroStar=\(useCfgZeroStar)")

        return DrawThingsConfiguration(
            width: Int32(config.width),
            height: Int32(config.height),
            steps: Int32(config.steps),
            model: config.model,
            sampler: sampler,
            guidanceScale: Float(config.guidanceScale),
            seed: config.seed >= 0 ? Int64(config.seed) : nil,
            loras: loras,
            shift: effectiveShift,
            batchCount: Int32(config.batchCount),
            batchSize: Int32(config.batchSize),
            strength: Float(config.strength),
            cfgZeroStar: useCfgZeroStar,
            maskBlur: Float(config.maskBlur),
            maskBlurOutset: Int32(config.maskBlurOutset),
            preserveOriginalAfterInpaint: config.preserveOriginalAfterInpaint,
            stochasticSamplingGamma: Float(config.stochasticSamplingGamma),
            // SDXL size conditioning, raw pixels, passed straight through. Zero is
            // meaningful rather than absent: the client substitutes the render's own
            // width/height for any of these left at 0 (Configuration.swift:414–419),
            // which is exactly what Draw Things received before these were modeled.
            // ⚠️ The client declares height BEFORE width in each pair.
            originalImageHeight: Int32(config.originalImageHeight),
            originalImageWidth: Int32(config.originalImageWidth),
            targetImageHeight: Int32(config.targetImageHeight),
            targetImageWidth: Int32(config.targetImageWidth),
            negativeOriginalImageHeight: Int32(config.negativeOriginalImageHeight),
            negativeOriginalImageWidth: Int32(config.negativeOriginalImageWidth),
            resolutionDependentShift: useResolutionDependentShift,
            t5TextEncoder: useT5,
            // Tiling is the OPPOSITE of hires fix below: the client passes tile
            // dimensions through to the wire unchanged, so the ÷64 is ours to do.
            // (Configuration.swift: `configT.decodingTileWidth = UInt16(decodingTileWidth)`,
            // versus `configT.hiresFixStartWidth = UInt16(hiresFixWidth / 64)`.)
            // Floored to at least one tile unit so a small value can't encode as 0.
            tiledDiffusion: config.tiledDiffusion,
            diffusionTileWidth: Self.tileUnits(config.diffusionTileWidth),
            diffusionTileHeight: Self.tileUnits(config.diffusionTileHeight),
            diffusionTileOverlap: Self.tileUnits(config.diffusionTileOverlap),
            tiledDecoding: config.tiledDecoding,
            decodingTileWidth: Self.tileUnits(config.decodingTileWidth),
            decodingTileHeight: Self.tileUnits(config.decodingTileHeight),
            decodingTileOverlap: Self.tileUnits(config.decodingTileOverlap),
            // Raw pixels — the client divides by 64 and floors to a multiple of
            // 64 on its own at encode time.
            hiresFix: config.hiresFix,
            hiresFixWidth: Int32(config.hiresFixWidth),
            hiresFixHeight: Int32(config.hiresFixHeight),
            hiresFixStrength: Float(config.hiresFixStrength),
            fps: config.fps > 0 ? Int32(config.fps) : 5,
            // Same rule as the timeout calculation above: 14 is the *video* default,
            // so a still-image model must get 1. This previously sent 14 for every
            // model, asking Draw Things for a 14-frame video whenever Frames was
            // left at 0 — which is what the UI shows by default.
            numFrames: config.numFrames > 0 ? Int32(config.numFrames) : (config.isVideoModel ? 14 : 1),
            refinerModel: config.refinerModel.isEmpty ? nil : config.refinerModel,
            refinerStart: Float(config.refinerStart),
            seedMode: mapSeedMode(config.seedMode)
        )
    }

    /// Pixels → the wire's units of 64, clamped to at least 1 so a sub-64 value
    /// encodes as one tile rather than zero.
    ///
    /// Internal and static so it can be asserted directly: this conversion is the
    /// entire risk surface of the tiling group, and getting it wrong is silent —
    /// a 1024 sent unconverted means 65,536 pixels, and a 32 rounding to 0 means
    /// "no tile". See `TilingConfigTests`.
    static func tileUnits(_ pixels: Int) -> Int32 {
        Int32(max(1, pixels / 64))
    }

    private func mapSampler(_ name: String) -> SamplerType {
        let lowercased = name.lowercased().replacingOccurrences(of: " ", with: "")

        switch lowercased {
        case "dpm++2mkarras", "dpmpp2mkarras":
            return .dpmpp2mkarras
        case "eulera", "euler_a":
            return .eulera
        case "ddim":
            return .ddim
        case "plms":
            return .plms
        case "dpm++sdekarras", "dpmppsdekarras":
            return .dpmppsdekarras
        case "unipc":
            return .unipc
        case "lcm":
            return .lcm
        case "eulerasubstep":
            return .eulerasubstep
        case "dpm++sdesubstep", "dpmppsdesubstep":
            return .dpmppsdesubstep
        case "tcd":
            return .tcd
        case "tcdtrailing":
            return .tcdtrailing
        case "euleratrailing", "euler_a_trailing":
            return .euleratrailing
        case "dpm++sdetrailing", "dpmppsdetrailing":
            return .dpmppsdetrailing
        case "dpm++2mays", "dpmpp2mays":
            return .dpmpp2mays
        case "euleraays":
            return .euleraays
        case "dpm++sdeays", "dpmppsdeays":
            return .dpmppsdeays
        case "dpm++2mtrailing", "dpmpp2mtrailing":
            return .dpmpp2mtrailing
        case "ddimtrailing":
            return .ddimtrailing
        case "unipctrailing":
            return .unipctrailing
        case "unipcays":
            return .unipcays
        default:
            // Default to DPM++ 2M Karras
            return .dpmpp2mkarras
        }
    }

    private func mapLoRAMode(_ mode: String) -> LoRAMode {
        switch mode.lowercased() {
        case "all":
            return .all
        case "base":
            return .base
        case "refiner":
            return .refiner
        default:
            return .all
        }
    }

    private func mapSeedMode(_ mode: String) -> Int32 {
        let normalized = mode.lowercased().replacingOccurrences(of: " ", with: "")
        switch normalized {
        case "legacy":
            return 0
        case "torchcpucompatible":
            return 1
        case "scalealike":
            return 2
        case "nvidiagpucompatible":
            return 3
        default:
            return 2 // Default to Scale Alike
        }
    }
}
