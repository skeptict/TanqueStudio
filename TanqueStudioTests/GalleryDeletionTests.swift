import XCTest
import SwiftData
@testable import Tanque_Studio

/// Deleting gallery images: what scenes use them, what goes to the Trash, and
/// what stays when it can't. The Trash itself is always faked here.
@MainActor
final class GalleryDeletionTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = try ModelContainer(for: ModelStore.schema, configurations: [
            ModelConfiguration("gallery-deletion-tests", schema: ModelStore.schema, isStoredInMemoryOnly: true)])
    }

    override func tearDown() async throws { container = nil }

    /// Outside the container and with no grant, so its absence can't be verified.
    private func image(_ path: String = "/nowhere/\(UUID()).png", batch: UUID? = nil, frames: Int? = nil) -> TSImage {
        let image = TSImage(filePath: path, source: .generated, configJSON: frames.map { "{\"numFrames\": \($0)}" }, batchID: batch)
        context.insert(image)
        return image
    }

    private func scene(_ takes: [TSImage]) {
        let scene = StoryScene(title: "S")
        scene.variantImageIDs = takes.map(\.id)
        context.insert(scene)
    }

    private func ids() throws -> Set<UUID> { Set(try context.fetch(FetchDescriptor<TSImage>()).map(\.id)) }

    func testCountsScenesNotImages() {
        let a = image(), b = image(), c = image()
        scene([a, b]); scene([a])
        XCTAssertEqual(GalleryDeletion.scenesUsing([a, b], context: context), 2)
        XCTAssertEqual(GalleryDeletion.scenesUsing([b], context: context), 1)
        XCTAssertEqual(GalleryDeletion.scenesUsing([c], context: context), 0)
        XCTAssertTrue(GalleryDeletionRequest(.image, [b], context: context).message.contains("1 Story Studio scene uses it"))
        XCTAssertTrue(GalleryDeletionRequest(.all, [a, b, c], context: context).message.contains("2 Story Studio scenes use them"))
        XCTAssertFalse(GalleryDeletionRequest(.image, [c], context: context).message.contains("Story Studio"))
    }

    func testKeepingStoryImagesKeepsAUsedClipWholeButNotABatchOfStills() {
        let clip = UUID(), stills = UUID()
        let frames = (0..<3).map { _ in image(batch: clip, frames: 25) }
        let batch = (0..<3).map { _ in image(batch: stills) }
        let loose = image()
        scene([frames[1], batch[0]])
        let left = GalleryDeletion.unused(frames + batch + [loose], context: context)
        XCTAssertEqual(Set(left.map(\.id)), Set([batch[1].id, batch[2].id, loose.id]))
    }

    func testAFileThatCannotBeTrashedKeepsItsEntry() async throws {
        let good = image(), stuck = image()
        let failed = await GalleryDeletion.delete([good, stuck], context: context) { $0 == good.filePath }
        XCTAssertEqual(failed.map(\.id), [stuck.id])
        XCTAssertEqual(try ids(), [stuck.id])
        GalleryDeletion.forget(failed, context: context)
        XCTAssertTrue(try ids().isEmpty)
    }

    func testAnEntryWhoseFileIsAlreadyGoneIsStillRemoved() async throws {
        let gone = image(NSHomeDirectory() + "/gone-\(UUID()).png")
        let failed = await GalleryDeletion.delete([gone], context: context) { _ in false }
        XCTAssertTrue(failed.isEmpty)
        XCTAssertTrue(try ids().isEmpty)
    }

    func testEveryImageInALargeGalleryIsHandledOnce() async throws {
        let all = (0..<45).map { _ in image() }
        var trashed: [String] = []
        let failed = await GalleryDeletion.delete(all, context: context) { trashed.append($0); return true }
        XCTAssertTrue(failed.isEmpty)
        XCTAssertEqual(trashed, all.map(\.filePath))
        XCTAssertTrue(try ids().isEmpty)
    }

    func testGenerateLetsGoOfADeletedClipAndSelection() async {
        let clip = UUID()
        let frames = (0..<2).map { _ in image(batch: clip, frames: 25) }, other = image()
        let vm = GenerateViewModel()
        vm.seriesFrames = frames
        vm.selectedGalleryID = other.id
        _ = await GalleryDeletion.delete([frames[1]], context: context) { _ in true }
        XCTAssertTrue(vm.seriesFrames.isEmpty)
        XCTAssertEqual(vm.selectedGalleryID, other.id)
        _ = await GalleryDeletion.delete([other], context: context) { _ in true }
        XCTAssertNil(vm.selectedGalleryID)
    }
}
