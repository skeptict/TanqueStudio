//
//  StyleBrowserController.swift
//  TanqueStudio
//
//  Renders Style Browser previews: one direct client.generateImage call per
//  style, sequential, each inside its own try/catch so one bad style can't stop
//  the rest. Modeled on RenderQueueController.
//
//  Owned by DashboardRootView, not its section, so a batch keeps running — and
//  stays controllable — after the user leaves it. RenderQueueController is
//  owned the same way, for the same reason.
//

import Foundation
import AppKit
import os

@MainActor
@Observable
final class StyleBrowserController {

    enum RenderError: Error, LocalizedError {
        case noModel
        case videoModel(String)
        case noImageReturned
        case otherSetBusy
        case returnedAClip(Int)

        var errorDescription: String? {
            switch self {
            case .noModel:
                return "This set has no model. Pick one in Generate, then create a new set."
            case .videoModel(let model):
                return "\(model) is a video model. Style previews are stills — pick an image model in Generate and create a new set."
            case .noImageReturned:
                return "Draw Things returned no image."
            case .otherSetBusy:
                return "Another set is rendering. Finish or cancel that batch first."
            case .returnedAClip(let count):
                return "Draw Things returned \(count) frames for a still."
            }
        }
    }

    /// The bundled library, untouched.
    let bundled: [StyleEntry]
    /// Your additions, edits and hidden styles. See StyleLibraryOverlay.
    private(set) var overlay: StyleLibraryOverlay = .empty
    /// What you browse: `bundled` with `overlay` applied. Hidden styles aren't in it.
    private(set) var library: [StyleEntry] = []
    /// Set when user-styles.json can't be read or written. While it couldn't be
    /// read, nothing is saved over it.
    private(set) var stylesError: String?
    @ObservationIgnored private var overlayUnreadable = false
    private(set) var sets: [StyleBrowserSet] = []
    var selectedSetID: UUID?
    /// A subject sent from elsewhere (the Writing Desk). The view opens a new
    /// set with it the next time it appears, then clears it.
    var pendingSubject: String?
    /// The grid's filters. Kept here rather than in the view so they survive leaving
    /// the Style Browser, like the selected set and the batch itself.
    var searchText = ""
    var section: String?
    var renderedOnly = false
    var source: StyleSourceFilter = .all
    /// The collection the grid is filtered to, or nil for every style.
    var selectedCollectionID: UUID?

    /// Favorites first, then the user's own. Never empty.
    private(set) var collections: [StyleCollection] = []
    /// Set when collections.json couldn't be written — the change holds for this
    /// session but would be lost on relaunch, so the view says so.
    private(set) var collectionsSaveError: String?

    private(set) var isRunning = false
    private(set) var isPaused = false
    private(set) var currentStyle: StyleEntry?
    private(set) var completed = 0
    private(set) var total = 0
    /// The last batch the controller refused to start, for the view to show.
    var refusal: String?
    /// Set when the running set's model isn't in Draw Things' list. A warning, not a
    /// refusal: Bridge Mode renders models that aren't on disk. See `ModelAvailability`.
    private(set) var modelWarning: String?
    /// The set `modelWarning` is about, so the view shows it only on that set.
    private(set) var modelWarningSetID: UUID?

    /// Successful renders this session, for the "about N minutes" estimate.
    private(set) var renderCount = 0
    private(set) var renderSeconds: TimeInterval = 0
    var averageRenderSeconds: TimeInterval? { renderCount > 0 ? renderSeconds / Double(renderCount) : nil }

    let store: StyleBrowserStore
    @ObservationIgnored private let makeClient: () -> any DrawThingsProvider
    @ObservationIgnored private var runTask: Task<Void, Never>?
    /// Pause was pressed; the style in flight finishes first. Observed so the
    /// view can say so — otherwise the press looks like it did nothing.
    private(set) var pauseRequested = false
    /// Bumped per batch. A cancelled request can take a moment to come back; its
    /// loop must not then mark a batch started in the meantime as finished.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private let logger = Logger(subsystem: "tanque.org.TanqueStudio", category: "StyleBrowser")

    /// `library` is the bundled library; your overlay is read from `store` and applied.
    init(library: [StyleEntry] = StyleLibrary.loadBundled(),
         store: StyleBrowserStore = StyleBrowserStore(),
         makeClient: @escaping () -> any DrawThingsProvider = { AppSettings.shared.createDrawThingsClient() }) {
        self.bundled = library
        self.store = store
        self.makeClient = makeClient
        do {
            overlay = try store.loadOverlay()
        } catch {
            overlayUnreadable = true
            stylesError = "Couldn't read your styles (user-styles.json): \(error.localizedDescription). "
                + "Showing the default library; changes won't be saved until the file is fixed or removed."
            logger.error("Couldn't read user-styles.json: \(error.localizedDescription, privacy: .public)")
        }
        self.library = StyleLibrary.merged(library, overlay: overlay)
        reloadSets()
        collections = store.loadCollections()
    }

    var selectedSet: StyleBrowserSet? {
        sets.first { $0.id == selectedSetID } ?? sets.first
    }

    func reloadSets() {
        sets = store.loadSets()
    }

    // MARK: - Collections

    var favorites: StyleCollection { collections.first(where: \.isFavorites) ?? .favorites() }

    var selectedCollection: StyleCollection? {
        collections.first { $0.id == selectedCollectionID }
    }

    func contains(_ style: StyleEntry, in collectionID: UUID) -> Bool {
        collections.first { $0.id == collectionID }?.styleNames.contains(style.key) ?? false
    }

    func isFavorite(_ style: StyleEntry) -> Bool { contains(style, in: StyleCollection.favoritesID) }

    func toggleFavorite(_ style: StyleEntry) { toggle(style, in: StyleCollection.favoritesID) }

    /// Adds the style if it isn't in the collection, removes it if it is.
    func toggle(_ style: StyleEntry, in collectionID: UUID) {
        guard let index = collections.firstIndex(where: { $0.id == collectionID }) else { return }
        if let at = collections[index].styleNames.firstIndex(of: style.key) {
            collections[index].styleNames.remove(at: at)
        } else {
            collections[index].styleNames.append(style.key)
        }
        saveCollections()
    }

    /// Keys in a collection that aren't in the library — only possible if the bundled
    /// library ever changes. Shown, never silently dropped. A hidden style isn't
    /// missing: it's still there, just out of the grid.
    func missingStyles(in collection: StyleCollection) -> [String] {
        let known = Set(allStyles.map(\.key))
        return collection.styleNames.filter { !known.contains($0) }
    }

    /// Returns nil for a blank name. Optionally starts with one style in it.
    @discardableResult
    func createCollection(named name: String, with style: StyleEntry? = nil) -> StyleCollection? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let collection = StyleCollection(id: UUID(), name: trimmed, styleNames: style.map { [$0.key] } ?? [])
        collections.append(collection)
        saveCollections()
        return collection
    }

    /// Favorites keeps its name.
    func renameCollection(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, id != StyleCollection.favoritesID,
              let index = collections.firstIndex(where: { $0.id == id }) else { return }
        collections[index].name = trimmed
        saveCollections()
    }

    /// Favorites can't be deleted. The styles and their renders are untouched —
    /// only the list goes.
    func deleteCollection(_ id: UUID) {
        guard id != StyleCollection.favoritesID else { return }
        collections.removeAll { $0.id == id }
        if selectedCollectionID == id { selectedCollectionID = nil }
        saveCollections()
    }

    private func saveCollections() {
        do {
            try store.saveCollections(collections)
            collectionsSaveError = nil
        } catch {
            collectionsSaveError = "Couldn't save collections: \(error.localizedDescription)"
            logger.error("Couldn't save style collections: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Sets

    /// Snapshots the live Generate config — a read; nothing is written back to it.
    @discardableResult
    func createSet(subject: String, config: DrawThingsGenerationConfig, negativePrompt: String) throws -> StyleBrowserSet {
        let set = StyleBrowserSet(subject: subject, config: config, negativePrompt: negativePrompt)
        try store.save(set)
        sets.insert(set, at: 0)
        selectedSetID = set.id
        return set
    }

    /// Deletes a set and everything rendered into it. Refused while a batch runs,
    /// since the batch may be writing into that very folder.
    func deleteSet(_ id: UUID) throws {
        guard !isRunning, let set = sets.first(where: { $0.id == id }) else { return }
        try store.deleteSet(set)
        sets.removeAll { $0.id == id }
        if selectedSetID == id { selectedSetID = nil }
        if runningSetID == id { queue = []; runningSetID = nil; isPaused = false }
    }

    func isRendered(_ style: StyleEntry, in set: StyleBrowserSet) -> Bool {
        store.isRendered(style, in: set)
    }

    // MARK: - Rendering

    /// The styles waiting behind the one rendering, in order.
    private(set) var queue: [StyleEntry] = []
    /// The set the running or paused batch renders into. A queue belongs to one set.
    private(set) var runningSetID: UUID?

    func isQueued(_ style: StyleEntry) -> Bool { queue.contains { $0.key == style.key } }

    /// The style rendering now, matched by key so an edited copy still matches.
    func isCurrent(_ style: StyleEntry) -> Bool { currentStyle?.key == style.key }

    /// 1-based place in the queue, for the card's "Queued · 2nd".
    func queuePosition(of style: StyleEntry) -> Int? {
        queue.firstIndex { $0.key == style.key }.map { $0 + 1 }
    }

    /// Renders `styles` into the set, in order, skipping ones already on disk.
    /// `force` re-renders them anyway (the detail view's Re-render). While a batch
    /// is running or paused on this set, the styles join the end of its queue
    /// instead; for another set they're refused, so a click can never quietly
    /// render into a set you aren't looking at.
    @discardableResult
    func render(_ styles: [StyleEntry], inSet setID: UUID, force: Bool = false) -> Task<Void, Never>? {
        guard let set = sets.first(where: { $0.id == setID }) else { return nil }
        refusal = nil

        if isRunning || isPaused {
            guard setID == runningSetID else {
                refusal = RenderError.otherSetBusy.localizedDescription
                return runTask
            }
            enqueue(styles, in: set, force: force)
            return runTask
        }

        let config = set.config
        // By model, not by numFrames: a still config can carry a numFrames left over
        // from a video model (the set sends 1 regardless, see StyleBrowserSet.config),
        // and 0 means "the model's default", which for a video model is a clip.
        if config.model.isEmpty {
            refusal = RenderError.noModel.localizedDescription
            return nil
        }
        if config.isVideoModel {
            refusal = RenderError.videoModel(config.model).localizedDescription
            return nil
        }

        queue = []
        completed = 0
        total = 0
        enqueue(styles, in: set, force: force)
        guard !queue.isEmpty else { return nil }
        runningSetID = setID
        return startLoop(in: set)
    }

    /// Adds styles to the end of the queue, skipping ones already queued, the one
    /// in flight, and — unless forced — ones already rendered.
    private func enqueue(_ styles: [StyleEntry], in set: StyleBrowserSet, force: Bool) {
        for style in styles where !isQueued(style) && !isCurrent(style)
            && (force || !store.isRendered(style, in: set)) {
            queue.append(style)
            total += 1
        }
    }

    /// Takes a waiting style back out of the queue.
    func dequeue(_ style: StyleEntry) {
        guard let index = queue.firstIndex(where: { $0.key == style.key }) else { return }
        queue.remove(at: index)
        total -= 1
    }

    /// Drains the queue. Shared by a fresh batch and Resume.
    private func startLoop(in set: StyleBrowserSet) -> Task<Void, Never> {
        isRunning = true
        isPaused = false
        pauseRequested = false
        generation += 1
        let batch = generation
        let setID = set.id
        let config = set.config

        let task = Task { [weak self] in
            guard let self else { return }
            let client = self.makeClient()
            // Once per batch. A failed fetch leaves the list empty, which doesn't warn.
            let known = (try? await client.fetchModels()) ?? []
            self.modelWarningSetID = setID
            self.modelWarning = ModelAvailability.isAvailable(config.model, in: known)
                ? nil
                : ModelAvailability.unlistedWarning(for: [config.model], outputs: "these previews")

            while !self.queue.isEmpty {
                if Task.isCancelled || self.generation != batch { break }
                if self.pauseRequested {
                    self.pauseRequested = false
                    self.isPaused = true
                    break
                }
                let style = self.queue.removeFirst()
                self.currentStyle = style
                let prompt = StyleLibrary.styledPrompt(style: style, subject: set.subject)
                let started = Date()
                var render: StyleRender
                // Render ledger: "Style Browser · Ukiyo-e", with the styles still queued.
                let ticket = RenderTicket(surface: .styleBrowser, label: "Style Browser · \(style.name)",
                                          remaining: self.queue.count)
                do {
                    let images = try await ticket.run {
                        try await client.generateImage(prompt: prompt, config: config, onProgress: nil)
                    }
                    guard let image = images.first else { throw RenderError.noImageReturned }
                    guard images.count == 1 else { throw RenderError.returnedAClip(images.count) }
                    render = try self.store.writeRender(image, for: style, in: set, config: config, prompt: prompt)
                    if let file = render.file {
                        RenderLedger.shared.attachOutput(ticket.id, path: self.store.url(for: file, in: set).path)
                    }
                    self.renderCount += 1
                    self.renderSeconds += Date().timeIntervalSince(started)
                } catch {
                    // Stop, not a failure. Checked on the task too, in case a
                    // cancelled request surfaces as some other error.
                    if error is CancellationError || Task.isCancelled { break }
                    render = StyleRender(renderedAt: Date(), errorMessage: error.localizedDescription)
                    self.logger.error("Style \(style.name, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
                }
                self.record(render, for: style, inSet: setID)
                if self.generation == batch { self.completed += 1 }
            }

            if self.generation == batch {
                self.isRunning = false
                self.currentStyle = nil
                self.pauseRequested = false
                if !self.isPaused { self.runningSetID = nil }
            }
        }
        runTask = task
        return task
    }

    /// Stops starting new styles; the one in flight finishes.
    func pause() {
        guard isRunning else { return }
        pauseRequested = true
    }

    /// Picks the queue back up, counting on from where it paused: "38 / 47", not "1 / 10".
    @discardableResult
    func resume() -> Task<Void, Never>? {
        guard isPaused, let setID = runningSetID,
              let set = sets.first(where: { $0.id == setID }) else { return nil }
        guard !queue.isEmpty else {
            isPaused = false
            runningSetID = nil
            return nil
        }
        return startLoop(in: set)
    }

    /// Stops now and empties the queue.
    func cancel() {
        runTask?.cancel()
        generation += 1
        pauseRequested = false
        queue = []
        runningSetID = nil
        isRunning = false
        isPaused = false
        currentStyle = nil
    }

    /// Writes set.json after every render, so a crash loses at most the style in flight.
    /// A failed Re-render keeps the image it was replacing — the PNG is untouched on
    /// disk, so dropping its record would only hide a good render behind the error.
    private func record(_ render: StyleRender, for style: StyleEntry, inSet setID: UUID) {
        guard let index = sets.firstIndex(where: { $0.id == setID }) else { return }
        var render = render
        let previous = sets[index].renders[style.key]
        if render.file == nil, var previous, previous.file != nil {
            previous.errorMessage = render.errorMessage
            render = previous
        } else if let previous, render.file != nil, previous.file != nil, previous.file != render.file {
            // One of your styles, renamed since its last render: its files moved.
            store.removeFiles(of: previous, in: sets[index])
        }
        sets[index].renders[style.key] = render
        do {
            try store.save(sets[index])
        } catch {
            logger.error("Couldn't save style set \(setID, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }
}

extension StyleRender {
    init(renderedAt: Date, errorMessage: String) {
        self.init(file: nil, thumb: nil, renderedAt: renderedAt, errorMessage: errorMessage)
    }
}

// MARK: - Your styles

enum StyleSourceFilter: String, CaseIterable, Identifiable {
    case all, mine, hidden
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: "All"
        case .mine: "Mine"
        case .hidden: "Hidden"
        }
    }
}

enum StyleEditError: Error, LocalizedError, Equatable {
    case emptyName
    case emptyPrompt
    case duplicateName(String)
    case unknownCategory(String)
    case unknownStyle
    case cantSave

    var errorDescription: String? {
        switch self {
        case .emptyName: "Give the style a name."
        case .emptyPrompt: "Write the style paragraph."
        case .duplicateName(let name): "There's already a style called \u{201C}\(name)\u{201D}. Pick another name."
        case .unknownCategory(let name): "\u{201C}\(name)\u{201D} isn't one of the categories."
        case .unknownStyle: "That style isn't in the library any more."
        case .cantSave: "Your styles file couldn't be read, so changes aren't being saved. Fix or remove user-styles.json first."
        }
    }
}

extension StyleBrowserController {

    /// Every style, hidden ones included: the bundled ones as edited, then yours.
    var allStyles: [StyleEntry] {
        StyleLibrary.editedBundled(bundled, overlay: overlay) + overlay.added
    }

    /// Bundled styles you removed, in bundled order, as edited.
    var hiddenStyles: [StyleEntry] {
        let hidden = Set(overlay.hidden)
        return StyleLibrary.editedBundled(bundled, overlay: overlay).filter { hidden.contains($0.key) }
    }

    /// The categories a style can go in, in the gallery's order.
    var categories: [String] { StyleLibrary.sections(of: bundled) }

    func origin(of style: StyleEntry) -> StyleOrigin { StyleLibrary.origin(of: style.key, in: overlay) }

    func isHidden(_ style: StyleEntry) -> Bool { overlay.hidden.contains(style.key) }

    /// The bundled original of an edited style.
    func original(of style: StyleEntry) -> StyleEntry? {
        guard !style.isUserAdded else { return nil }
        return bundled.first { $0.key == style.key }
    }

    /// The style paragraph changed after this render was made. Unknown for renders
    /// from before renders recorded it, so those never say so.
    func isEditedSinceRender(_ style: StyleEntry, in set: StyleBrowserSet) -> Bool {
        guard let recorded = set.renders[style.key]?.stylePrompt, set.renders[style.key]?.file != nil else { return false }
        return recorded != style.prompt
    }

    /// Adds one of your styles.
    @discardableResult
    func addStyle(name: String, prompt: String, section: String) throws -> StyleEntry {
        let (name, prompt) = try validated(name: name, prompt: prompt, section: section, excluding: nil)
        let style = StyleEntry(name: name, prompt: prompt, section: section, key: StyleEntry.newUserKey())
        var next = overlay
        next.added.append(style)
        try commit(next)
        return style
    }

    /// Edits any visible or hidden style. A bundled style edited back to exactly its
    /// original stops counting as edited.
    @discardableResult
    func updateStyle(_ key: String, name: String, prompt: String, section: String) throws -> StyleEntry {
        let (name, prompt) = try validated(name: name, prompt: prompt, section: section, excluding: key)
        let style = StyleEntry(name: name, prompt: prompt, section: section, key: key)
        var next = overlay
        if let index = next.added.firstIndex(where: { $0.key == key }) {
            next.added[index] = style
        } else if let original = bundled.first(where: { $0.key == key }) {
            if original.name == name, original.prompt == prompt, original.section == section {
                next.edits[key] = nil
            } else {
                next.edits[key] = StyleEdit(name: name, prompt: prompt, section: section)
            }
        } else {
            throw StyleEditError.unknownStyle
        }
        try commit(next)
        return style
    }

    /// Back to the bundled text.
    func revertToOriginal(_ style: StyleEntry) throws {
        guard overlay.edits[style.key] != nil else { return }
        var next = overlay
        next.edits[style.key] = nil
        try commit(next)
    }

    /// Yours are deleted, and leave your collections. Bundled ones are hidden and can
    /// be brought back. Renders already made stay on disk either way.
    func removeStyle(_ style: StyleEntry) throws {
        var next = overlay
        if style.isUserAdded {
            next.added.removeAll { $0.key == style.key }
        } else if !next.hidden.contains(style.key) {
            next.hidden.append(style.key)
        }
        try commit(next)
        if style.isUserAdded { dropFromCollections([style.key]) }
    }

    func unhide(_ style: StyleEntry) throws {
        var next = overlay
        next.hidden.removeAll { $0 == style.key }
        try commit(next)
    }

    /// Clears every addition, edit and hidden style. Your styles leave your collections.
    func restoreDefaultStyles() throws {
        let yours = overlay.added.map(\.key)
        try commit(.empty)
        dropFromCollections(yours)
        source = .all
    }

    // MARK: Private

    private func validated(name: String, prompt: String, section: String,
                           excluding key: String?) throws -> (String, String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw StyleEditError.emptyName }
        guard !prompt.isEmpty else { throw StyleEditError.emptyPrompt }
        guard categories.contains(section) else { throw StyleEditError.unknownCategory(section) }
        // Against every current name and every bundled original, so reverting a
        // renamed style can never make two styles share a name.
        let wanted = StyleLibrary.normalizedName(name)
        let taken = (allStyles + bundled).filter { $0.key != key }.map { StyleLibrary.normalizedName($0.name) }
        guard !taken.contains(wanted) else { throw StyleEditError.duplicateName(name) }
        return (name, prompt)
    }

    /// Saves first, so a failed write changes nothing on screen.
    private func commit(_ next: StyleLibraryOverlay) throws {
        guard !overlayUnreadable else { throw StyleEditError.cantSave }
        do {
            try store.saveOverlay(next)
            stylesError = nil
        } catch {
            stylesError = "Couldn't save your styles: \(error.localizedDescription)"
            throw error
        }
        overlay = next
        library = StyleLibrary.merged(bundled, overlay: next)
        refreshQueue()
    }

    /// Queued styles pick up an edit, and a removed one leaves the queue.
    private func refreshQueue() {
        let byKey = Dictionary(uniqueKeysWithValues: library.map { ($0.key, $0) })
        let before = queue.count
        queue = queue.compactMap { byKey[$0.key] }
        total -= before - queue.count
    }

    private func dropFromCollections(_ keys: [String]) {
        guard !keys.isEmpty else { return }
        let gone = Set(keys)
        var changed = false
        for index in collections.indices where collections[index].styleNames.contains(where: gone.contains) {
            collections[index].styleNames.removeAll(where: gone.contains)
            changed = true
        }
        if changed { saveCollections() }
    }
}
