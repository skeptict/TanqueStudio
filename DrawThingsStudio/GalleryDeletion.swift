//
//  GalleryDeletion.swift
//  TanqueStudio
//
//  The one way images leave the gallery: files go to the Trash, entries go from
//  the database, and the question asked first says how many Story Studio scenes
//  use them. Shared by Generate's filmstrip and the Pages gallery.
//

import SwiftUI
import SwiftData

extension Notification.Name {
    /// Posted just before entries are deleted, with their ids as the object (`Set<UUID>`),
    /// so nothing keeps a selection of, or a reference to, a deleted record.
    static let tanqueGalleryWillDelete = Notification.Name("tanqueGalleryWillDelete")
}

@MainActor
enum GalleryDeletion {

    // MARK: Story use

    /// Every image each scene lists as a take, one set per scene.
    static func takesByScene(_ context: ModelContext) -> [Set<UUID>] {
        ((try? context.fetch(FetchDescriptor<StoryScene>())) ?? []).map { scene in
            Set(scene.variantImageIDs + [scene.approvedImageID].compactMap { $0 })
        }
    }

    static func scenesUsing(_ images: [TSImage], context: ModelContext) -> Int {
        let ids = Set(images.map(\.id))
        return takesByScene(context).filter { !$0.isDisjoint(with: ids) }.count
    }

    /// The images no scene uses. A clip with one frame in a scene is kept whole.
    static func unused(_ images: [TSImage], context: ModelContext) -> [TSImage] {
        let used = takesByScene(context).reduce(into: Set<UUID>()) { $0.formUnion($1) }
        let clips = Set(images.filter { used.contains($0.id) && isVideoFrame($0) }.compactMap(\.batchID))
        return images.filter { image in
            !used.contains(image.id) && !(image.batchID.map(clips.contains) ?? false)
        }
    }

    static func isVideoFrame(_ image: TSImage) -> Bool {
        guard let json = image.configJSON, json.contains("\"numFrames\""),
              let frames = ImageStorageManager.decodeConfigJSON(json)?.numFrames else { return false }
        return frames > 1
    }

    // MARK: Files

    /// Whether this entry's file is *verifiably* gone.
    ///
    /// A bare `FileManager.fileExists` is not enough: this app is sandboxed, and
    /// the gallery folder is usually outside its container (`~/Desktop/…`), so
    /// an unscoped check reports "missing" for files that are sitting right
    /// there. Acting on that would delete rows for perfectly good images.
    ///
    /// So a row counts as missing only on a *definitive* negative — checked
    /// under a live security-scoped grant, or inside the container where no
    /// grant is needed. When neither applies the answer is unknowable, and the
    /// row is left alone: never delete what could not be verified.
    static func isDefinitelyMissing(_ path: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        if let exists = ImageFolderAccess.withScopedFolder(containing: url, body: {
            FileManager.default.fileExists(atPath: path)
        }) {
            return !exists
        }
        return path.hasPrefix(NSHomeDirectory() + "/") && !FileManager.default.fileExists(atPath: path)
    }

    /// Moves a file to the Trash, under the folder's security-scoped grant when it
    /// needs one. False if it is still where it was.
    static func moveToTrash(_ path: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        func trash() -> Bool { (try? FileManager.default.trashItem(at: url, resultingItemURL: nil)) != nil }
        return ImageFolderAccess.withScopedFolder(containing: url, body: trash) ?? trash()
    }

    // MARK: Deleting

    /// Trashes each image's file and deletes its entry. An entry whose file couldn't be
    /// moved is kept and returned, so a file is never left behind unnoticed.
    ///
    /// The Trash takes about 4 ms a file, so a big gallery is done in short stretches
    /// that let the window keep drawing.
    static func delete(_ images: [TSImage], context: ModelContext,
                       trash: (String) -> Bool = moveToTrash) async -> [TSImage] {
        var failed: [TSImage] = []
        for start in stride(from: 0, to: images.count, by: 20) {
            if start > 0 { try? await Task.sleep(for: .milliseconds(5)) }
            let batch = images[start..<min(start + 20, images.count)].filter { !$0.isDeleted && $0.modelContext != nil }
            let gone = batch.filter { trash($0.filePath) || isDefinitelyMissing($0.filePath) }
            let goneIDs = Set(gone.map(\.id))
            failed += batch.filter { !goneIDs.contains($0.id) }
            forget(gone, context: context)
        }
        return failed
    }

    /// Deletes entries only, leaving any files alone.
    static func forget(_ images: [TSImage], context: ModelContext) {
        guard !images.isEmpty else { return }
        NotificationCenter.default.post(name: .tanqueGalleryWillDelete, object: Set(images.map(\.id)))
        images.forEach { context.delete($0) }
        try? context.save()
    }
}

// MARK: - Asking first

struct GalleryDeletionRequest {
    enum Kind { case image, clip, all, allUnused, rejected }
    let kind: Kind
    let images: [TSImage]
    /// Scenes that use any of them, counted when the question is asked.
    let scenes: Int

    @MainActor
    init(_ kind: Kind, _ images: [TSImage], context: ModelContext) {
        self.kind = kind
        self.images = images
        scenes = GalleryDeletion.scenesUsing(images, context: context)
    }

    private var count: String { "\(images.count) \(images.count == 1 ? "Image" : "Images")" }

    var title: String {
        switch kind {
        case .image: "Delete Image?"
        case .clip: "Delete Video Series?"
        case .all: "Delete Every Image?"
        case .allUnused: "Delete Images Not Used in Stories?"
        case .rejected: "Delete Rejected Images?"
        }
    }

    var button: String {
        switch kind {
        case .image: "Delete"
        case .clip: "Delete \(images.count) Frames"
        case .all, .allUnused, .rejected: "Delete \(count)"
        }
    }

    var message: String {
        let what = switch kind {
        case .image: "This removes the image from the gallery and moves its file to the Trash."
        case .clip: "This removes every frame of this video series from the gallery and moves the files to the Trash."
        case .all: "This removes everything from the gallery and moves the files to the Trash. Render Queue jobs stay, without their full-size results."
        case .allUnused: "This removes them from the gallery and moves their files to the Trash. Images used by Story Studio scenes are kept. Render Queue jobs stay, without their full-size results."
        case .rejected: "This removes \(images.count == 1 ? "the image" : "the images") you rejected from the gallery and moves \(images.count == 1 ? "its file" : "the files") to the Trash. Render Queue jobs stay, without their full-size results."
        }
        guard scenes > 0 else { return what }
        let them = images.count == 1 ? "it" : "them"
        return what + "\n\n\(scenes) Story Studio \(scenes == 1 ? "scene uses" : "scenes use") \(them), so \(scenes == 1 ? "its" : "their") pictures will be missing there and on your pages. Putting files back from the Trash won't reconnect them."
    }
}

extension View {
    /// Asks about `request`, then deletes, and says so if a file couldn't be moved.
    func confirmsGalleryDeletion(_ request: Binding<GalleryDeletionRequest?>, onDeleted: @escaping () -> Void = {}) -> some View {
        modifier(GalleryDeletionConfirmation(request: request, onDeleted: onDeleted))
    }
}

private struct GalleryDeletionConfirmation: ViewModifier {
    @Binding var request: GalleryDeletionRequest?
    let onDeleted: () -> Void

    @Environment(\.modelContext) private var modelContext
    @State private var failed: [TSImage] = []

    func body(content: Content) -> some View {
        content
            .alert(request?.title ?? "", isPresented: Binding(
                get: { request != nil }, set: { if !$0 { request = nil } }
            ), presenting: request) { asked in
                Button("Cancel", role: .cancel) { request = nil }
                Button(asked.button, role: .destructive) {
                    request = nil
                    Task {
                        let left = await GalleryDeletion.delete(asked.images, context: modelContext)
                        onDeleted()
                        failed = left
                    }
                }
            } message: { asked in
                Text(asked.message)
            }
            .background(
                // A second alert on the same view replaces the first.
                Color.clear.alert("Couldn't Move to the Trash", isPresented: Binding(
                    get: { !failed.isEmpty }, set: { if !$0 { failed = [] } }
                ), presenting: failed) { images in
                    Button("Keep in Gallery", role: .cancel) { failed = [] }
                    Button("Remove from Gallery Only", role: .destructive) {
                        GalleryDeletion.forget(images, context: modelContext)
                        failed = []
                        onDeleted()
                    }
                } message: { images in
                    Text("\(images.count) \(images.count == 1 ? "file" : "files") couldn't be moved, so \(images.count == 1 ? "it is" : "they are") still in your gallery. The folder may have moved, or Tanque Studio may have lost access to it. Removing from the gallery only leaves any files where they are.")
                }
            )
    }
}
