//
//  RenderLedger.swift
//  TanqueStudio
//
//  One row per Draw Things render, from every surface: what was asked, what came
//  back, how long each stage took, and whether the two disagree.
//
//  Recorded at the funnel — `DrawThingsGRPCClient.generateImage`, which every
//  render in the app goes through — so no surface can skip the check. A surface
//  only says who it is, by binding a `RenderTicket` around its call.
//

import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class RenderLedger {
    static let shared = RenderLedger(store: RenderLedgerStore(folder: RenderLedgerStore.defaultFolder))

    /// Finished renders, newest first.
    private(set) var rows: [LedgerRow] = []
    /// Renders in flight, oldest first.
    private(set) var live: [LiveRender] = []
    private(set) var isLoaded = false
    /// Rows that need attention and finished after this are news for the top bar's
    /// activity strip. In memory only, so no new setting: it starts at launch, and
    /// moves to now each time the Ledger tab is shown or left.
    private(set) var attentionSeenAt: Date

    @ObservationIgnored let store: RenderLedgerStore?
    @ObservationIgnored let now: () -> Date
    /// Model inventory per `host:port`, from the last `fetchModels()` against it.
    @ObservationIgnored private var modelLists: [String: [DrawThingsModel]] = [:]
    /// The first image of recent renders, so a save anywhere in the app can be linked
    /// back to the render that produced it (`noteSaved`).
    @ObservationIgnored private var recentImages: [(image: WeakImage, id: UUID)] = []
    /// Set by `clear()`, so rows still loading from the file at that point don't come back.
    @ObservationIgnored private var wasCleared = false
    @ObservationIgnored private let writeQueue = DispatchQueue(label: "com.tanquestudio.renderledger", qos: .utility)

    final class WeakImage {
        weak var image: NSImage?
        init(_ image: NSImage) { self.image = image }
    }

    /// - Parameter store: nil keeps everything in memory (tests).
    init(store: RenderLedgerStore?, now: @escaping () -> Date = Date.init) {
        self.store = store
        self.now = now
        self.attentionSeenAt = now()
        guard let store else { isLoaded = true; return }
        // On the write queue, so a compaction can't race an append.
        let queue = writeQueue
        Task { [weak self] in
            let loaded = await withCheckedContinuation { continuation in
                queue.async { continuation.resume(returning: store.loadCompactingIfNeeded()) }
            }
            self?.mergeLoaded(loaded)
        }
    }

    /// Rows recorded before the file finished loading stay on top.
    private func mergeLoaded(_ loaded: [LedgerRow]) {
        guard !wasCleared else { isLoaded = true; return }
        let fresh = Set(rows.map(\.id))
        rows += loaded.reversed().filter { !fresh.contains($0.id) }
        isLoaded = true
    }

    /// Blocks until queued writes land. Tests only.
    func flush() { writeQueue.sync {} }

    // MARK: - Recording (called by the funnel)

    /// Opens a live entry for the render about to be sent. The ticket bound by the
    /// calling surface, if any, says who asked.
    func begin(config: DrawThingsGenerationConfig, prompt: String,
               host: String, port: Int, presetName: String?,
               hasSource: Bool, hasMask: Bool, timeoutSeconds: Int) -> LiveRender {
        let ticket = RenderTicketScope.current ?? RenderTicket(surface: .other)
        let frames = config.numFrames > 0 ? config.numFrames : (config.isVideoModel ? 14 : 1)
        let asked = RenderAsked(
            model: config.model, width: config.width, height: config.height, steps: config.steps,
            numFrames: frames, isVideo: config.isVideoModel,
            batchSize: config.batchSize, batchCount: config.batchCount, hiresFix: config.hiresFix,
            hasSource: hasSource, hasMask: hasMask, seed: config.seed, loraCount: config.loras.count)
        let server = "\(host):\(port)"
        let configJSON = (try? JSONEncoder().encode(config)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        let entry = LiveRender(
            ticket: ticket, startedAt: now(), asked: asked, server: server, presetName: presetName,
            modelListed: modelListed(config.model, server: server), onDTPlus: Self.onDTPlus(config.model),
            prompt: prompt, negativePrompt: config.negativePrompt, configJSON: configJSON,
            timeoutSeconds: timeoutSeconds, ledger: self)
        live.append(entry)
        return entry
    }

    /// Remembers what a server listed, so the funnel can check a model without another RPC.
    func noteModelList(_ models: [DrawThingsModel], host: String, port: Int) {
        modelLists["\(host):\(port)"] = models
    }

    /// The last list a server gave; empty if it never gave one.
    func modelList(host: String, port: Int) -> [DrawThingsModel] {
        modelLists["\(host):\(port)"] ?? []
    }

    /// nil when DT+'s list couldn't be checked.
    private static func onDTPlus(_ model: String) -> Bool? {
        let files = DTPlusCatalog.shared.files
        return files.isEmpty ? nil : ModelAvailability.onlyNeedsBridge([model], dtPlus: files)
    }

    /// nil when the list couldn't be checked: never fetched, or empty (an unreachable
    /// server or a missing shared secret looks the same as an empty inventory).
    func modelListed(_ model: String, server: String) -> Bool? {
        guard let list = modelLists[server], !list.isEmpty else { return nil }
        return ModelAvailability.isAvailable(model, in: list)
    }

    fileprivate func complete(_ entry: LiveRender, outcome: RenderOutcome, firstImage: NSImage?) {
        live.removeAll { $0 === entry }
        let end = now()
        var row = LedgerRow(
            id: entry.id, surface: entry.ticket.surface, label: entry.ticket.label,
            startedAt: entry.startedAt, finishedAt: end, server: entry.server,
            presetName: entry.presetName, asked: entry.asked, outcome: outcome,
            modelListed: entry.modelListed, onDTPlus: entry.onDTPlus, stages: entry.closedSpans(at: end),
            prompt: entry.prompt, negativePrompt: entry.negativePrompt, configJSON: entry.configJSON)

        var thumbData: Data?
        if let image = firstImage {
            thumbData = ImageStorageManager.makeThumbnailData(from: image, maxDimension: 240)
            if thumbData != nil { row.thumbnail = "\(row.id.uuidString).jpg" }
            recentImages.append((WeakImage(image), row.id))
            recentImages.removeAll { $0.image.image == nil }
            if recentImages.count > 32 { recentImages.removeFirst(recentImages.count - 32) }
        }
        rows.insert(row, at: 0)
        if rows.count > RenderLedgerStore.rowCap + RenderLedgerStore.compactionSlack {
            rows.removeLast(rows.count - RenderLedgerStore.rowCap)
        }
        persist(.row(row), thumbnail: thumbData, id: row.id)
    }

    // MARK: - Outputs

    /// Links a saved file to the render that made it.
    func attachOutput(_ id: UUID, path: String) {
        guard let i = rows.firstIndex(where: { $0.id == id }), !rows[i].outputs.contains(path) else { return }
        rows[i].outputs.append(path)
        persist(.output(id: id, path: path), thumbnail: nil, id: id)
    }

    /// Called wherever the app saves an image to the gallery. If it is the first image
    /// of a recent render, the saved file becomes that render's output — which covers
    /// Generate's three save paths, a later manual Save and the Render Queue without
    /// each having to know about the ledger.
    func noteSaved(_ image: NSImage, path: String) {
        guard let match = recentImages.last(where: { $0.image.image === image }) else { return }
        attachOutput(match.id, path: path)
    }

    private func persist(_ line: LedgerLine, thumbnail: Data?, id: UUID) {
        guard let store, let data = try? RenderLedgerStore.encode(line) else { return }
        writeQueue.async {
            if let thumbnail { _ = store.writeThumbnail(thumbnail, id: id) }
            try? store.append(data)
        }
    }

    // MARK: - Clearing

    /// Forgets every finished render: rows, prompts and thumbnails. Renders still
    /// running stay, and are recorded when they finish. Saved images aren't touched.
    func clear() async throws {
        // Only what's here now: a render can finish while the files are being deleted,
        // and its row is written after them.
        let cleared = Set(rows.map(\.id))
        wasCleared = true
        if let store {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                writeQueue.async { continuation.resume(with: Result { try store.clear() }) }
            }
        }
        rows.removeAll { cleared.contains($0.id) }
        recentImages.removeAll { cleared.contains($0.id) }
    }

    // MARK: - What's new since the Ledger was last shown

    /// Flagged or failed rows the Ledger tab hasn't shown yet, newest first.
    var unseenAttention: [LedgerRow] {
        rows.filter { $0.finishedAt > attentionSeenAt && $0.verdict.status.needsAttention }
    }

    func markAttentionSeen() { attentionSeenAt = now() }

    // MARK: - Reading back

    func thumbnailURL(for row: LedgerRow) -> URL? {
        guard let store, let name = row.thumbnail else { return nil }
        return store.thumbnailURL(name)
    }

    /// The config that made a row. Decoded exactly when it can be; otherwise merged
    /// key by key the way the Render Queue reads its jobs, so a row written before a
    /// config field was added or renamed still loads.
    static func config(for row: LedgerRow) -> DrawThingsGenerationConfig {
        let data = Data(row.configJSON.utf8)
        if let exact = try? JSONDecoder().decode(DrawThingsGenerationConfig.self, from: data) {
            return exact
        }
        var config = DrawThingsGenerationConfig()
        if let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            StoryFlowEngine.mergeDict(dict, into: &config)
        }
        return config
    }

    /// The server preset whose address matches, for the row's Server line.
    static func presetName(host: String, port: Int) -> String? {
        AppSettings.shared.dtServerPresets.first { $0.host == host && $0.port == port }?.name
    }

    /// Selects a saved output in Finder. Gallery renders live in the user's image
    /// folder, outside the sandbox container, so this holds that folder's scope.
    static func revealOutput(_ path: String) {
        let scoped = try? ImageFolderAccess.beginDefaultImageFolderAccess()
        defer { scoped?.stopAccessingSecurityScopedResource() }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
}

// MARK: - A render in flight

@MainActor
@Observable
final class LiveRender: Identifiable {
    let ticket: RenderTicket
    let startedAt: Date
    let asked: RenderAsked
    let server: String
    let presetName: String?
    let modelListed: Bool?
    let onDTPlus: Bool?
    let prompt: String
    let negativePrompt: String
    let configJSON: String
    /// The watchdog's allowance for silence, in seconds.
    let timeoutSeconds: Int

    /// Normalised stage name; empty until Draw Things reports one.
    private(set) var stage: String = ""
    private(set) var step: Int?
    /// When Draw Things last reported something *different* — the same signal the
    /// watchdog's `ProgressHeartbeat` measures silence from.
    private(set) var lastProgressAt: Date
    private(set) var isFinished = false

    @ObservationIgnored private var lastDescription = ""
    @ObservationIgnored private var spans: [StageSpan] = []
    @ObservationIgnored private weak var ledger: RenderLedger?

    nonisolated var id: UUID { ticket.id }

    fileprivate init(ticket: RenderTicket, startedAt: Date, asked: RenderAsked, server: String,
                     presetName: String?, modelListed: Bool?, onDTPlus: Bool?, prompt: String, negativePrompt: String,
                     configJSON: String, timeoutSeconds: Int, ledger: RenderLedger) {
        self.ticket = ticket
        self.startedAt = startedAt
        self.asked = asked
        self.server = server
        self.presetName = presetName
        self.modelListed = modelListed
        self.onDTPlus = onDTPlus
        self.prompt = prompt
        self.negativePrompt = negativePrompt
        self.configJSON = configJSON
        self.timeoutSeconds = timeoutSeconds
        self.lastProgressAt = startedAt
        self.ledger = ledger
    }

    private var clock: Date { ledger?.now() ?? Date() }

    /// Every raw stage description the funnel sees. Only a change counts as progress.
    func observe(_ description: String) {
        guard !isFinished, description != lastDescription else { return }
        lastDescription = description
        let t = clock
        lastProgressAt = t
        let (name, parsedStep) = RenderStageName.parse(description)
        let offset = t.timeIntervalSince(startedAt)
        if name != stage || spans.isEmpty {
            closeOpenSpan(at: offset)
            spans.append(StageSpan(name: name, start: offset, duration: 0, events: 1))
            stage = name
        } else {
            spans[spans.count - 1].events += 1
        }
        step = parsedStep
    }

    private func closeOpenSpan(at offset: Double) {
        guard !spans.isEmpty else { return }
        spans[spans.count - 1].duration = max(0, offset - spans[spans.count - 1].start)
    }

    /// The spans so far, the open one measured up to `end`.
    func closedSpans(at end: Date) -> [StageSpan] {
        var copy = spans
        if !copy.isEmpty {
            copy[copy.count - 1].duration = max(0, end.timeIntervalSince(startedAt) - copy[copy.count - 1].start)
        }
        return copy
    }

    /// Seconds since Draw Things last reported progress.
    func idleSeconds(at date: Date) -> Double { date.timeIntervalSince(lastProgressAt) }

    // MARK: Finishing — exactly one of these lands; later calls are ignored.

    func finish(images: [NSImage]) {
        guard !isFinished else { return }
        isFinished = true
        guard let first = images.first else {
            ledger?.complete(self, outcome: .empty, firstImage: nil)
            return
        }
        let size = Self.pixelSize(first)
        ledger?.complete(self, outcome: .images(count: images.count, width: size.width, height: size.height),
                         firstImage: first)
    }

    func finishTimedOut(allowanceSeconds: Int) {
        guard !isFinished else { return }
        isFinished = true
        let idle = Int(idleSeconds(at: clock))
        ledger?.complete(self, outcome: .timedOut(allowanceSeconds: allowanceSeconds, stage: stage, idleSeconds: idle),
                         firstImage: nil)
    }

    func finishFailed(_ message: String) {
        guard !isFinished else { return }
        isFinished = true
        ledger?.complete(self, outcome: .failed(message: message), firstImage: nil)
    }

    func finishCancelled() {
        guard !isFinished else { return }
        isFinished = true
        ledger?.complete(self, outcome: .cancelled, firstImage: nil)
    }

    /// The funnel's safety net, in its `defer`: a path that returned or threw without
    /// reporting still leaves a row rather than a live entry that never ends.
    func finishIfOpen() {
        guard !isFinished else { return }
        if Task.isCancelled { finishCancelled() } else { finishFailed("The render ended without a result.") }
    }

    /// The image's real pixels: those of its CGImage, which is also what gets saved.
    ///
    /// Not `representations.first.pixelsWide`. The client builds every image with
    /// `NSImage(cgImage:size:)`, whose `NSCGImageSnapshotRep` reports the screen's
    /// backing scale, so on a Retina Mac a 1152×2048 render reads as 2304×4096.
    static func pixelSize(_ image: NSImage) -> (width: Int, height: Int) {
        if let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return (cg.width, cg.height)
        }
        return (Int(image.size.width), Int(image.size.height))
    }
}
