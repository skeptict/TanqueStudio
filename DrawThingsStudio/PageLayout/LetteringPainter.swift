//
//  LetteringPainter.swift
//  TanqueStudio
//
//  Runs Paint with Model: one render per language and variant, each pasted
//  into the take, saved as a new take of the scene and listed for choosing.
//

import AppKit
import ImageIO
import SwiftData

/// The model and settings the sheet remembers.
enum LetteringPaintSettings {
    static let key = "tanqueStudio.letteringPaintConfig"
    static let defaultModel = "flux_3_klein_i8x.ckpt"

    static func load(_ defaults: UserDefaults = .standard) -> DrawThingsGenerationConfig {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(DrawThingsGenerationConfig.self, from: $0) }
            ?? recommended(for: defaultModel)
    }

    static func save(_ config: DrawThingsGenerationConfig, _ defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(config), forKey: key)
    }

    /// Draw Things' own settings for the models that were tried with lettering;
    /// `current`'s for any other, with the new model's name.
    static func recommended(for model: String, current: DrawThingsGenerationConfig? = nil) -> DrawThingsGenerationConfig {
        var config = current ?? DrawThingsGenerationConfig()
        config.model = model
        // Edits repaint from the picture itself, so nothing of it is held back here.
        config.strength = 1
        if LetteringPaint.followsBoxes(model) {
            (config.steps, config.guidanceScale, config.shift) = (16, 1, 16)
        } else if model.lowercased().contains("qwen_image_2.1_turbo") {
            (config.steps, config.guidanceScale, config.shift) = (8, 1, 6.5)
        } else {
            return config
        }
        config.sampler = "DDIM Trailing"
        config.seedMode = "Scale Alike"
        config.resolutionDependentShift = false
        return config
    }
}

@MainActor
@Observable
final class LetteringPainter {

    struct Job {
        /// BCP 47, and what the result is labelled with.
        var language: String
        var prompt: String
        var region: CGRect
        /// Where changes are kept; nil = the whole region.
        var boxes: [CGRect]?
        /// Typed balloons this shows, by `LetteringItem.id`; empty = none.
        var texts: [UUID: String]
    }

    struct Request {
        var scene: StoryScene
        /// The take painted on.
        var source: PageTake
        /// What `source` is a painting of, if it is one.
        var baseID: UUID
        var jobs: [Job]
        var variants: Int
        var config: DrawThingsGenerationConfig
    }

    struct Result: Identifiable {
        let id = UUID()
        let language: String
        var takeID: UUID?
        var image: NSImage?
        var error: String?
    }

    private(set) var results: [Result] = []
    private(set) var isRunning = false
    private(set) var progress = ""
    private(set) var message: String?

    private(set) var models: [DrawThingsModel] = []
    private(set) var connectionNote: String?

    private var task: Task<Void, Never>?
    private let makeClient: () -> any DrawThingsProvider

    init(makeClient: @escaping () -> any DrawThingsProvider = { AppSettings.shared.createDrawThingsClient() }) {
        self.makeClient = makeClient
    }

    func loadModels() async {
        do {
            models = try await makeClient().fetchModels().sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            connectionNote = nil
        } catch {
            let settings = AppSettings.shared
            connectionNote = "Couldn’t get the model list from Draw Things at \(settings.dtHost):\(settings.dtPort). Check that its server is on and the address in Settings is right."
        }
    }

    func start(_ request: Request, context: ModelContext) {
        guard !isRunning, !request.jobs.isEmpty else { return }
        isRunning = true
        message = nil
        progress = "Starting…"
        task = Task { [weak self] in
            await self?.run(request, context: context)
            self?.isRunning = false
        }
    }

    func stop() { task?.cancel() }

    /// Until the running paint ends.
    func finished() async { await task?.value }

    private func run(_ request: Request, context: ModelContext) async {
        guard let data = try? ImageFolderAccess.readData(at: URL(fileURLWithPath: request.source.filePath)),
              let file = CGImageSourceCreateWithData(data as CFData, nil),
              let take = CGImageSourceCreateImageAtIndex(file, 0, nil) else {
            message = "Couldn’t read this take’s image file."
            return
        }
        let client = makeClient()
        let total = request.jobs.count * request.variants
        var done = 0
        for variant in 0..<request.variants {
            for job in request.jobs {
                if Task.isCancelled { message = "Stopped. Anything already painted is saved as a take."; return }
                done += 1
                let count = total > 1 ? "\(done) of \(total)" : "Painting"
                progress = "\(count)…"
                var result = Result(language: job.language)
                do {
                    let saved = try await paint(job, take: take, request: request, client: client, remaining: total - done,
                                                context: context) { [weak self] step in self?.progress = "\(count) · \(step)" }
                    (result.takeID, result.image) = (saved.id, saved.image)
                } catch {
                    if error is CancellationError || Task.isCancelled {
                        message = "Stopped. Anything already painted is saved as a take."
                        return
                    }
                    result.error = error.localizedDescription
                }
                results.append(result)
                // Every render would wait for the same timeout.
                if variant == 0, done == 1, result.error != nil, total > 1 {
                    message = "Stopped after the first render failed."
                    return
                }
            }
        }
    }

    private enum PaintError: LocalizedError {
        case noImage, cantCompose, clip(Int)
        var errorDescription: String? {
            switch self {
            case .noImage: "Draw Things finished without returning an image."
            case .cantCompose: "The painting couldn’t be put back into the take."
            case .clip(let n): "Draw Things returned \(n) images. Choose a still-image model."
            }
        }
    }

    private func paint(_ job: Job, take: CGImage, request: Request, client: any DrawThingsProvider, remaining: Int,
                       context: ModelContext, onStep: @escaping (String) -> Void) async throws -> (id: UUID, image: NSImage) {
        let size = CanvasSizing.dimensions(ratio: job.region.width / job.region.height, area: PageCrop.renderBudget)
        var config = request.config
        (config.width, config.height) = (size.w, size.h)
        (config.batchCount, config.batchSize, config.numFrames) = (1, 1, 0)
        // Written out, so the take's saved settings can reproduce it.
        config.seed = Int.random(in: 0...Int(UInt32.max))

        guard let sent = LetteringPaint.sent(take, region: job.region, width: size.w, height: size.h) else { throw PaintError.cantCompose }
        let ticket = RenderTicket(surface: .storyStudio, label: "Pages lettering", remaining: remaining)
        let images = try await ticket.run {
            try await client.generateImage(prompt: job.prompt, sourceImage: NSImage(cgImage: sent, size: NSSize(width: size.w, height: size.h)),
                                           mask: nil, config: config) { step in
                if case .sampling(let n, let of) = step { onStep("step \(n) of \(of)") }
            }
        }
        try Task.checkCancellation()
        guard let first = images.first else { throw PaintError.noImage }
        guard images.count == 1 else { throw PaintError.clip(images.count) }
        guard let painted = first.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw PaintError.noImage }
        let composed = await Task.detached(priority: .userInitiated) {
            LetteringPaint.pasted(painted, into: take, region: job.region, boxes: job.boxes)
        }.value
        guard let composed else { throw PaintError.cantCompose }

        let image = NSImage(cgImage: composed, size: NSSize(width: composed.width, height: composed.height))
        let record = try ImageStorageManager.createAndInsert(image: image, source: .generated, config: config,
                                                             prompt: job.prompt, in: context)
        RenderLedger.shared.attachOutput(ticket.id, path: record.filePath)
        add(record.id, job: job, request: request)
        try? context.save()
        return (record.id, image)
    }

    /// A new take at the end of the scene's list. The placed take stays placed.
    private func add(_ takeID: UUID, job: Job, request: Request) {
        let scene = request.scene
        if scene.approvedImageID == nil { scene.approvedImageID = PageLayoutController.takeID(for: scene) }
        scene.variantImageIDs.append(takeID)
        if !job.texts.isEmpty {
            scene.paintedLettering.append(.init(takeID: takeID, baseID: request.baseID, language: job.language, texts: job.texts))
        }
        scene.chapter?.project?.modifiedAt = Date()
    }
}
