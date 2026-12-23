//
//  StyleBrowserView.swift
//  TanqueStudio
//
//  Style Browser: the 414-style library as a grid of preview cards,
//  rendered on the Draw Things server with one subject, one config and one seed
//  per set. A native take on lumenastrum/clio-style-preview, whose web gallery
//  hard-codes its subject.
//

import SwiftUI
import AppKit
import TipKit

struct StyleBrowserView: View {
    /// Owned by DashboardRootView so a batch survives leaving the Style Browser.
    @Bindable var controller: StyleBrowserController
    /// Read to snapshot a new set's config; written only by Send to Generate.
    let generateVM: GenerateViewModel
    let onNavigateToGenerate: () -> Void
    /// The rendered cards ⌘-clicked for Compare.
    let compareChoice: CompareChoice
    /// Opens the Compare board on these styles from the selected set.
    let onCompare: ([String]) -> Void

    @State private var isCreatingSet = false
    @State private var newSubject = ""
    @State private var createError: String?
    /// Set by "New from this set": the panel starts from that set's subject and can
    /// keep its seed, so only what changed in Generate (a size, a model) differs.
    @State private var basedOn: StyleBrowserSet?
    @State private var keepSeed = true
    @State private var setPendingDelete: StyleBrowserSet?
    @State private var deleteError: String?
    @State private var showLargeBatchConfirm = false
    /// The large view, open on `selectedKey`. Holds the grid's order as it was
    /// when it opened, so the arrow keys flip through what the grid was showing.
    @State private var detail: DetailSession?
    /// The highlighted card: moved by the arrow keys and by clicks, and left on
    /// the last style the large view showed.
    @State private var selectedKey: String?
    @FocusState private var gridFocused: Bool
    @State private var gridWidth: CGFloat = 0
    private let keysTip = StyleBrowserKeysTip()

    private struct DetailSession: Identifiable {
        let id = UUID()
        let sequence: [String]
    }
    /// Naming a new collection (optionally seeded with a style), or renaming one.
    @State private var namePrompt: CollectionNamePrompt?
    @State private var collectionName = ""
    @State private var collectionPendingDelete: StyleCollection?
    /// Adding a style, or editing one.
    @State private var editorTarget: StyleEditorTarget?
    @State private var stylePendingRemoval: StyleEntry?
    @State private var stylePendingRevert: StyleEntry?
    @State private var showRestoreDefaults = false
    @State private var styleActionError: String?

    private enum CollectionNamePrompt: Identifiable {
        case new(seed: StyleEntry?)
        case rename(StyleCollection)
        var id: String {
            switch self {
            case .new(let seed): return "new-\(seed?.name ?? "")"
            case .rename(let c): return "rename-\(c.id)"
            }
        }
    }

    private static let largeBatch = 50

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: TanqueDS.Spacing.lg) {
                header
                if !controller.sets.isEmpty {
                    setBar
                }
                if let deleteError {
                    Text(deleteError).font(TanqueDS.Font.bodySmall).foregroundStyle(DashboardDS.red)
                }
                if isCreatingSet || controller.sets.isEmpty {
                    newSetPanel
                }
                if let set = controller.selectedSet {
                    filters
                    renderControls(set)
                    // Inline, not a popover: on macOS a popover tip sits above the
                    // first card whatever arrow edge it's given, covering the filters.
                    TipView(keysTip)
                        .tipBackground(DashboardDS.surf1)
                        .environment(\.colorScheme, .light)
                    grid(set)
                }
                credit
            }
            .padding(.horizontal, 40)
            .padding(.top, 32)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // Covered by the large view: still laid out (so paging scrolls the
        // highlight into view underneath, and closing lands where you were), but
        // out of reach of clicks, Tab and VoiceOver.
        .disabled(detail != nil)
        .accessibilityHidden(detail != nil)
        // Focus the grid once, on arriving here — not whenever the grid reappears,
        // or a search that empties it and fills it again would pull focus out of
        // the search field mid-word.
        .onAppear {
            gridFocused = true
            takePendingSubject()
        }
        // Keep the highlight in view as the arrow keys (or the large view) move it.
        .onChange(of: controller.selectedSetID) { _, _ in compareChoice.clear() }
        .onChange(of: selectedKey) { _, key in
            guard let key else { return }
            withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(key) }
        }
        // Back from the large view: the grid may have reflowed (the window was
        // resized meanwhile), so bring the highlight into view again.
        .onChange(of: detail?.id) { _, id in
            guard id == nil, let key = selectedKey else { return }
            proxy.scrollTo(key)
        }
        }
        .background(DashboardDS.bg)
        // The large view: over the whole page rather than in a sheet, so the
        // image grows with the window. Escape or Close goes back to the grid.
        .overlay {
            if let session = detail, let set = controller.selectedSet {
                StyleDetailPager(sequence: session.sequence, currentKey: $selectedKey,
                                 columns: StyleGridNavigation.columnCount(forWidth: gridWidth),
                                 set: set, controller: controller,
                                 onSendToGenerate: { sendToGenerate($0, set: set) },
                                 onClose: closeDetail)
            }
        }
        .confirmationDialog(
            "\(selectedSetIsBusy ? "Queue" : "Render") \(visiblePending.count) styles?",
            isPresented: $showLargeBatchConfirm, titleVisibility: .visible
        ) {
            Button("\(selectedSetIsBusy ? "Queue" : "Render") \(visiblePending.count)") { renderVisible() }
            // Cancel is the default: Return must not start hours of rendering.
            Button("Cancel", role: .cancel) {}
                .keyboardShortcut(.defaultAction)
        } message: {
            Text(estimateText(for: visiblePending.count))
        }
        .alert(namePromptTitle, isPresented: Binding(get: { namePrompt != nil },
                                                     set: { if !$0 { namePrompt = nil } })) {
            TextField("Name", text: $collectionName)
            Button(namePromptAction) { commitNamePrompt() }
            Button("Cancel", role: .cancel) { namePrompt = nil }
        }
        .confirmationDialog(
            "Delete this set?",
            isPresented: Binding(get: { setPendingDelete != nil },
                                 set: { if !$0 { setPendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            let count = setPendingDelete.map(Self.renderedCount) ?? 0
            Button(count == 0 ? "Delete Set" : "Delete Set and \(count) Image\(count == 1 ? "" : "s")",
                   role: .destructive) {
                if let set = setPendingDelete { deleteSet(set) }
                setPendingDelete = nil
            }
            Button("Cancel", role: .cancel) { setPendingDelete = nil }
                .keyboardShortcut(.defaultAction)
        } message: {
            if let set = setPendingDelete {
                let count = Self.renderedCount(set)
                Text("\u{201C}\(Self.menuLabel(for: set))\u{201D}"
                     + (count == 0 ? " has no renders yet." : " and its \(count) rendered image\(count == 1 ? "" : "s") will be deleted.")
                     + " This can't be undone. Your collections aren't affected.")
            }
        }
        .confirmationDialog(
            "Delete \u{201C}\(collectionPendingDelete?.name ?? "")\u{201D}?",
            isPresented: Binding(get: { collectionPendingDelete != nil },
                                 set: { if !$0 { collectionPendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete Collection", role: .destructive) {
                if let c = collectionPendingDelete { controller.deleteCollection(c.id) }
                collectionPendingDelete = nil
            }
            Button("Cancel", role: .cancel) { collectionPendingDelete = nil }
                .keyboardShortcut(.defaultAction)
        } message: {
            Text("Only the list goes. The styles, and anything rendered from them, stay.")
        }
        .sheet(item: $editorTarget) { target in
            StyleEditorSheet(target: target, controller: controller)
        }
        .confirmationDialog(
            "Delete \u{201C}\(stylePendingRemoval?.name ?? "")\u{201D}?",
            isPresented: Binding(get: { stylePendingRemoval != nil },
                                 set: { if !$0 { stylePendingRemoval = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete Style", role: .destructive) {
                if let style = stylePendingRemoval { perform { try controller.removeStyle(style) } }
                stylePendingRemoval = nil
            }
            Button("Cancel", role: .cancel) { stylePendingRemoval = nil }
                .keyboardShortcut(.defaultAction)
        } message: {
            Text("Your style goes, and leaves your collections. This can't be undone. Images already rendered from it stay in their sets' folders.")
        }
        .confirmationDialog(
            "Revert \u{201C}\(stylePendingRevert?.name ?? "")\u{201D} to the original?",
            isPresented: Binding(get: { stylePendingRevert != nil },
                                 set: { if !$0 { stylePendingRevert = nil } }),
            titleVisibility: .visible
        ) {
            Button("Revert to Original", role: .destructive) {
                if let style = stylePendingRevert { perform { try controller.revertToOriginal(style) } }
                stylePendingRevert = nil
            }
            Button("Cancel", role: .cancel) { stylePendingRevert = nil }
                .keyboardShortcut(.defaultAction)
        } message: {
            if let style = stylePendingRevert, let original = controller.original(of: style) {
                Text("Your edit is discarded and the style goes back to \u{201C}\(original.name)\u{201D} in \(original.section), as shipped. This can't be undone.")
            }
        }
        .confirmationDialog(
            "Restore the default styles?",
            isPresented: $showRestoreDefaults, titleVisibility: .visible
        ) {
            Button("Restore Default Styles", role: .destructive) {
                perform { try controller.restoreDefaultStyles() }
            }
            Button("Cancel", role: .cancel) {}
                .keyboardShortcut(.defaultAction)
        } message: {
            Text(restoreDefaultsMessage)
        }
    }

    // MARK: - Your styles

    /// Runs a style change; a failure is shown in the filter area rather than dropped.
    private func perform(_ change: () throws -> Void) {
        do {
            try change()
            styleActionError = nil
        } catch {
            styleActionError = error.localizedDescription
        }
    }

    private var restoreDefaultsMessage: String {
        let o = controller.overlay
        var parts: [String] = []
        if !o.added.isEmpty { parts.append("\(o.added.count) style\(o.added.count == 1 ? "" : "s") you added will be deleted") }
        if !o.edits.isEmpty { parts.append("\(o.edits.count) edited style\(o.edits.count == 1 ? "" : "s") will go back to the original") }
        if !o.hidden.isEmpty { parts.append("\(o.hidden.count) hidden style\(o.hidden.count == 1 ? "" : "s") will come back") }
        return parts.joined(separator: "; ") + ". This can't be undone. Rendered images stay."
    }

    /// Edit, revert, remove or bring back — the right-click items for one style.
    @ViewBuilder
    private func styleMenuItems(for style: StyleEntry) -> some View {
        if controller.isHidden(style) {
            Button("Unhide Style") { perform { try controller.unhide(style) } }
        } else {
            Button("Edit Style…") { editorTarget = .edit(style) }
            if controller.origin(of: style) == .edited {
                Button("Revert to Original…") { stylePendingRevert = style }
            }
            if style.isUserAdded {
                Button("Delete Style…", role: .destructive) { stylePendingRemoval = style }
            } else {
                Button("Hide Style") { perform { try controller.removeStyle(style) } }
            }
        }
    }

    private var sourcePills: some View {
        HStack(spacing: 2) {
            ForEach(StyleSourceFilter.allCases) { filter in
                pill(sourceTitle(filter), active: controller.source == filter) { controller.source = filter }
                    .help(sourceHelp(filter))
            }
        }
        .padding(4)
        .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(DashboardDS.border, lineWidth: 1))
        .fixedSize()
    }

    private func sourceTitle(_ filter: StyleSourceFilter) -> String {
        switch filter {
        case .all: return "All"
        case .mine:
            let count = controller.overlay.added.count + controller.overlay.edits.count
            return count == 0 ? "Mine" : "Mine (\(count))"
        case .hidden:
            let count = controller.overlay.hidden.count
            return count == 0 ? "Hidden" : "Hidden (\(count))"
        }
    }

    private func sourceHelp(_ filter: StyleSourceFilter) -> String {
        switch filter {
        case .all: return "Every style in the library."
        case .mine: return "Only styles you added or edited."
        case .hidden: return "Bundled styles you hid. Right-click one to bring it back."
        }
    }

    // MARK: - Header

    /// Same title block as Labs and the other sections.
    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Style Browser")
                    .font(TanqueDS.Font.monoSemiBold(18))
                    .foregroundStyle(DashboardDS.text)
                Text("One subject, rendered across \(controller.library.count) styles")
                    .font(TanqueDS.Font.mono(11.5))
                    .foregroundStyle(DashboardDS.muted)
            }
            Spacer()
            HelpTopicLink(title: "Learn more…", topic: HelpTopicID.styleBrowser)
        }
    }

    // MARK: - Sets

    private var setBar: some View {
        HStack(spacing: TanqueDS.Spacing.sm) {
            Text("SET").font(TanqueDS.Font.monoSemiBold(11)).foregroundStyle(DashboardDS.muted)
            if !controller.sets.isEmpty {
                Menu {
                    ForEach(controller.sets) { set in
                        Button(Self.menuLabel(for: set)) { controller.selectedSetID = set.id }
                    }
                } label: {
                    Text(controller.selectedSet.map(Self.menuLabel) ?? "Choose a set")
                        .font(TanqueDS.Font.body)
                        .foregroundStyle(DashboardDS.text)
                        .lineLimit(1)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(DashboardDS.border, lineWidth: 1))
                .disabled(controller.isRunning)
                .help(controller.isRunning ? "Switch sets once the batch finishes." : "Saved sets, newest first.")

                if let set = controller.selectedSet {
                    Button { setPendingDelete = set } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(DashboardGhostButtonStyle())
                    .fixedSize()
                    .disabled(controller.isRunning)
                    .opacity(controller.isRunning ? 0.45 : 1)
                    .help(controller.isRunning ? "Delete sets once the batch finishes."
                                               : "Delete this set and its rendered images…")
                }
            }
            Spacer()
            if isCreatingSet {
                Button("Close") { isCreatingSet = false; basedOn = nil }
                    .buttonStyle(DashboardGhostButtonStyle())
                    .fixedSize()
            } else {
                if let set = controller.selectedSet {
                    Button("New from this set") { beginNewSet(from: set) }
                        .buttonStyle(DashboardGhostButtonStyle())
                        .fixedSize()
                        .help("Same subject, Generate's current settings — change the size or model in Generate first.")
                }
                Button("New set") { beginNewSet(from: nil) }
                    .buttonStyle(DashboardGhostButtonStyle())
                    .fixedSize()
            }
        }
    }

    static func renderedCount(_ set: StyleBrowserSet) -> Int {
        set.renders.values.filter { $0.file != nil }.count
    }

    private func deleteSet(_ set: StyleBrowserSet) {
        do {
            try controller.deleteSet(set.id)
            deleteError = nil
            if basedOn?.id == set.id { basedOn = nil; isCreatingSet = false }
        } catch {
            deleteError = "Couldn't delete the set: \(error.localizedDescription)"
        }
    }

    /// A subject sent from the Writing Desk opens the New set panel with it filled in.
    private func takePendingSubject() {
        guard let subject = controller.pendingSubject else { return }
        controller.pendingSubject = nil
        newSubject = subject
        basedOn = nil
        keepSeed = true
        createError = nil
        isCreatingSet = true
    }

    private func beginNewSet(from set: StyleBrowserSet?) {
        // Don't carry a subject from one source into a blank set.
        if set != nil || basedOn != nil { newSubject = set?.subject ?? "" }
        basedOn = set
        keepSeed = true
        createError = nil
        isCreatingSet = true
    }

    /// What Create would freeze: Generate's settings, adjusted as a set adjusts them,
    /// with the source set's seed when it's kept.
    private var pendingConfig: DrawThingsGenerationConfig {
        var config = generateVM.config
        if let basedOn, keepSeed { config.seed = basedOn.seed }
        return StyleBrowserSet(subject: "", config: config, negativePrompt: generateVM.negativePrompt).config
    }

    /// The settings that differ between two sets' configs, for the "Changes" line.
    static func changes(from old: DrawThingsGenerationConfig, to new: DrawThingsGenerationConfig) -> [String] {
        var out: [String] = []
        func note<T: Equatable>(_ label: String, _ a: T, _ b: T, _ show: (T) -> String) {
            if a != b { out.append("\(label) \(show(a)) → \(show(b))") }
        }
        note("model", old.model, new.model) { $0 }
        note("size", "\(old.width)×\(old.height)", "\(new.width)×\(new.height)") { $0 }
        note("steps", old.steps, new.steps) { "\($0)" }
        note("sampler", old.sampler, new.sampler) { $0 }
        note("CFG", old.guidanceScale, new.guidanceScale) { String(format: "%.1f", $0) }
        note("shift", old.shift, new.shift) { String(format: "%.2f", $0) }
        note("seed", old.seed, new.seed) { "\($0)" }
        if old.loras.map({ "\($0.file)@\($0.weight)" }) != new.loras.map({ "\($0.file)@\($0.weight)" }) {
            out.append("LoRAs")
        }
        if old.hiresFix != new.hiresFix { out.append("hires fix \(new.hiresFix ? "on" : "off")") }
        if old.tiledDecoding != new.tiledDecoding { out.append("tiled decoding \(new.tiledDecoding ? "on" : "off")") }
        if old.negativePrompt != new.negativePrompt { out.append("negative prompt") }
        return out
    }

    private static func menuLabel(for set: StyleBrowserSet) -> String {
        // One line: a multi-line subject would otherwise wrap the menu button.
        let subject = set.subject.split(whereSeparator: \.isNewline).joined(separator: " ")
        let snippet = subject.count > 48 ? String(subject.prefix(47)) + "…" : subject
        return snippet + " · " + set.createdAt.formatted(date: .abbreviated, time: .shortened)
    }

    private var newSetPanel: some View {
        let config = generateVM.config
        return VStack(alignment: .leading, spacing: TanqueDS.Spacing.sm) {
            Text(basedOn == nil ? "NEW SET" : "NEW SET FROM THIS ONE")
                .font(TanqueDS.Font.monoSemiBold(11)).foregroundStyle(DashboardDS.muted)
            TextEditor(text: $newSubject)
                .font(TanqueDS.Font.body)
                .foregroundStyle(DashboardDS.text)
                .frame(minHeight: 60, maxHeight: 110)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(DashboardDS.border, lineWidth: 1))
            Text("Describe the subject only. Each style brings its own medium.")
                .font(TanqueDS.Font.bodySmall)
                .foregroundStyle(DashboardDS.muted)
            HStack(alignment: .firstTextBaseline) {
                Text(config.model.isEmpty
                     ? "Pick a model in Generate first — the set uses Generate's current settings."
                     : "Uses Generate's current settings: " + Self.summary(of: pendingConfig, seed: pendingConfig.seed))
                    .font(TanqueDS.Font.bodySmall)
                    .foregroundStyle(config.model.isEmpty ? DashboardDS.red : DashboardDS.muted2)
                Spacer()
                let blocked = newSubject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || config.model.isEmpty
                Button("Create set") { createSet() }
                    .buttonStyle(DashboardPrimaryButtonStyle())
                    .disabled(blocked)
                    // The primary style has no disabled register of its own.
                    .opacity(blocked ? 0.45 : 1)
            }
            if let basedOn, !config.model.isEmpty {
                HStack(spacing: 6) {
                    Toggle("", isOn: $keepSeed).toggleStyle(.dashboardCheckbox).labelsHidden()
                    // Verbatim: a seed is an identifier, not a quantity — no "3,557,639,233".
                    Button { keepSeed.toggle() } label: {
                        Text(verbatim: "Keep this set's seed (\(basedOn.seed))")
                    }
                        .buttonStyle(.dashboardPlain)
                        .font(TanqueDS.Font.bodySmall)
                        .foregroundStyle(DashboardDS.muted2)
                        .help("The same seed makes the two sets comparable style by style.")
                }
                let changes = Self.changes(from: basedOn.config, to: pendingConfig)
                if changes.isEmpty {
                    Text("Same settings as this set. Change them in Generate first, or the new set will repeat it.")
                        .font(TanqueDS.Font.bodySmall)
                        .foregroundStyle(DashboardDS.orange)
                } else {
                    Text("Changes: " + changes.joined(separator: " · "))
                        .font(TanqueDS.Font.bodySmall)
                        .foregroundStyle(DashboardDS.brass)
                }
            }
            if pendingConfig.tiledDecodingCrashesDrawThings {
                Text(DrawThingsGenerationConfig.tiledDecodingCrashWarning)
                    .font(TanqueDS.Font.bodySmall)
                    .foregroundStyle(DashboardDS.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let createError {
                Text(createError).font(TanqueDS.Font.bodySmall).foregroundStyle(DashboardDS.red)
            }
        }
        .dashboardCard(padding: 16)
    }

    private func createSet() {
        do {
            var config = generateVM.config
            if let basedOn, keepSeed { config.seed = basedOn.seed }
            try controller.createSet(subject: newSubject, config: config,
                                     negativePrompt: generateVM.negativePrompt)
            basedOn = nil
            newSubject = ""
            createError = nil
            isCreatingSet = false
        } catch {
            createError = "Couldn't save the set: \(error.localizedDescription)"
        }
    }

    static func summary(of config: DrawThingsGenerationConfig, seed: Int) -> String {
        "\(config.model) · \(config.width)×\(config.height) · \(config.steps) steps · seed \(seed)"
    }

    // MARK: - Filters

    private var sections: [String] { StyleLibrary.sections(of: controller.library) }

    private func visibleStyles(in set: StyleBrowserSet) -> [StyleEntry] {
        let query = controller.searchText.trimmingCharacters(in: .whitespaces)
        let members = controller.selectedCollection.map { Set($0.styleNames) }
        let source: [StyleEntry]
        switch controller.source {
        case .all: source = controller.library
        case .mine: source = controller.library.filter { controller.origin(of: $0) != .bundled }
        case .hidden: source = controller.hiddenStyles
        }
        return source.filter { style in
            (members?.contains(style.key) ?? true)
            && (controller.section == nil || style.section == controller.section)
            && (query.isEmpty || style.name.localizedCaseInsensitiveContains(query)
                || style.prompt.localizedCaseInsensitiveContains(query))
            && (!controller.renderedOnly || controller.isRendered(style, in: set))
        }
    }

    /// Unrendered styles in the filter that aren't already queued or rendering.
    private var visiblePending: [StyleEntry] {
        guard let set = controller.selectedSet else { return [] }
        return controller.store.pending(visibleStyles(in: set), in: set)
            .filter { !controller.isQueued($0) && !controller.isCurrent($0) && !controller.isHidden($0) }
    }

    /// True while the selected set is the one with a running or paused queue.
    private var selectedSetIsBusy: Bool {
        (controller.isRunning || controller.isPaused) && controller.runningSetID == controller.selectedSet?.id
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: TanqueDS.Spacing.sm) {
            HStack(spacing: TanqueDS.Spacing.md) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(DashboardDS.muted)
                    TextField("", text: $controller.searchText,
                              prompt: Text("Search names and prose").foregroundStyle(DashboardDS.muted))
                        .textFieldStyle(.plain)
                        .font(TanqueDS.Font.body)
                        .foregroundStyle(DashboardDS.text)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(DashboardDS.border, lineWidth: 1))
                .frame(maxWidth: 320)

                // The checkbox style draws only the box, so the label is its own button.
                HStack(spacing: 6) {
                    Toggle("", isOn: $controller.renderedOnly).toggleStyle(.dashboardCheckbox).labelsHidden()
                    Button("Rendered only") { controller.renderedOnly.toggle() }
                        .buttonStyle(.dashboardPlain)
                        .font(TanqueDS.Font.bodySmall)
                        .foregroundStyle(DashboardDS.muted2)
                }
                Spacer()
                Button { editorTarget = .add } label: {
                    Label("New style", systemImage: "plus")
                }
                .buttonStyle(DashboardGhostButtonStyle())
                .fixedSize()
                .help("Add a style of your own: a name, a style paragraph and a category.")
                collectionMenu
            }
            ScrollView(.horizontal, showsIndicators: false) {
                sectionPills
            }
            HStack(spacing: TanqueDS.Spacing.md) {
                sourcePills
                if !controller.overlay.isEmpty {
                    Button("Restore default styles…") { showRestoreDefaults = true }
                        .buttonStyle(.dashboardPlain)
                        .font(TanqueDS.Font.bodySmall)
                        .foregroundStyle(DashboardDS.muted2)
                        .help("Undo every style you added, edited or hid, after asking.")
                }
            }
            if let error = styleActionError ?? controller.stylesError {
                Text(error).font(TanqueDS.Font.bodySmall).foregroundStyle(DashboardDS.red)
            }
            if let collection = controller.selectedCollection,
               case let missing = controller.missingStyles(in: collection), !missing.isEmpty {
                Text("\(missing.count) style\(missing.count == 1 ? "" : "s") in \u{201C}\(collection.name)\u{201D} "
                     + "\(missing.count == 1 ? "is" : "are") no longer in the library: \(missing.joined(separator: ", "))")
                    .font(TanqueDS.Font.bodySmall)
                    .foregroundStyle(DashboardDS.orange)
            }
            if let error = controller.collectionsSaveError {
                Text(error).font(TanqueDS.Font.bodySmall).foregroundStyle(DashboardDS.red)
            }
        }
    }

    // MARK: - Collections

    private var collectionMenu: some View {
        Menu {
            Picker("Collection", selection: $controller.selectedCollectionID) {
                Text("All styles").tag(UUID?.none)
                ForEach(controller.collections) { collection in
                    Text("\(collection.name) (\(collection.styleNames.count))").tag(UUID?.some(collection.id))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Divider()
            Button("New Collection…") { beginNaming(.new(seed: nil)) }
            if let collection = controller.selectedCollection, !collection.isFavorites {
                Button("Rename \u{201C}\(collection.name)\u{201D}…") { beginNaming(.rename(collection)) }
                Button("Delete \u{201C}\(collection.name)\u{201D}…", role: .destructive) {
                    collectionPendingDelete = collection
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: controller.selectedCollection?.isFavorites == true ? "star.fill" : "rectangle.stack")
                    .foregroundStyle(controller.selectedCollection == nil ? DashboardDS.muted : DashboardDS.brass)
                Text(controller.selectedCollection?.name ?? "All styles")
                    .font(TanqueDS.Font.body)
                    .foregroundStyle(DashboardDS.text)
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(DashboardDS.border, lineWidth: 1))
        .help("Show one collection. Star a card for Favorites, or right-click it to add it to a collection.")
    }

    private func beginNaming(_ prompt: CollectionNamePrompt) {
        if case .rename(let collection) = prompt { collectionName = collection.name } else { collectionName = "" }
        namePrompt = prompt
    }

    private var namePromptTitle: String {
        if case .rename = namePrompt { return "Rename Collection" }
        return "New Collection"
    }

    private var namePromptAction: String {
        if case .rename = namePrompt { return "Rename" }
        return "Create"
    }

    private func commitNamePrompt() {
        switch namePrompt {
        case .new(let seed):
            if let created = controller.createCollection(named: collectionName, with: seed), seed == nil {
                controller.selectedCollectionID = created.id
            }
        case .rename(let collection):
            controller.renameCollection(collection.id, to: collectionName)
        case nil:
            break
        }
        namePrompt = nil
    }

    /// Right-click on a card: Favorites, the user's collections, or a new one with this style in it.
    @ViewBuilder
    private func collectionMenuItems(for style: StyleEntry) -> some View {
        Button(controller.isFavorite(style) ? "Remove from Favorites" : "Add to Favorites") {
            controller.toggleFavorite(style)
        }
        Menu("Collections") {
            ForEach(controller.collections.filter { !$0.isFavorites }) { collection in
                Toggle(collection.name, isOn: Binding(
                    get: { controller.contains(style, in: collection.id) },
                    set: { _ in controller.toggle(style, in: collection.id) }))
            }
            if controller.collections.count > 1 { Divider() }
            Button("New Collection with This Style…") { beginNaming(.new(seed: style)) }
        }
    }

    /// Sits over the card rather than inside it: a button nested in the card's own
    /// button gets unreliable clicks on macOS.
    private func favoriteStar(_ style: StyleEntry) -> some View {
        let on = controller.isFavorite(style)
        return Button { controller.toggleFavorite(style) } label: {
            Image(systemName: on ? "star.fill" : "star")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(on ? DashboardDS.brass : DashboardDS.muted2)
                .frame(width: 26, height: 26)
                .background(DashboardDS.surf1.opacity(0.9), in: Circle())
                .overlay(Circle().strokeBorder(DashboardDS.border, lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(on ? "Remove from Favorites" : "Add to Favorites")
    }

    private var sectionPills: some View {
        HStack(spacing: 2) {
            pill("All", active: controller.section == nil) { controller.section = nil }
            ForEach(sections, id: \.self) { name in
                pill(name, active: controller.section == name) { controller.section = name }
            }
        }
        .padding(4)
        .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(DashboardDS.border, lineWidth: 1))
        .fixedSize()
    }

    /// Same look as the Labs tabs.
    private func pill(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background(active ? DashboardDS.brass : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .font(TanqueDS.Font.mono(11))
        .foregroundStyle(active ? DashboardDS.onBrass : DashboardDS.muted2)
    }

    // MARK: - Render controls

    private func renderControls(_ set: StyleBrowserSet) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: TanqueDS.Spacing.sm) {
                Text(Self.summary(of: set.config, seed: set.seed))
                    .font(TanqueDS.Font.bodySmall)
                    .foregroundStyle(DashboardDS.muted2)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help("Frozen when the set was created. New settings need a new set.\n\nSubject: \(set.subject)")
                Spacer()
                if let progress = progressLine {
                    Text(progress)
                        .font(TanqueDS.Font.mono(10.5))
                        .foregroundStyle(controller.isPaused || controller.pauseRequested
                                         ? DashboardDS.brass : DashboardDS.muted)
                        .lineLimit(1)
                }
                compareButton(set)
                if selectedSetIsBusy, case let count = visiblePending.count, count > 0 {
                    Button("Queue visible (\(count))") {
                        if count > Self.largeBatch { showLargeBatchConfirm = true } else { renderVisible() }
                    }
                    .buttonStyle(DashboardGhostButtonStyle())
                    .fixedSize()
                    .help("Adds every unrendered style in the current filter to the end of the queue.")
                }
                if controller.isRunning {
                    Button("Pause") { controller.pause() }
                        .buttonStyle(DashboardGhostButtonStyle())
                        .fixedSize()
                        .disabled(controller.pauseRequested)
                        .opacity(controller.pauseRequested ? 0.45 : 1)
                        .help("Stops starting new styles. The one rendering now finishes first.")
                    Button("Cancel") { controller.cancel() }
                        .buttonStyle(DashboardGhostButtonStyle())
                        .fixedSize()
                        .help("Ends the batch now. The style rendering now is abandoned, not marked failed.")
                } else if controller.isPaused {
                    Button("Resume") { controller.resume() }
                        .buttonStyle(DashboardPrimaryButtonStyle())
                        .help("Carries on with the styles still queued.")
                    Button("Cancel") { controller.cancel() }
                        .buttonStyle(DashboardGhostButtonStyle())
                        .fixedSize()
                        .help("Ends the paused batch and empties the queue. Finished renders stay.")
                } else {
                    let count = visiblePending.count
                    Button("Render visible (\(count))") {
                        if count > Self.largeBatch { showLargeBatchConfirm = true } else { renderVisible() }
                    }
                    .buttonStyle(DashboardPrimaryButtonStyle())
                    .disabled(count == 0)
                    .opacity(count == 0 ? 0.45 : 1)
                    .help("Renders every unrendered style in the current filter, in library order.")
                }
            }
            if let refusal = controller.refusal {
                Text(refusal).font(TanqueDS.Font.bodySmall).foregroundStyle(DashboardDS.red)
            }
            if let warning = controller.modelWarning, controller.modelWarningSetID == set.id {
                Text(warning)
                    .font(TanqueDS.Font.bodySmall)
                    .foregroundStyle(DashboardDS.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // A set's settings are fixed, so the way out is a new set made after Generate changes.
            if set.config.tiledDecodingCrashesDrawThings {
                Text("This set has Tiled Decoding on, which crashes Draw Things on Krea 2 more often than not. Turn it off in Generate, then use New from this set.")
                    .font(TanqueDS.Font.bodySmall)
                    .foregroundStyle(DashboardDS.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Compare

    private func toggleCompare(_ style: StyleEntry, in set: StyleBrowserSet) {
        guard controller.isRendered(style, in: set) else {
            generateVM.transientWarning = "Render \(StyleLibrary.displayName(style.name)) first to compare it"
            return
        }
        if !compareChoice.toggle(style.key, in: .styleBrowser) { generateVM.transientWarning = CompareChoice.tooMany }
    }

    /// The chosen cards, or every rendered one the filters show when none are chosen.
    @ViewBuilder
    private func compareButton(_ set: StyleBrowserSet) -> some View {
        let chosen = compareChoice.count(in: .styleBrowser)
        let rendered = visibleStyles(in: set).filter { controller.isRendered($0, in: set) }
        if rendered.count >= 2 || chosen > 0 {
            Button(chosen > 0 ? "Compare \(chosen)" : "Compare") {
                if chosen > 0 {
                    onCompare(compareChoice.ids)
                } else if rendered.count <= CompareSession.maxImages {
                    onCompare(rendered.map(\.key))
                } else {
                    generateVM.transientWarning = "\u{2318}-click up to \(CompareSession.maxImages) rendered cards, then Compare"
                }
            }
            .buttonStyle(DashboardGhostButtonStyle())
            .fixedSize()
            .disabled(chosen == 1)
            .opacity(chosen == 1 ? 0.45 : 1)
            .help("Opens rendered styles side by side. \u{2318}-click cards to choose them; with none chosen, every rendered style the filters show, up to \(CompareSession.maxImages).")
        }
    }

    private var progressLine: String? {
        guard controller.isRunning || controller.isPaused, controller.total > 0 else { return nil }
        var line = "\(controller.completed) / \(controller.total)"
        if controller.isPaused { line += " · paused" }
        else if controller.pauseRequested, let current = controller.currentStyle {
            line += " · pausing after \(current.name)"
        } else if let current = controller.currentStyle { line += " · \(current.name)" }
        if !controller.queue.isEmpty { line += " · \(controller.queue.count) queued" }
        return line
    }

    private func renderVisible() {
        guard let set = controller.selectedSet else { return }
        controller.render(visiblePending, inSet: set.id)
    }

    private func estimateText(for count: Int) -> String {
        guard let average = controller.averageRenderSeconds else {
            return "No timing yet — render a few styles first for an estimate. Each style is one full render on the Draw Things server."
        }
        let minutes = Int((average * Double(count) / 60).rounded(.up))
        let duration = minutes >= 90 ? String(format: "%.1f hours", Double(minutes) / 60) : "\(minutes) min"
        return "About \(duration), at \(Int(average.rounded())) s per style so far."
    }

    // MARK: - Grid

    private func grid(_ set: StyleBrowserSet) -> some View {
        let styles = visibleStyles(in: set)
        let aspect = CGFloat(max(set.config.width, 1)) / CGFloat(max(set.config.height, 1))
        return Group {
            if styles.isEmpty {
                Text(emptyGridMessage)
                    .font(TanqueDS.Font.bodySmall)
                    .foregroundStyle(DashboardDS.muted)
            } else {
                // Top-aligned: a two-line style name would otherwise push its
                // row-mates' thumbnails down to centre them.
                LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 16) {
                    ForEach(styles) { style in
                        StyleCard(style: style,
                                  render: set.renders[style.key],
                                  thumbURL: thumbURL(for: style, in: set),
                                  renderedAt: set.renders[style.key]?.renderedAt,
                                  isRendering: controller.isCurrent(style) && controller.isRunning
                                      && controller.runningSetID == set.id,
                                  queuePosition: controller.runningSetID == set.id
                                      ? controller.queuePosition(of: style) : nil,
                                  aspect: aspect,
                                  origin: controller.origin(of: style),
                                  isHidden: controller.isHidden(style),
                                  editedSinceRender: controller.isEditedSinceRender(style, in: set)) {
                            // ⌘-click chooses cards for Compare; a plain click lets go of them.
                            if NSEvent.modifierFlags.contains(.command) {
                                toggleCompare(style, in: set)
                                return
                            }
                            compareChoice.clear()
                            selectedKey = style.key
                            gridFocused = true
                            cardTapped(style, in: set)
                        }
                        .overlay(alignment: .topTrailing) { favoriteStar(style).padding(6) }
                        .overlay(alignment: .top) {
                            if let n = compareChoice.number(of: style.key, in: .styleBrowser) {
                                CompareNumberBadge(number: n).padding(8).allowsHitTesting(false)
                            }
                        }
                        .overlay {
                            if selectedKey == style.key {
                                RoundedRectangle(cornerRadius: 11)
                                    .strokeBorder(DashboardDS.brass, lineWidth: 2.5)
                                    .padding(-6)
                                    .allowsHitTesting(false)
                            }
                        }
                        .contextMenu {
                            if controller.isRendered(style, in: set) {
                                Button(compareChoice.number(of: style.key, in: .styleBrowser) == nil
                                       ? "Choose for Compare" : "Remove from Compare") { toggleCompare(style, in: set) }
                                Divider()
                            }
                            styleMenuItems(for: style)
                            Divider()
                            collectionMenuItems(for: style)
                        }
                        .id(style.key)
                    }
                }
                // The grid takes the arrow keys only while it has focus, so a text
                // field you're typing in (search, a new set's subject) keeps them.
                .focusable()
                .focused($gridFocused)
                .focusEffectDisabled()
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .return, .space]) { press in
                    handleGridKey(press.key, styles: styles)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gridWidth = $0 }
    }

    /// Exactly as many columns as an adaptive grid would choose, but counted here
    /// so Up and Down know what's directly above and below.
    private var gridColumns: [GridItem] {
        guard gridWidth > 0 else {
            return [GridItem(.adaptive(minimum: StyleGridNavigation.minimumCardWidth,
                                       maximum: StyleGridNavigation.maximumCardWidth),
                             spacing: StyleGridNavigation.columnSpacing, alignment: .top)]
        }
        // No per-column minimum: the count already comes from the width, and
        // n × 170 as a minimum would stop the window ever getting narrower (the
        // window is sized to its content's minimum).
        return Array(repeating: GridItem(.flexible(maximum: StyleGridNavigation.maximumCardWidth),
                                         spacing: StyleGridNavigation.columnSpacing, alignment: .top),
                     count: StyleGridNavigation.columnCount(forWidth: gridWidth))
    }

    private func handleGridKey(_ key: KeyEquivalent, styles: [StyleEntry]) -> KeyPress.Result {
        let keys = styles.map(\.key)
        let move: StyleGridNavigation.Move
        switch key {
        case .leftArrow: move = .left
        case .rightArrow: move = .right
        case .upArrow: move = .up
        case .downArrow: move = .down
        default:
            // Return or Space: open the highlighted style, rendered or not.
            guard let selectedKey, keys.contains(selectedKey) else { return .ignored }
            detail = DetailSession(sequence: keys)
            return .handled
        }
        keysTip.invalidate(reason: .actionPerformed)
        selectedKey = StyleGridNavigation.move(move, from: selectedKey, in: keys,
                                               columns: StyleGridNavigation.columnCount(forWidth: gridWidth))
        return .handled
    }

    private var emptyGridMessage: String {
        if controller.source == .mine, controller.overlay.added.isEmpty, controller.overlay.edits.isEmpty {
            return "You haven't added or edited any styles yet. New style adds one; right-click a card to edit it."
        }
        if controller.source == .hidden, controller.overlay.hidden.isEmpty {
            return "No hidden styles. Right-click a card and choose Hide Style to take it out of the grid."
        }
        if let collection = controller.selectedCollection, collection.styleNames.isEmpty {
            return "Nothing in \u{201C}\(collection.name)\u{201D} yet. Star a card, or right-click it to add it to a collection."
        }
        return controller.renderedOnly ? "Nothing rendered in this filter yet." : "No styles match."
    }

    private func thumbURL(for style: StyleEntry, in set: StyleBrowserSet) -> URL? {
        guard controller.isRendered(style, in: set), let thumb = set.renders[style.key]?.thumb else { return nil }
        return controller.store.url(for: thumb, in: set)
    }

    /// Rendered: open it. Queued: take it back out. Otherwise render it — or, while
    /// a batch runs on this set, add it to the end of the queue.
    private func cardTapped(_ style: StyleEntry, in set: StyleBrowserSet) {
        if controller.isRendered(style, in: set) {
            detail = DetailSession(sequence: visibleStyles(in: set).map(\.key))
        } else if controller.isHidden(style) {
            return  // Unhide it to render it.
        } else if controller.runningSetID == set.id, controller.isQueued(style) {
            controller.dequeue(style)
        } else if !controller.isCurrent(style) || controller.runningSetID != set.id {
            controller.render([style], inSet: set.id)
        }
    }

    private var credit: some View {
        Text("Style library by u/Dear-Spend-2865 · via lumenastrum/clio-style-preview")
            .font(TanqueDS.Font.mono(10))
            .foregroundStyle(DashboardDS.muted)
            .padding(.top, TanqueDS.Spacing.sm)
    }

    // MARK: - Send to Generate

    /// The one place the Style Browser writes to the Generate session. Mirrors
    /// StorySceneRenderPanel.sendToGenerate: the set's whole config, seed
    /// included, with randomize-seed off so Generate reproduces this render
    /// rather than rolling a new one.
    private func sendToGenerate(_ style: StyleEntry, set: StyleBrowserSet) {
        let config = set.config
        RecipeSession.shared.noteSend(from: "Style Browser", vm: generateVM) {
            generateVM.prompt = StyleLibrary.styledPrompt(style: style, subject: set.subject)
            generateVM.negativePrompt = config.negativePrompt
            generateVM.config = config
            generateVM.randomizeSeed = false
        }
        detail = nil
        onNavigateToGenerate()
    }

    private func closeDetail() {
        detail = nil
        // Next turn: the grid is still disabled under the large view in this one,
        // and a disabled view can't take focus.
        Task { @MainActor in gridFocused = true }
    }
}

// MARK: - Card

/// Shown over an image that's being replaced, on the card and in the detail sheet:
/// rendering now, or waiting in the queue when `queuePosition` is set.
private struct StyleRenderingBadge: View {
    var queuePosition: Int? = nil

    var body: some View {
        HStack(spacing: 6) {
            if let queuePosition {
                Image(systemName: "clock").foregroundStyle(DashboardDS.brass)
                Text(verbatim: "Queued · \(StyleCard.ordinal(queuePosition))")
                    .font(TanqueDS.Font.mono(10)).foregroundStyle(DashboardDS.brass)
            } else {
                ProgressView().controlSize(.small)
                Text("Rendering…").font(TanqueDS.Font.mono(10)).foregroundStyle(DashboardDS.text)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(DashboardDS.bg.opacity(0.88), in: RoundedRectangle(cornerRadius: 6))
        .environment(\.colorScheme, .light)
    }
}

private struct StyleCard: View {
    let style: StyleEntry
    let render: StyleRender?
    let thumbURL: URL?
    let renderedAt: Date?
    let isRendering: Bool
    /// Place in the running queue, or nil when not queued.
    let queuePosition: Int?
    let aspect: CGFloat
    let origin: StyleOrigin
    let isHidden: Bool
    /// The style paragraph has changed since this card's render was made.
    let editedSinceRender: Bool
    let onTap: () -> Void

    @State private var thumbnail: NSImage?

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 6) {
                preview
                    .aspectRatio(aspect, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    // A Re-render keeps the old thumbnail up, so say so over it. After
                    // .aspectRatio, or a scaledToFill image pushes the badge off-centre.
                    .overlay {
                        if thumbnail != nil {
                            if isRendering { StyleRenderingBadge() }
                            else if let queuePosition { StyleRenderingBadge(queuePosition: queuePosition) }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(DashboardDS.border, lineWidth: 1))
                    .overlay(alignment: .topLeading) {
                        if let badge = originBadge { StyleOriginBadge(text: badge).padding(6) }
                    }
                    .opacity(isHidden ? 0.55 : 1)
                Text(style.name)
                    .font(TanqueDS.Font.bodyMedium)
                    .foregroundStyle(DashboardDS.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 4) {
                    Text(style.section)
                        .foregroundStyle(DashboardDS.muted)
                    if editedSinceRender {
                        Text("· edited since render").foregroundStyle(DashboardDS.orange)
                    }
                }
                .font(TanqueDS.Font.mono(10))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.dashboardPlain)
        .help(helpText)
        .task(id: StyleThumbnailCache.key(thumbURL, renderedAt)) {
            thumbnail = await StyleThumbnailCache.image(at: thumbURL, renderedAt: renderedAt)
        }
    }

    @ViewBuilder
    private var preview: some View {
        if let thumbnail {
            Image(nsImage: thumbnail).resizable().scaledToFill()
        } else {
            ZStack {
                DashboardDS.surf2
                VStack(spacing: 6) {
                    if isRendering {
                        ProgressView().controlSize(.small)
                        Text("Rendering…").font(TanqueDS.Font.mono(10)).foregroundStyle(DashboardDS.muted2)
                    } else if let queuePosition {
                        Image(systemName: "clock").foregroundStyle(DashboardDS.brass)
                        Text("Queued · \(Self.ordinal(queuePosition))")
                            .font(TanqueDS.Font.mono(10.5))
                            .foregroundStyle(DashboardDS.brass)
                    } else if let error = render?.errorMessage {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(DashboardDS.red)
                        Text(error)
                            .font(TanqueDS.Font.mono(10))
                            .foregroundStyle(DashboardDS.red)
                            .lineLimit(3)
                            .multilineTextAlignment(.center)
                    } else {
                        Text(StyleLibrary.displayName(style.name))
                            .font(TanqueDS.Font.mono(11))
                            .foregroundStyle(DashboardDS.muted2)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(10)
            }
        }
    }

    static func ordinal(_ n: Int) -> String {
        let suffix: String
        switch (n % 10, n % 100) {
        case (_, 11...13): suffix = "th"
        case (1, _): suffix = "st"
        case (2, _): suffix = "nd"
        case (3, _): suffix = "rd"
        default: suffix = "th"
        }
        return "\(n)\(suffix)"
    }

    private var originBadge: String? {
        if isHidden { return "HIDDEN" }
        switch origin {
        case .added: return "MINE"
        case .edited: return "EDITED"
        case .bundled: return nil
        }
    }

    private var helpText: String {
        if isHidden { return thumbURL != nil ? "Open \(style.name) (hidden — right-click to unhide)" : "Hidden. Right-click to unhide it." }
        if thumbURL != nil { return "Open \(style.name)" }
        if queuePosition != nil { return "Queued — click to take \(style.name) out of the queue" }
        if isRendering { return "Rendering \(style.name)" }
        if let error = render?.errorMessage { return "Failed: \(error)\nClick to try again." }
        return "Click to render \(style.name)"
    }
}

/// Thumbnails read off disk on demand and kept — nothing reads 414 files up front.
@MainActor
enum StyleThumbnailCache {
    private static let cache = NSCache<NSString, NSImage>()

    /// A re-render writes to the same path, so the render time is part of the key.
    static func key(_ url: URL?, _ renderedAt: Date?) -> String {
        "\(url?.path ?? "")#\(renderedAt?.timeIntervalSince1970 ?? 0)"
    }

    /// Already in memory, or nil — never reads the disk.
    static func cached(at url: URL?, renderedAt: Date?) -> NSImage? {
        guard let url else { return nil }
        return cache.object(forKey: key(url, renderedAt) as NSString)
    }

    static func image(at url: URL?, renderedAt: Date?) async -> NSImage? {
        guard let url else { return nil }
        let key = key(url, renderedAt) as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let image = await Task.detached(priority: .utility) { NSImage(contentsOf: url) }.value
        if let image { cache.setObject(image, forKey: key) }
        return image
    }
}


// MARK: - Detail

/// The large view, paging through `sequence` — the grid's styles, in its
/// order and filters, as they were when it opened. ← and → (or the ‹ ›
/// buttons) step one style, ↑ and ↓ a grid row; all stop at the ends. The
/// current style is the grid's highlight, so closing leaves it on the last one
/// shown, scrolled into view.
private struct StyleDetailPager: View {
    let sequence: [String]
    @Binding var currentKey: String?
    /// The grid's column count, so ↑ and ↓ match the grid underneath.
    let columns: Int
    let set: StyleBrowserSet
    let controller: StyleBrowserController
    let onSendToGenerate: (StyleEntry) -> Void
    let onClose: () -> Void

    @FocusState private var focused: Bool

    private var key: String? { currentKey ?? sequence.first }
    private var style: StyleEntry? {
        key.flatMap { key in controller.allStyles.first { $0.key == key } }
    }

    var body: some View {
        // A stable container, so focus (and the key handler) outlive each swap.
        ZStack {
            if let style {
                StyleDetailSheet(opened: style, set: set, controller: controller,
                                 position: sequence.firstIndex(of: style.key).map { ($0 + 1, sequence.count) },
                                 onPrevious: step(-1, from: style.key),
                                 onNext: step(1, from: style.key),
                                 onSendToGenerate: { onSendToGenerate(style) },
                                 onClose: onClose)
                    // Fresh per-style state (copied, confirmations, the image).
                    .id(style.key)
            } else {
                VStack(spacing: TanqueDS.Spacing.md) {
                    Text("This style is no longer in the library.")
                        .font(TanqueDS.Font.body).foregroundStyle(DashboardDS.muted)
                    Button("Back to the grid", action: onClose)
                        .buttonStyle(DashboardGhostButtonStyle())
                        .keyboardShortcut(.cancelAction)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(DashboardDS.bg)
            }
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            if let key { go(press.key, from: key) }
            // Handled at the ends too: stopping there is the answer, not a beep.
            return .handled
        }
        .onAppear { focused = true }
    }

    private func go(_ arrow: KeyEquivalent, from key: String) {
        switch arrow {
        case .leftArrow: step(-1, from: key)?()
        case .rightArrow: step(1, from: key)?()
        default:
            let target = StyleGridNavigation.move(arrow == .upArrow ? .up : .down,
                                                  from: key, in: sequence, columns: columns)
            if let target, target != key { currentKey = target }
            focused = true
        }
    }

    /// Nil at the end, so the button greys out.
    private func step(_ offset: Int, from key: String) -> (() -> Void)? {
        guard let target = StyleGridNavigation.neighbor(of: key, in: sequence, offset: offset) else { return nil }
        return {
            currentKey = target
            focused = true
        }
    }
}

private struct StyleDetailSheet: View {
    /// As opened. `style` below is the live copy, so an edit made from here shows.
    let opened: StyleEntry
    let set: StyleBrowserSet
    let controller: StyleBrowserController
    /// 1-based place in the pager's sequence, and its length.
    var position: (index: Int, count: Int)? = nil
    var onPrevious: (() -> Void)? = nil
    var onNext: (() -> Void)? = nil
    let onSendToGenerate: () -> Void
    let onClose: () -> Void
    @State private var image: NSImage?
    @State private var copied: String?
    @State private var showCollections = false
    @State private var newCollectionName = ""
    @State private var askedToRender = false
    @State private var editing: StyleEditorTarget?
    @State private var confirmRevert = false
    @State private var revertError: String?

    private var style: StyleEntry { controller.allStyles.first { $0.key == opened.key } ?? opened }
    private var currentSet: StyleBrowserSet { controller.sets.first { $0.id == set.id } ?? set }
    private var render: StyleRender? { currentSet.renders[style.key] }
    private var imageURL: URL? {
        guard controller.isRendered(style, in: currentSet), let file = render?.file else { return nil }
        return controller.store.url(for: file, in: currentSet)
    }
    private var isRendered: Bool { controller.isRendered(style, in: currentSet) }
    /// The grid's thumbnail, if it's in memory: shown while the full image loads,
    /// so flipping through styles doesn't flash an empty frame.
    private var cachedThumbnail: NSImage? {
        guard isRendered, let thumb = render?.thumb else { return nil }
        return StyleThumbnailCache.cached(at: controller.store.url(for: thumb, in: currentSet),
                                          renderedAt: render?.renderedAt)
    }
    private var isRendering: Bool {
        controller.isRunning && controller.isCurrent(style) && controller.runningSetID == set.id
    }
    private var queuePosition: Int? {
        controller.runningSetID == set.id ? controller.queuePosition(of: style) : nil
    }
    /// A batch running or paused on another set; a queue belongs to one set.
    private var busyElsewhere: Bool {
        (controller.isRunning || controller.isPaused) && controller.runningSetID != set.id
    }
    private var reRenderTitle: String {
        if isRendering { return "Rendering…" }
        if let queuePosition { return "Queued · \(StyleCard.ordinal(queuePosition))" }
        return isRendered ? "Re-render" : "Render"
    }
    /// A hidden style with no image yet: unhide it first, as on its card.
    private var hiddenUnrendered: Bool { !isRendered && controller.isHidden(style) }
    private var reRenderHelp: String {
        if hiddenUnrendered { return "Hidden. Unhide it to render it." }
        if busyElsewhere { return "Another set is rendering. Wait for it to finish, or cancel it." }
        if queuePosition != nil {
            return controller.isPaused
                ? "Queued behind a paused batch — Resume to render it. Click to take it out of the queue."
                : "Queued. Click to take it out of the queue."
        }
        if !isRendered {
            return controller.isRunning ? "Add this style to the end of the queue." : "Render this style with the set's seed and settings."
        }
        if controller.isRunning { return "Add this style to the end of the queue, rendered again with the set's seed and settings." }
        return "Render this style again with the set's seed and settings."
    }

    var body: some View {
        HStack(alignment: .top, spacing: TanqueDS.Spacing.lg) {
            ZStack {
                DashboardDS.surf2
                if let shown = image ?? cachedThumbnail {
                    // Fitted to all the space left of the info column; pinch to zoom.
                    // Dragging the unzoomed image hands over the PNG itself. Draw
                    // Things' canvas takes only the image from a drop; it reads the
                    // embedded settings only through Select From Files.
                    ZoomableImageView(image: shown, resetKey: style.key, cornerRadius: 0,
                                      dragItem: imageURL.map { url in { NSItemProvider(contentsOf: url) ?? NSItemProvider() } })
                        .help("Pinch to zoom, double-click to reset. Drag onto Draw Things' canvas to use the image; to load its settings too, use Show in Finder and open the file in Draw Things with Select From Files.")
                } else if !isRendered && !isRendering && queuePosition == nil {
                    // Not rendered yet: the same placeholder as its card.
                    VStack(spacing: 8) {
                        if let error = render?.errorMessage {
                            Image(systemName: "exclamationmark.triangle").foregroundStyle(DashboardDS.red)
                            Text(error).font(TanqueDS.Font.mono(11)).foregroundStyle(DashboardDS.red)
                                .multilineTextAlignment(.center)
                        } else {
                            Text(StyleLibrary.displayName(style.name))
                                .font(TanqueDS.Font.mono(13)).foregroundStyle(DashboardDS.muted2)
                                .multilineTextAlignment(.center)
                            Text(hiddenUnrendered ? "Hidden · not rendered" : "Not rendered yet")
                                .font(TanqueDS.Font.mono(10.5)).foregroundStyle(DashboardDS.muted)
                        }
                    }
                    .padding(24)
                }
                // Over the old image too: a Re-render takes about a minute and otherwise
                // only the button's title would say anything was happening.
                if isRendering { StyleRenderingBadge() }
                else if let queuePosition { StyleRenderingBadge(queuePosition: queuePosition) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(DashboardDS.border, lineWidth: 1))

            VStack(alignment: .leading, spacing: TanqueDS.Spacing.sm) {
                HStack(spacing: 8) {
                    Text(style.name).font(TanqueDS.Font.monoSemiBold(15)).foregroundStyle(DashboardDS.text)
                    switch controller.origin(of: style) {
                    case .added: StyleOriginBadge(text: "MINE")
                    case .edited: StyleOriginBadge(text: "EDITED")
                    case .bundled: EmptyView()
                    }
                }
                Text(style.section).font(TanqueDS.Font.mono(11)).foregroundStyle(DashboardDS.muted)
                if controller.isEditedSinceRender(style, in: currentSet) {
                    Text("You've edited this style since the image was rendered. Re-render to see the new version.")
                        .font(TanqueDS.Font.bodySmall).foregroundStyle(DashboardDS.orange)
                }
                ScrollView {
                    Text(style.prompt)
                        .font(TanqueDS.Font.body)
                        .foregroundStyle(DashboardDS.muted2)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let error = render?.errorMessage {
                    Text("Last attempt failed: \(error)")
                        .font(TanqueDS.Font.bodySmall).foregroundStyle(DashboardDS.red)
                }
                // A refusal (no model, a video model) is otherwise shown only behind this sheet.
                if askedToRender, let refusal = controller.refusal {
                    Text(refusal).font(TanqueDS.Font.bodySmall).foregroundStyle(DashboardDS.red)
                }
                if let copied {
                    Text(copied).font(TanqueDS.Font.bodySmall).foregroundStyle(DashboardDS.green)
                }
                if let revertError {
                    Text(revertError).font(TanqueDS.Font.bodySmall).foregroundStyle(DashboardDS.red)
                }
                HStack(spacing: TanqueDS.Spacing.sm) {
                    let favorite = controller.isFavorite(style)
                    Button { controller.toggleFavorite(style) } label: {
                        // One word, so it fits half the row; the star shows the state.
                        Label(favorite ? "Favorited" : "Favorite",
                              systemImage: favorite ? "star.fill" : "star")
                            .lineLimit(1)
                    }
                    .buttonStyle(DashboardGhostButtonStyle())
                    .help(favorite ? "Remove from Favorites" : "Add to Favorites")
                    // A button and popover, not a Menu: an AppKit-backed menu button only
                    // takes clicks on its title, so most of an outlined menu was dead.
                    Button("Collections") { showCollections = true }
                        .buttonStyle(DashboardGhostButtonStyle())
                        .popover(isPresented: $showCollections, arrowEdge: .bottom) {
                            collectionsPopover
                        }
                }
                HStack(spacing: TanqueDS.Spacing.sm) {
                    Button("Copy style") { copy(style.prompt, as: "Style copied") }
                        .buttonStyle(DashboardGhostButtonStyle())
                    Button("Copy prompt") {
                        copy(StyleLibrary.styledPrompt(style: style, subject: set.subject), as: "Prompt copied")
                    }
                    .buttonStyle(DashboardGhostButtonStyle())
                }
                HStack(spacing: TanqueDS.Spacing.sm) {
                    Button("Edit style…") { editing = .edit(style) }
                        .buttonStyle(DashboardGhostButtonStyle())
                        .disabled(controller.isHidden(style))
                        .help("Change the name, the style paragraph or the category. Your change is kept apart from the bundled library.")
                    if controller.origin(of: style) == .edited {
                        Button("Revert to original…") { confirmRevert = true }
                            .buttonStyle(DashboardGhostButtonStyle())
                            .help("Discard your edit and go back to the bundled style.")
                    }
                }
                // The renders sit in UUID-named folders inside the app's container, which
                // nobody can find by hand from Draw Things' Select From Files panel.
                Button("Show in Finder") {
                    if let url = imageURL {
                        NSWorkspace.shared.selectFile(url.path, inFileViewerRootedAtPath: "")
                    }
                }
                .buttonStyle(DashboardGhostButtonStyle())
                .disabled(imageURL == nil)
                .help("Show the PNG in Finder. To load its prompt and settings in Draw Things, open it there with Select From Files.")
                HStack(spacing: TanqueDS.Spacing.sm) {
                    // While this set is rendering, a Re-render joins its queue, and
                    // clicking again takes it back out — the same as a queued card.
                    Button(reRenderTitle) {
                        if queuePosition != nil {
                            controller.dequeue(style)
                        } else {
                            askedToRender = true
                            controller.render([style], inSet: set.id, force: true)
                        }
                    }
                    .buttonStyle(DashboardGhostButtonStyle())
                    .disabled(isRendering || busyElsewhere || hiddenUnrendered)
                    .help(reRenderHelp)
                    Button("Send to Generate", action: onSendToGenerate)
                        .buttonStyle(DashboardPrimaryButtonStyle())
                }
                HStack(spacing: 6) {
                    if let position {
                        pageButton("chevron.left", action: onPrevious, help: "Previous style (←)")
                        Text(verbatim: "\(position.index) of \(position.count)")
                            .font(TanqueDS.Font.mono(10.5))
                            .foregroundStyle(DashboardDS.muted)
                            .monospacedDigit()
                        pageButton("chevron.right", action: onNext, help: "Next style (→)")
                    }
                    Spacer()
                    Button("Close", action: onClose)
                        .help("Back to the grid (Esc)")
                        .buttonStyle(.dashboardPlain)
                        .font(TanqueDS.Font.bodySmall)
                        .foregroundStyle(DashboardDS.muted2)
                        .keyboardShortcut(.cancelAction)
                }
            }
            .frame(width: 320)
        }
        .padding(TanqueDS.Spacing.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DashboardDS.bg)
        .environment(\.colorScheme, .light)
        .sheet(item: $editing) { target in
            StyleEditorSheet(target: target, controller: controller)
        }
        .confirmationDialog("Revert \u{201C}\(style.name)\u{201D} to the original?",
                            isPresented: $confirmRevert, titleVisibility: .visible) {
            Button("Revert to Original", role: .destructive) {
                do { try controller.revertToOriginal(style) } catch { copied = nil; revertError = error.localizedDescription }
            }
            Button("Cancel", role: .cancel) {}
                .keyboardShortcut(.defaultAction)
        } message: {
            if let original = controller.original(of: style) {
                Text("Your edit is discarded and the style goes back to \u{201C}\(original.name)\u{201D} in \(original.section), as shipped. This can't be undone.")
            }
        }
        // Keyed on the render time so a Re-render swaps the image in place.
        .task(id: render?.renderedAt) {
            guard let url = imageURL else { image = nil; return }
            image = await Task.detached(priority: .userInitiated) { NSImage(contentsOf: url) }.value
        }
    }

    private var collectionsPopover: some View {
        let own = controller.collections.filter { !$0.isFavorites }
        return VStack(alignment: .leading, spacing: TanqueDS.Spacing.sm) {
            Text("COLLECTIONS").font(TanqueDS.Font.monoSemiBold(10.5)).foregroundStyle(DashboardDS.muted)
            if own.isEmpty {
                Text("None yet — name one below.")
                    .font(TanqueDS.Font.bodySmall).foregroundStyle(DashboardDS.muted)
            }
            ForEach(own) { collection in
                let on = controller.contains(style, in: collection.id)
                Button { controller.toggle(style, in: collection.id) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: on ? "checkmark.square.fill" : "square")
                            .foregroundStyle(on ? DashboardDS.brass : DashboardDS.muted2)
                        Text(collection.name).font(TanqueDS.Font.body).foregroundStyle(DashboardDS.text)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 3)
                }
                .buttonStyle(.dashboardPlain)
            }
            Divider()
            HStack(spacing: 6) {
                TextField("", text: $newCollectionName,
                          prompt: Text("New collection").foregroundStyle(DashboardDS.muted))
                    .textFieldStyle(.plain)
                    .font(TanqueDS.Font.body)
                    .foregroundStyle(DashboardDS.text)
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(DashboardDS.border, lineWidth: 1))
                    .onSubmit(addToNewCollection)
                let blank = newCollectionName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Button("Add", action: addToNewCollection)
                    .buttonStyle(DashboardPrimaryButtonStyle())
                    .disabled(blank)
                    .opacity(blank ? 0.45 : 1)
            }
        }
        .padding(TanqueDS.Spacing.md)
        .frame(width: 260)
        .background(DashboardDS.bg)
        .environment(\.colorScheme, .light)
    }

    private func pageButton(_ symbol: String, action: (() -> Void)?, help: String) -> some View {
        Button { action?() } label: {
            Image(systemName: symbol)
                .font(TanqueDS.Font.monoSemiBold(11))
                .frame(width: 24, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.dashboardPlain)
        .foregroundStyle(action == nil ? DashboardDS.muted.opacity(0.45) : DashboardDS.text)
        .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(DashboardDS.border, lineWidth: 1))
        .disabled(action == nil)
        .help(help)
    }

    /// Makes the collection with this style already in it.
    private func addToNewCollection() {
        guard controller.createCollection(named: newCollectionName, with: style) != nil else { return }
        newCollectionName = ""
    }

    private func copy(_ text: String, as confirmation: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = confirmation
    }
}
