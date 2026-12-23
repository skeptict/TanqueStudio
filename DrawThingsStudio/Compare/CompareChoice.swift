import AppKit
import Observation
import SwiftData

// MARK: - Compare board: choosing the images
//
// What's ⌘-clicked for Compare on the screen you're on. Held by DashboardRootView, so the
// screen's own Compare button and ⌘K's "Compare … Selected" act on the same choice. It
// belongs to one screen at a time and is dropped when you leave it.

@MainActor @Observable
final class CompareChoice {
    enum Source: String {
        case filmstrip, renderQueue = "Render Queue", styleBrowser = "Style Browser"
    }

    private(set) var source: Source = .filmstrip
    /// Gallery image ids, queue job ids, or style keys, in the order chosen.
    private(set) var ids: [String] = []

    var canCompare: Bool { ids.count >= 2 }

    static var tooMany: String { "Compare takes up to \(CompareSession.maxImages) images" }

    /// Adds or takes out one. False when the board is already full.
    @discardableResult
    func toggle(_ id: String, in source: Source) -> Bool {
        if self.source != source { ids = []; self.source = source }
        if let i = ids.firstIndex(of: id) {
            ids.remove(at: i)
        } else {
            guard ids.count < CompareSession.maxImages else { return false }
            ids.append(id)
        }
        return true
    }

    /// Where `id` stands in the choice, counted from 1; nil when it isn't chosen.
    func number(of id: String, in source: Source) -> Int? {
        guard self.source == source else { return nil }
        return ids.firstIndex(of: id).map { $0 + 1 }
    }

    func count(in source: Source) -> Int { self.source == source ? ids.count : 0 }

    func clear() { if !ids.isEmpty { ids = [] } }
}

// MARK: - Items from each source

@MainActor
enum CompareSources {
    private static func image(_ id: UUID, in context: ModelContext) -> TSImage? {
        var descriptor = FetchDescriptor<TSImage>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    /// Filmstrip images, in the order given. One deleted meanwhile is left out.
    static func gallery(_ ids: [String], in context: ModelContext) -> [CompareItem] {
        ids.compactMap { UUID(uuidString: $0) }
            .compactMap { image($0, in: context) }
            .map { CompareItem(gallery: $0) }
    }

    /// Whether a job has a still to compare. Clips are left out, as in the filmstrip.
    static func isComparable(_ job: RenderQueueJob) -> Bool {
        job.status == .succeeded && (job.resultFrameCount ?? 1) <= 1
            && (job.resultImageID != nil || job.resultImagePath != nil)
    }

    /// The jobs' results, in the order given. When the jobs were rendered from different
    /// source images, each says which: the image's own metadata doesn't.
    static func queue(_ jobs: [RenderQueueJob], in context: ModelContext) -> [CompareItem] {
        let jobs = jobs.filter(isComparable)
        var sources: [Data] = []
        for case let data? in jobs.map(\.sourceImageData) where !sources.contains(data) { sources.append(data) }
        let sourcesDiffer = Set(jobs.map(\.sourceImageData)).count > 1

        var seen: Set<UUID> = []
        return jobs.compactMap { job in
            // Jobs finished before resultImageID existed only have the path.
            guard let id = job.resultImageID
                    ?? job.resultImagePath.flatMap({ RenderQueueImageResolver.imageID(forPath: $0, in: context) }),
                  seen.insert(id).inserted,
                  let result = image(id, in: context) else { return nil }
            var tag: CompareTag?
            if sourcesDiffer {
                let n = job.sourceImageData.flatMap { sources.firstIndex(of: $0) }
                tag = CompareTag(kind: "Source image", value: n.map { "source \($0 + 1)" } ?? "no source")
            }
            return CompareItem(gallery: result, tag: tag)
        }
    }

    /// Rendered styles from one set, in the order given, each labelled with its style's
    /// name. They live in the set's own folder, not the gallery.
    static func styles(_ keys: [String], in set: StyleBrowserSet, controller: StyleBrowserController) -> [CompareItem] {
        let byKey = Dictionary((controller.library + controller.hiddenStyles).map { ($0.key, $0) },
                               uniquingKeysWith: { a, _ in a })
        let config = set.config
        return keys.compactMap { key in
            guard let style = byKey[key], controller.isRendered(style, in: set),
                  let render = set.renders[key], let file = render.file else { return nil }
            // The words it was rendered from, when the style has been edited since.
            let rendered = StyleEntry(name: style.name, prompt: render.stylePrompt ?? style.prompt,
                                      section: style.section, key: style.key)
            let metadata = ImageStorageManager
                .encodeConfig(config, prompt: StyleLibrary.styledPrompt(style: rendered, subject: set.subject))
                .flatMap(ImageStorageManager.decodeConfigJSON)
            let thumb = render.thumb.map { controller.store.url(for: $0, in: set) }
            return CompareItem(id: UUID(), url: controller.store.url(for: file, in: set),
                               thumbnail: thumb.flatMap { NSImage(contentsOf: $0) },
                               metadata: metadata, galleryID: nil,
                               tag: CompareTag(kind: "Style", value: StyleLibrary.displayName(style.name)))
        }
    }
}
