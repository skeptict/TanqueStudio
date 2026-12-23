import XCTest
import SwiftData
@testable import Tanque_Studio

/// Where Compare's images come from: what's chosen, queue results and style sets.
@MainActor
final class CompareSourcesTests: XCTestCase {

    // MARK: Choosing

    func testChoiceKeepsOrderTogglesAndStopsAtTheLimit() {
        let c = CompareChoice()
        c.toggle("a", in: .filmstrip); c.toggle("b", in: .filmstrip); c.toggle("c", in: .filmstrip)
        c.toggle("a", in: .filmstrip)
        XCTAssertEqual(c.ids, ["b", "c"])
        XCTAssertEqual(c.number(of: "c", in: .filmstrip), 2)
        XCTAssertNil(c.number(of: "c", in: .renderQueue))
        c.clear()
        for i in 0..<CompareSession.maxImages { XCTAssertTrue(c.toggle("\(i)", in: .filmstrip)) }
        XCTAssertFalse(c.toggle("one more", in: .filmstrip))
        XCTAssertEqual(c.ids.count, CompareSession.maxImages)
        XCTAssertTrue(c.toggle("0", in: .filmstrip), "taking one out still works when full")
    }

    func testChoosingOnAnotherScreenStartsOver() {
        let c = CompareChoice()
        c.toggle("a", in: .filmstrip); c.toggle("b", in: .filmstrip)
        c.toggle("job", in: .renderQueue)
        XCTAssertEqual(c.ids, ["job"])
        XCTAssertFalse(c.canCompare)
    }

    // MARK: Delete rejected

    /// It deletes only the rejects, and one whose file couldn't be trashed stays on the
    /// board and in the gallery.
    func testDeleteRejectedKeepsWhatCouldNotBeTrashed() async throws {
        let context = try makeContext()
        let jobs = try (0..<4).map { try job($0, strength: Double($0) / 10, in: context) }
        let s = CompareSession(items: CompareSources.queue(jobs, in: context), source: "Render Queue")
        XCTAssertEqual(s.items.count, 4)
        let rejected = Array(s.items.prefix(2))
        rejected.forEach { s.mark($0.id, .reject) }

        let images = s.rejectedImages(in: context)
        XCTAssertEqual(Set(images.map(\.id)), Set(rejected.compactMap(\.galleryID)))
        let request = GalleryDeletionRequest(.rejected, images, context: context)
        XCTAssertEqual(request.button, "Delete 2 Images")
        XCTAssertTrue(request.message.contains("Trash"))

        let trashable = images[0].filePath, trashedID = images[0].id, stuckID = images[1].id
        // The stuck file is outside the container with no grant, so it can't be called missing.
        images[1].filePath = "/nowhere/\(UUID()).png"
        _ = await GalleryDeletion.delete(images, context: context) { $0 == trashable }
        s.removeDeleted(in: context)
        XCTAssertEqual(s.items.count, 3)
        XCTAssertFalse(s.items.contains { $0.galleryID == trashedID })
        XCTAssertEqual(s.rejects.compactMap { s.item($0)?.galleryID }, [stuckID])
    }

    // MARK: Render Queue

    private var container: ModelContainer!

    private func makeContext() throws -> ModelContext {
        container = try ModelContainer(for: ModelStore.schema, configurations: [
            ModelConfiguration(schema: ModelStore.schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)])
        return ModelContext(container)
    }

    private func job(_ order: Int, strength: Double = 1, source: Data? = nil, in context: ModelContext) throws -> RenderQueueJob {
        var config = DrawThingsGenerationConfig(model: "test.ckpt")
        config.seed = 7
        config.strength = strength
        let image = TSImage(filePath: "/tmp/none-\(UUID()).png", source: .generated,
                            configJSON: ImageStorageManager.encodeConfig(config, prompt: "a fox"))
        context.insert(image)
        let job = RenderQueueJob(order: order, prompt: "a fox", configJSON: "{}")
        job.status = .succeeded
        job.resultImageID = image.id
        job.sourceImageData = source
        context.insert(job)
        return job
    }

    /// Pending and failed jobs, clips, and results deleted from the gallery are left out.
    func testQueueKeepsOnlyStillsThatExist() throws {
        let context = try makeContext()
        let good = try job(0, in: context), alsoGood = try job(1, strength: 0.5, in: context)
        let pending = try job(2, in: context); pending.status = .pending
        let clip = try job(3, in: context); clip.resultFrameCount = 25
        let deleted = try job(4, in: context); deleted.resultImageID = UUID()
        let items = CompareSources.queue([good, alsoGood, pending, clip, deleted], in: context)
        XCTAssertEqual(items.map(\.galleryID), [good.resultImageID, alsoGood.resultImageID])
        XCTAssertNil(items[0].tag, "no source images, so nothing to say about them")
        XCTAssertEqual(CompareLayout(items.map(\.entry)).shape, .row(key: "strength"))
    }

    /// Two sources by two strengths is a full grid, though no image's metadata names its source.
    func testDifferentSourceImagesCountAsASetting() throws {
        let context = try makeContext()
        let a = Data([1]), b = Data([2])
        let jobs = [try job(0, strength: 0.4, source: a, in: context), try job(1, strength: 0.8, source: a, in: context),
                    try job(2, strength: 0.4, source: b, in: context), try job(3, strength: 0.8, source: b, in: context)]
        let layout = CompareLayout(CompareSources.queue(jobs, in: context).map(\.entry))
        guard case .grid(let column, let row) = layout.shape else { return XCTFail("\(layout.shape)") }
        XCTAssertEqual(Set([column, row]), ["tag", "strength"])
        XCTAssertEqual(layout.varying, ["Source image", "Strength"])
        XCTAssertTrue(layout.labels.values.contains { $0.hasPrefix("source 2 ") }, "\(layout.labels)")
    }

    // MARK: Style Browser

    /// Styles are labelled with their names, not "prompt 1", and lie in the order chosen.
    /// The prompt is the one each was rendered from.
    func testStylesAreLabelledByName() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("compare-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = StyleBrowserStore(root: root)
        let controller = StyleBrowserController(store: store)
        let styles = Array(controller.library.prefix(3))
        XCTAssertEqual(styles.count, 3)
        var set = StyleBrowserSet(subject: "a fox", config: DrawThingsGenerationConfig(model: "test.ckpt"), negativePrompt: "")
        for style in styles.prefix(2) {
            let file = "images/\(StyleLibrary.fileStem(for: style)).png"
            let url = store.url(for: file, in: set)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([0]).write(to: url)
            set.renders[style.key] = StyleRender(file: file, thumb: nil, renderedAt: Date(), errorMessage: nil,
                                                 stylePrompt: "the old words")
        }
        let items = CompareSources.styles([styles[1].key, styles[0].key, styles[2].key], in: set, controller: controller)
        XCTAssertEqual(items.count, 2, "the unrendered one is left out")
        XCTAssertTrue(items.allSatisfy { $0.galleryID == nil && $0.prompt.contains("the old words") })
        let layout = CompareLayout(items.map(\.entry))
        XCTAssertEqual(layout.shape, .row(key: "tag"))
        XCTAssertEqual(layout.varying, ["Style"])
        XCTAssertFalse(layout.common.contains("same prompt"), "each style brings its own prompt")
        XCTAssertEqual(layout.columnHeads, [styles[1], styles[0]].map { StyleLibrary.displayName($0.name) })
        XCTAssertEqual(items[0].sendState(current: CompareItem.neutral).config.seed, set.seed)
    }
}
