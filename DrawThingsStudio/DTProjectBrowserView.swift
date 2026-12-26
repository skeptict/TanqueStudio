//
//  DTProjectBrowserView.swift
//  TanqueStudio
//
//  3-column browser for Draw Things project databases.
//
//  On the Dashboard's paper palette since 2026-07-26. It was the last screen
//  still asking for `.preferredColorScheme(.dark)` while being hosted inside the
//  Dashboard's light shell, which is not a cosmetic mismatch: a `Text` with no
//  explicit colour resolved its primary for LIGHT mode and landed on this view's
//  near-black background, so the project names were invisible. Painting the
//  browser in DashboardDS removes the conflict rather than patching each Text.
//

import SwiftUI
import TipKit

struct DTProjectBrowserView: View {
    let vm: GenerateViewModel
    let onNavigateToGenerate: () -> Void
    /// A project to open on arrival (from the ⌘K bar), matched by URL against
    /// this view's own project list, then cleared.
    var pendingProjectURL: Binding<URL?> = .constant(nil)

    @State private var browser = DTProjectBrowserViewModel()
    @State private var entryToDelete: DTGenerationEntry?
    @State private var showDeleteConfirmation = false
    /// The representative of a clip awaiting a Delete Series confirmation.
    @State private var seriesToDelete: DTGenerationEntry?
    /// The representative of a clip awaiting an export-shape choice.
    @State private var seriesToExport: DTGenerationEntry?
    /// Score this clip: the sheet's model, and the clip it scores.
    @State private var scoreModel: ScoreClipModel?
    @State private var scoreEntry: DTGenerationEntry?
    @State private var bulkExportScope: BulkExportRequest?
    /// Folder rows the user has collapsed in the Projects sidebar. Session-only —
    /// matches the same in-memory collapse pattern used by StoryFlowVariablesPanel.
    @State private var collapsedFolders: Set<UUID> = []
    /// Projects waiting on the "Draw Things is running" note before the folder picker.
    @State private var projectsAwaitingDTNote: [DTProjectInfo]?
    @FocusState private var projectListFocused: Bool

    // Two loaders rather than one: hovering the grid must not evict the clip the
    // detail column is playing, and vice versa. Only one cell is hovered at a
    // time, so the grid needs exactly one.
    @State private var hoverLoader = DTClipFrameLoader()
    @State private var detailLoader = DTClipFrameLoader()
    @State private var hoveredClipID: Int64?
    @State private var isDetailPlaying = true
    @State private var detailFrameIndex = 0
    /// Playback's clock origin for the detail column. Mutable, unlike the hover
    /// preview's, so that resuming after a scrub carries on from where the
    /// scrubber was parked rather than from wherever the wall clock had got to.
    @State private var detailStartedAt = Date()
    @State private var audio = DTClipAudioPlayer()

    /// The large view over the grid column: the selection, fitted to all the
    /// space that column has. Opened by a click, Return or Space; Escape (or
    /// Grid) goes back. The grid stays laid out underneath, so the arrow keys
    /// keep scrolling the selection into view and closing lands where you were.
    @State private var largeViewOpen = false
    /// The full-size picture for the large view. Keyed by row so a load that
    /// finishes late never shows over the next selection.
    @State private var largeImage: (rowid: Int64, image: NSImage)?
    /// A row Draw Things stored no preview for, so the large view says so
    /// instead of spinning forever.
    @State private var largeImageMissing: Int64?
    @FocusState private var gridFocused: Bool
    @FocusState private var largeViewFocused: Bool
    @State private var gridWidth: CGFloat = 0
    private static let cardMinimumWidth: CGFloat = 120
    private static let cardMaximumWidth: CGFloat = 160
    private static let cardSpacing: CGFloat = 8

    private let multiSelectTip = CmdClickMultiSelectTip()

    var body: some View {
        Group {
            if browser.hasFolderAccess {
                browserContent
            } else {
                emptyState
            }
        }
        .background(DashboardDS.bg)
        .alert("Delete Generation?", isPresented: $showDeleteConfirmation, presenting: entryToDelete) { entry in
            Button("Cancel", role: .cancel) { entryToDelete = nil }
            Button("Delete", role: .destructive) {
                Task { @MainActor in
                    await browser.deleteEntry(entry)
                    entryToDelete = nil
                }
            }
        } message: { _ in
            Text("This permanently removes this generation and its thumbnail from the Draw Things database. Close Draw Things before deleting for best results.")
        }
        // Separate from the single-entry alert on purpose: deleting a clip removes
        // hundreds of rows, so the count belongs in the button rather than behind a
        // generic "Delete".
        .alert("Delete Video Series?", isPresented: Binding(
            get: { seriesToDelete != nil },
            set: { if !$0 { seriesToDelete = nil } }
        ), presenting: seriesToDelete) { entry in
            Button("Cancel", role: .cancel) { seriesToDelete = nil }
            Button("Delete \(browser.frameCount(for: entry) ?? 1) Frames", role: .destructive) {
                Task { @MainActor in
                    await browser.deleteSeries(representative: entry)
                    seriesToDelete = nil
                }
            }
        } message: { entry in
            Text("This permanently removes all \(browser.frameCount(for: entry) ?? 1) frames of this render and their thumbnails from the Draw Things database. Close Draw Things before deleting for best results.")
        }
        .sheet(item: $seriesToExport) { entry in
            DTSeriesExportSheet(
                frameCount: browser.frameCount(for: entry) ?? 1,
                fps: browser.framesPerSecond(for: entry) ?? 25,
                onCancel: { seriesToExport = nil },
                onExport: { mode in
                    seriesToExport = nil
                    chooseFolderAndExportSeries(mode, representative: entry)
                }
            )
        }
        .sheet(item: $scoreModel) { model in
            ScoreClipSheet(model: model) { soundtrack in
                if let entry = scoreEntry { chooseFolderAndExportScored(soundtrack, representative: entry) }
            }
        }
        .sheet(isPresented: Binding(
            get: { browser.projectExportRun != nil },
            set: { _ in }
        )) {
            if let run = browser.projectExportRun {
                DTProjectExportSheet(run: run,
                                     onCancel: { browser.cancelProjectExport() },
                                     onDone: { browser.dismissProjectExport() })
                    .interactiveDismissDisabled()
            }
        }
        .alert("Draw Things is running", isPresented: Binding(
            get: { projectsAwaitingDTNote != nil },
            set: { if !$0 { projectsAwaitingDTNote = nil } }
        ), presenting: projectsAwaitingDTNote) { projects in
            Button("Cancel", role: .cancel) { projectsAwaitingDTNote = nil }
            Button("Continue") {
                projectsAwaitingDTNote = nil
                chooseFolderAndExportProjects(projects)
            }
        } message: { _ in
            Text("For the cleanest copies, quit Draw Things first so nothing is being written while the export runs. You can continue anyway — the originals are only read, never changed.")
        }
        .sheet(item: $bulkExportScope) { wrapper in
            let scope = wrapper.scope
            let plan = browser.exportPlan(scope, mode: .movie)
            DTBulkExportSheet(
                title: scope == .all ? "Export Project" : "Export Selected",
                cellCount: plan.images.count + plan.clipCount,
                clipCount: plan.clipCount,
                detail: { browser.exportPlan(scope, mode: $0).summary(for: $0) },
                onCancel: { bulkExportScope = nil },
                onExport: { mode in
                    bulkExportScope = nil
                    chooseFolderAndExport(scope, mode: mode)
                }
            )
        }
    }

    /// `sheet(item:)` needs an Identifiable, and the scope enum is a plain value.
    struct BulkExportRequest: Identifiable {
        let scope: DTProjectBrowserViewModel.ExportScope
        var id: String { scope == .all ? "all" : "selected" }
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: 20) {
            Image(systemName: "cylinder.split.1x2")
                .font(.system(size: 48))
                .foregroundStyle(DashboardDS.muted)
            Text("Browse Draw Things Projects")
                .font(.title2)
                .fontWeight(.semibold)
                .foregroundStyle(DashboardDS.text)
            Text("Select a folder containing .sqlite3 project files.")
                .foregroundStyle(DashboardDS.muted2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)

            HStack(spacing: 6) {
                Text(Self.defaultDTDocumentsPath)
                    .font(TanqueDS.Font.mono(11))
                    .foregroundStyle(DashboardDS.muted)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Button {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(Self.defaultDTDocumentsPath, forType: .string)
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.storyFlowHeaderIcon)
                .help("Copy the default Draw Things documents path")
            }
            .frame(maxWidth: 420)

            HStack(spacing: 10) {
                Button(action: { browser.addFolder() }) {
                    Label("Add Folder…", systemImage: "folder.badge.plus")
                }
                .buttonStyle(DashboardPrimaryButtonStyle())
                HelpTopicLink(title: "Learn more…", topic: HelpTopicID.dtBrowser, font: .callout)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Draw Things' default per-user documents container (holds project .sqlite3 files).
    private static let defaultDTDocumentsPath =
        "~/Library/Containers/com.liuliu.draw-things/Data/Documents/"

    // MARK: - Browser Content

    private var browserContent: some View {
        HSplitView {
            projectListColumn
                .frame(minWidth: 200, idealWidth: 240, maxWidth: 600)
                .opensSplit(at: 300)
            thumbnailGridColumn
                // Covered by the large view: out of reach of clicks, Tab and VoiceOver.
                .disabled(largeViewOpen)
                .accessibilityHidden(largeViewOpen)
                .overlay {
                    if largeViewOpen, let entry = browser.selectedEntry {
                        largeView(entry)
                    }
                }
                .frame(minWidth: 300, idealWidth: 500)
            detailColumn
                .frame(minWidth: 280, idealWidth: 340)
        }
        // Once, on arriving: the arrow keys browse renders, not whatever had focus.
        .onAppear {
            gridFocused = true
            openPendingProject()
        }
        .onChange(of: pendingProjectURL.wrappedValue) { _, _ in openPendingProject() }
        .onChange(of: browser.selectedProject) { _, _ in
            largeViewOpen = false
            largeImage = nil
        }
        // Deleted, or the project emptied: nothing left to show large.
        .onChange(of: browser.selectedEntry?.id) { _, id in
            if id == nil { largeViewOpen = false }
        }
    }

    // MARK: - Left: Project List

    /// Opens `pendingProjectURL` the way a plain click on its row would.
    private func openPendingProject() {
        guard let url = pendingProjectURL.wrappedValue else { return }
        pendingProjectURL.wrappedValue = nil
        guard let project = browser.projects.first(where: { $0.url == url }) else {
            vm.transientWarning = "That project isn't in the Project Browser's folders."
            return
        }
        browser.clickProject(project, command: false, shift: false, visibleOrder: visibleProjectOrder)
    }

    private var projectListColumn: some View {
        VStack(spacing: 0) {
            StoryFlowPanelHeader(title: "Projects") {
                Button { beginProjectExport() } label: {
                    Text(exportableProjects.count > 1 ? "Export \(exportableProjects.count)…" : "Export…")
                        .font(TanqueDS.Font.monoSemiBold(11))
                        .foregroundStyle(exportableProjects.isEmpty ? DashboardDS.muted : DashboardDS.brass)
                }
                .buttonStyle(.plain)
                .disabled(exportableProjects.isEmpty || browser.projectExportRun != nil)
                .help("Export compacted copies of the selected projects (⌘-click or ⇧-click to select several, ⌘A for all)")
                Button { browser.addFolder() } label: {
                    Image(systemName: "folder.badge.plus")
                }
                .buttonStyle(.storyFlowHeaderIcon)
                .help("Add folder")
            }

            if browser.projects.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "questionmark.folder")
                        .font(.system(size: 28))
                        .foregroundStyle(DashboardDS.muted)
                    Text("No .sqlite3 files found")
                        .font(.callout)
                        .foregroundStyle(DashboardDS.muted2)
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        if browser.folders.count > 1 {
                            ForEach(browser.folders) { folder in
                                folderSection(folder)
                            }
                        } else {
                            ForEach(browser.projects) { project in
                                projectRow(project)
                            }
                        }
                    }
                    .padding(6)
                }
                .focusable()
                .focusEffectDisabled()
                .focused($projectListFocused)
                .background {
                    // ⌘A only while the list has focus, so it never steals Select All
                    // from the search field or the grid.
                    if projectListFocused {
                        Button("") { browser.selectAllProjects(visibleOrder: visibleProjectOrder) }
                            .keyboardShortcut("a", modifiers: .command)
                            .opacity(0)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
        .background(DashboardDS.surf1)
    }

    /// The project rows in the order they are drawn, without collapsed folders.
    private var visibleProjectOrder: [DTProjectInfo] {
        guard browser.folders.count > 1 else { return browser.projects }
        return browser.folders
            .filter { !collapsedFolders.contains($0.id) }
            .flatMap { browser.projectsByFolder[$0.url.path] ?? [] }
    }

    /// What Export… would act on: the selection, or the open project when nothing
    /// else has been picked.
    private var exportableProjects: [DTProjectInfo] {
        if browser.selectedProjectIDs.isEmpty {
            return browser.selectedProject.map { [$0] } ?? []
        }
        return browser.projects.filter { browser.selectedProjectIDs.contains($0.id) }
    }

    private func beginProjectExport(_ projects: [DTProjectInfo]? = nil) {
        let projects = projects ?? exportableProjects
        guard !projects.isEmpty, browser.projectExportRun == nil else { return }
        let dtRunning = !NSRunningApplication
            .runningApplications(withBundleIdentifier: "com.liuliu.draw-things").isEmpty
        if dtRunning {
            projectsAwaitingDTNote = projects
        } else {
            chooseFolderAndExportProjects(projects)
        }
    }

    private func chooseFolderAndExportProjects(_ projects: [DTProjectInfo]) {
        let folderName = DTProjectExporter.exportFolderName()
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Export Here"
        panel.message = "Choose where to export \(projects.count) project\(projects.count == 1 ? "" : "s"). A new folder named “\(folderName)” will be created inside it."
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            browser.startProjectExport(projects, into: url)
        }
    }

    private func copyPath(_ url: URL) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(url.path, forType: .string)
    }

    private func folderSection(_ folder: DTBookmarkedFolder) -> some View {
        let isCollapsed = collapsedFolders.contains(folder.id)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(DashboardDS.muted)
                Image(systemName: folder.isAvailable ? "folder.fill" : "externaldrive.badge.xmark")
                    .font(.caption)
                    .foregroundStyle(folder.isAvailable ? DashboardDS.brass : DashboardDS.orange)
                VStack(alignment: .leading, spacing: 1) {
                    Text(folder.displayName)
                        .font(TanqueDS.Font.monoSemiBold(10.5))
                        .foregroundStyle(folder.isAvailable ? DashboardDS.brass : DashboardDS.orange)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let parent = folder.parentDisplayPath {
                        Text(parent)
                            .font(TanqueDS.Font.mono(9.5))
                            .foregroundStyle(DashboardDS.muted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer()
                Button { browser.removeFolder(folder) } label: {
                    Image(systemName: "xmark.circle")
                        .font(.caption)
                        .foregroundStyle(DashboardDS.muted)
                }
                .buttonStyle(.plain)
                .help("Remove folder")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.easeInOut(duration: 0.15)) {
                    if isCollapsed { collapsedFolders.remove(folder.id) }
                    else { collapsedFolders.insert(folder.id) }
                }
            }
            .help(folder.url.path)
            .contextMenu {
                Button("Copy Path") { copyPath(folder.url) }
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([folder.url])
                }
                .disabled(!folder.isAvailable)
            }

            if !isCollapsed {
                if !folder.isAvailable {
                    Label("Volume not available", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(DashboardDS.orange)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 4)
                }

                let folderProjects = browser.projectsByFolder[folder.url.path] ?? []
                if folderProjects.isEmpty && folder.isAvailable {
                    Text("No databases found")
                        .font(.caption2)
                        .foregroundStyle(DashboardDS.muted)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 4)
                } else {
                    ForEach(folderProjects) { project in projectRow(project) }
                }
            }
        }
    }

    private func projectRow(_ project: DTProjectInfo) -> some View {
        let isOpen = browser.selectedProject == project
        let isSelected = browser.selectedProjectIDs.isEmpty
            ? isOpen
            : browser.selectedProjectIDs.contains(project.id)
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(project.name)
                    .font(TanqueDS.Font.mono(12))
                    .foregroundStyle(isOpen ? DashboardDS.brass : DashboardDS.text)
                    .lineLimit(1)
                Text(DTProjectBrowserViewModel.formatFileSize(project.fileSize))
                    .font(TanqueDS.Font.mono(10))
                    .foregroundStyle(DashboardDS.muted)
            }
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(isSelected ? DashboardDS.brassSubtle : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture {
            let flags = NSEvent.modifierFlags
            let command = flags.contains(.command)
            let shift = flags.contains(.shift)
            browser.clickProject(project, command: command, shift: shift,
                                 visibleOrder: visibleProjectOrder)
            if command || shift {
                // Building a selection: ⌘A should go to this list.
                projectListFocused = true
            } else {
                // Picking a project means browsing it: the arrow keys go to its grid.
                gridFocused = true
            }
        }
        .help(project.url.path)
        .contextMenu {
            // Like Finder: right-clicking outside the selection acts on that row alone.
            let targets = isSelected ? exportableProjects : [project]
            Button(targets.count > 1 ? "Export \(targets.count) Projects…" : "Export…") {
                beginProjectExport(targets)
            }
            .disabled(browser.projectExportRun != nil)
            Divider()
            Button("Copy Path") { copyPath(project.url) }
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([project.url])
            }
            Divider()
            Button("Select All Projects") {
                browser.selectAllProjects(visibleOrder: visibleProjectOrder)
                projectListFocused = true
            }
        }
    }

    // MARK: - Center: Thumbnail Grid

    private var thumbnailGridColumn: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(DashboardDS.muted)
                TextField("Search prompts…", text: $browser.searchText)
                    .storyFlowFieldChrome()
                    // Return or Escape hands the arrow keys back to the grid.
                    .onSubmit { gridFocused = true }
                    .onExitCommand { gridFocused = true }
                if !browser.searchText.isEmpty {
                    Button { browser.searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(DashboardDS.muted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(DashboardDS.surf2)
            .overlay(alignment: .bottom) {
                Rectangle().fill(DashboardDS.border).frame(height: 1)
            }

            if browser.selectedProject == nil {
                Spacer()
                Text("Select a project")
                    .foregroundStyle(DashboardDS.muted2)
                Spacer()
            } else if browser.isLoading && browser.entries.isEmpty {
                Spacer()
                ProgressView("Loading…")
                    .tint(DashboardDS.brass)
                    .foregroundStyle(DashboardDS.muted2)
                Spacer()
            } else if let msg = browser.errorMessage, browser.entries.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.title2)
                        .foregroundStyle(DashboardDS.orange)
                    Text(msg)
                        .font(.callout)
                        .foregroundStyle(DashboardDS.muted2)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 280)
                }
                Spacer()
            } else {
                thumbnailGrid
            }
        }
        .background(DashboardDS.bg)
    }

    // Selection status + export actions. ⌘-click thumbnails to multi-select.
    private var exportToolbar: some View {
        HStack(spacing: 8) {
            Text(browser.selectedEntryIDs.isEmpty
                 ? "\(browser.entryCount) image\(browser.entryCount == 1 ? "" : "s")"
                 : "\(browser.selectedEntryIDs.count) selected")
                .font(TanqueDS.Font.mono(11))
                .foregroundStyle(DashboardDS.muted2)
            Spacer()
            if browser.isExporting {
                ProgressView()
                    .controlSize(.small)
                    .tint(DashboardDS.brass)
                toolbarAction("Cancel") { browser.cancelExport() }
            } else {
                if !browser.selectedEntryIDs.isEmpty {
                    toolbarAction("Deselect") { browser.clearEntrySelection() }
                    toolbarAction("Export Selected…") { beginBulkExport(.selected) }
                }
                toolbarAction("Export All…") { beginBulkExport(.all) }
                    .disabled(browser.entryCount == 0)
                    .help("Export every cell in this project — clips as movies, stills as images (⌘-click thumbnails to export a subset)")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(DashboardDS.surf2)
        .overlay(alignment: .bottom) {
            Rectangle().fill(DashboardDS.border).frame(height: 1)
        }
    }

    /// Text action in the export toolbar. `.borderless` would take its colour
    /// from the system accent, which is whatever the user picked in System
    /// Settings and reads as a foreign blue against the paper palette.
    private func toolbarAction(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(TanqueDS.Font.monoSemiBold(11))
                .foregroundStyle(DashboardDS.brass)
        }
        .buttonStyle(.plain)
    }

    private var thumbnailGrid: some View {
        VStack(spacing: 0) {
            exportToolbar
            thumbnailScroll
        }
        .alert("Export", isPresented: Binding(
            get: { browser.exportSummary != nil },
            set: { if !$0 { browser.exportSummary = nil } }
        )) {
            Button("OK") { browser.exportSummary = nil }
        } message: {
            Text(browser.exportSummary ?? "")
        }
    }

    private var thumbnailScroll: some View {
        // Snapshot once per body pass — filteredEntries filters on every access.
        let entries = browser.filteredEntries
        return ScrollViewReader { proxy in
        ScrollView {
            LazyVGrid(columns: gridColumns, spacing: Self.cardSpacing) {
                ForEach(entries) { entry in
                    Group {
                        if entry.id == entries.first?.id {
                            thumbnailCell(entry).popoverTip(multiSelectTip)
                        } else {
                            thumbnailCell(entry)
                        }
                    }
                    // Inside the lazy grid, onAppear fires when the cell scrolls
                    // near-visible — reaching the last row auto-loads the next
                    // page (which also prefetches one page ahead, see
                    // loadNextPage). Outside the grid it would fire immediately.
                    .onAppear {
                        if entry.id == entries.last?.id { browser.loadMore() }
                    }
                    .id(entry.id)
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gridWidth = $0 }
            // The grid takes the arrow keys only while it has focus, so the search
            // field keeps them while you type.
            .focusable()
            .focused($gridFocused)
            .focusEffectDisabled()
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .return, .space]) { press in
                handleBrowseKey(press.key, entries: entries)
            }
            .padding(12)

            if browser.hasMoreEntries {
                // Fallback for the case where the last cell appeared while a
                // load was already in flight and the auto-trigger was skipped.
                Button {
                    browser.loadMore()
                } label: {
                    if browser.isLoading {
                        ProgressView()
                            .scaleEffect(0.7)
                            .tint(DashboardDS.brass)
                    } else {
                        Text("Load more (\(browser.entryCount - browser.entries.count) remaining)")
                            .font(TanqueDS.Font.monoSemiBold(11.5))
                            .foregroundStyle(DashboardDS.brass)
                    }
                }
                .buttonStyle(.plain)
                .padding(.bottom, 16)
                .disabled(browser.isLoading)
            }
        }
        // Keep the selection in view as the arrow keys (or the large view) move it,
        // and fetch the next page on reaching the end of this one.
        .onChange(of: browser.selectedEntry?.id) { _, id in
            guard let id else { return }
            withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) }
            if id == entries.last?.id, browser.hasMoreEntries { browser.loadMore() }
        }
        // Back from the large view: the grid may have reflowed (the window was
        // resized meanwhile), so bring the selection into view again.
        .onChange(of: largeViewOpen) { _, open in
            guard !open, let id = browser.selectedEntry?.id else { return }
            proxy.scrollTo(id)
        }
        }
    }

    /// Exactly as many columns as an adaptive grid would choose, but counted here
    /// so Up and Down know what's directly above and below.
    private var gridColumns: [GridItem] {
        guard gridWidth > 0 else {
            return [GridItem(.adaptive(minimum: Self.cardMinimumWidth, maximum: Self.cardMaximumWidth),
                             spacing: Self.cardSpacing)]
        }
        return Array(repeating: GridItem(.flexible(maximum: Self.cardMaximumWidth), spacing: Self.cardSpacing),
                     count: gridColumnCount)
    }

    private var gridColumnCount: Int {
        StyleGridNavigation.columnCount(forWidth: gridWidth, minimumCardWidth: Self.cardMinimumWidth,
                                        spacing: Self.cardSpacing)
    }

    /// The arrow keys, in the grid and in the large view alike: move the selection
    /// (↑ and ↓ by a grid row), stopping at the ends. Return or Space in the grid
    /// opens the selection large.
    private func handleBrowseKey(_ key: KeyEquivalent, entries: [DTGenerationEntry]) -> KeyPress.Result {
        let move: StyleGridNavigation.Move
        switch key {
        case .leftArrow: move = .left
        case .rightArrow: move = .right
        case .upArrow: move = .up
        case .downArrow: move = .down
        default:
            guard !largeViewOpen, let selected = browser.selectedEntry,
                  entries.contains(where: { $0.id == selected.id }) else { return .ignored }
            largeViewOpen = true
            return .handled
        }
        let target = StyleGridNavigation.move(move, from: browser.selectedEntry?.id,
                                              in: entries.map(\.id), columns: gridColumnCount)
        if let target, target != browser.selectedEntry?.id {
            browser.selectedEntry = entries.first { $0.id == target }
        }
        // Handled at the ends too: stopping there is the answer, not a beep.
        return .handled
    }

    private func closeLargeView() {
        largeViewOpen = false
        // Next turn: the grid is still disabled under the large view in this one,
        // and a disabled view can't take focus.
        Task { @MainActor in gridFocused = true }
    }

    // MARK: - Large view (over the grid column)

    private func largeView(_ entry: DTGenerationEntry) -> some View {
        let entries = browser.filteredEntries
        let index = entries.firstIndex { $0.id == entry.id }
        let total = browser.searchText.isEmpty ? max(browser.entryCount, entries.count) : entries.count
        let frameCount = browser.frameCount(for: entry)
        let shown = (largeImage?.rowid == entry.id ? largeImage?.image : nil) ?? entry.thumbnail

        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button(action: closeLargeView) {
                    Label("Grid", systemImage: "square.grid.2x2")
                }
                .buttonStyle(DashboardGhostButtonStyle())
                .fixedSize()
                .keyboardShortcut(.cancelAction)
                .help("Back to the grid (Esc)")
                Spacer()
                largePageButton("chevron.left", help: "Previous (←)",
                                enabled: (index ?? 0) > 0) {
                    _ = handleBrowseKey(.leftArrow, entries: entries)
                }
                if let index {
                    Text(verbatim: "\(index + 1) of \(total)")
                        .font(TanqueDS.Font.mono(10.5))
                        .foregroundStyle(DashboardDS.muted)
                        .monospacedDigit()
                }
                largePageButton("chevron.right", help: "Next (→)",
                                enabled: index.map { $0 < entries.count - 1 } ?? false) {
                    _ = handleBrowseKey(.rightArrow, entries: entries)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(DashboardDS.surf2)
            .overlay(alignment: .bottom) {
                Rectangle().fill(DashboardDS.border).frame(height: 1)
            }

            Group {
                if let frameCount {
                    clipViewer(entry, frameCount: frameCount, fill: true)
                } else if let shown {
                    // The half-size thumbnail stands in until the full picture decodes.
                    ZoomableImageView(image: shown, resetKey: entry.id)
                        .help("Pinch to zoom, drag to pan once zoomed, double-click to reset.")
                } else if largeImageMissing == entry.id {
                    VStack(spacing: 8) {
                        Image(systemName: "photo")
                            .font(.system(size: 28))
                            .foregroundStyle(DashboardDS.muted)
                        Text("Draw Things stored no preview for this render.")
                            .font(TanqueDS.Font.bodySmall)
                            .foregroundStyle(DashboardDS.muted2)
                    }
                } else {
                    ProgressView().tint(DashboardDS.brass)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(DashboardDS.bg)
        .focusable()
        .focused($largeViewFocused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            handleBrowseKey(press.key, entries: entries)
        }
        .onAppear { largeViewFocused = true }
        .task(id: entry.id) { await loadLargeImage(entry) }
    }

    private func largePageButton(_ symbol: String, help: String, enabled: Bool,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
        }
        .buttonStyle(.storyFlowHeaderIcon)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .help(help)
    }

    /// Decodes the full-size picture for a still (a clip plays its own frames).
    private func loadLargeImage(_ entry: DTGenerationEntry) async {
        guard browser.frameCount(for: entry) == nil, largeImage?.rowid != entry.id else { return }
        // A held arrow key runs ahead of the decoder: wait a beat, and decode only
        // where it stops.
        try? await Task.sleep(for: .milliseconds(80))
        guard !Task.isCancelled else { return }
        let full = await browser.fullImage(rowid: entry.id)
        guard !Task.isCancelled else { return }
        if let full {
            largeImage = (entry.id, full)
        } else {
            largeImageMissing = entry.id
        }
    }

    private func thumbnailCell(_ entry: DTGenerationEntry) -> some View {
        let isSelected = browser.selectedEntry == entry
        let isChecked = browser.selectedEntryIDs.contains(entry.id)
        let frameCount = browser.frameCount(for: entry)
        return VStack(spacing: 4) {
            // The square is established by an empty base view, and everything
            // else — thumbnail, badge, checkmark, selection ring — is an overlay
            // on top of it. An overlay never contributes to its parent's size, so
            // every corner alignment lands on an edge you can see.
            //
            // ORDER IS THE WHOLE FIX, not the choice of container. The previous
            // shape overlaid the badge on a ZStack and only then applied
            // `.aspectRatio(1, contentMode: .fit)`. Both shapes measure the same
            // from outside — 140 x 157 in a 140pt column — which is why this
            // looked like a styling problem for three attempts. The difference is
            // that `.aspectRatio(.fill)` inflates the ZStack's child frame, the
            // overlay aligns to *that*, and the square drawn afterwards does not
            // contain it. Rendering both shapes to a bitmap and counting the
            // badge's pixels settled it: old = 0 pixels, new = 314 at the
            // top-right corner. Anything overlaid here must come after the
            // aspect ratio is fixed.
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .background(DashboardDS.surf2)
                .overlay {
                    if let img = entry.thumbnail {
                        Image(nsImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        Image(systemName: "photo")
                            .foregroundStyle(DashboardDS.muted)
                    }
                }
                // Hover preview sits above the still and below the badge, so the
                // frame count stays readable while it plays. Mounted only for the
                // hovered cell and only once its frames are all decoded — until
                // then the cover frame stays put rather than stuttering through a
                // partial loop.
                .overlay {
                    if hoveredClipID == entry.id, !hoverLoader.frames.isEmpty,
                       let readyAt = hoverLoader.readyAt {
                        DTClipPlaybackView(
                            frames: hoverLoader.frames,
                            fps: browser.framesPerSecond(for: entry) ?? 25,
                            pausedIndex: 0,
                            isPlaying: true,
                            startedAt: readyAt
                        )
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(alignment: .topTrailing) {
                    if let frameCount {
                        videoBadge(frameCount: frameCount, fps: browser.framesPerSecond(for: entry))
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if hoveredClipID == entry.id, hoverLoader.isLoading {
                        ProgressView()
                            .controlSize(.small)
                            .tint(DashboardDS.onBrass)
                            .padding(5)
                            .background(DashboardDS.brass.opacity(0.85), in: Circle())
                            .padding(5)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if isChecked {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(DashboardDS.onBrass, DashboardDS.brass)
                            .padding(4)
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(isSelected ? DashboardDS.brass : DashboardDS.border,
                                      lineWidth: isSelected ? 2 : 1)
                }
                .contentShape(Rectangle())
                .onHover { inside in
                    guard frameCount != nil, let url = browser.selectedProject?.url else { return }
                    if inside {
                        hoveredClipID = entry.id
                        hoverLoader.load(clipKey: entry.id,
                                         frameRowids: browser.frameRowids(for: entry),
                                         from: url)
                    } else if hoveredClipID == entry.id {
                        hoveredClipID = nil
                        hoverLoader.cancel()
                    }
                }
                .help(frameCount.map {
                    "Video render — \($0) frames. Hover to play; click to open it large; ⌘-click to select for export."
                } ?? "Click to view large · arrow keys browse · ⌘-click to select for export")
                .onTapGesture {
                    if NSEvent.modifierFlags.contains(.command) {
                        browser.toggleEntrySelection(entry)
                        gridFocused = true
                    } else {
                        browser.selectedEntry = entry
                        largeViewOpen = true
                    }
                }

            Text(entry.prompt.isEmpty ? "(no prompt)" : entry.prompt)
                .font(TanqueDS.Font.mono(10))
                .foregroundStyle(DashboardDS.muted)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contextMenu {
            // Selection and export act on the cover frame only, matching the app's own
            // gallery convention for a video series. Delete Series below is the one
            // action that reaches every frame.
            Button(isChecked ? "Deselect" : "Select for Export") {
                browser.toggleEntrySelection(entry)
            }
            if let frameCount {
                Button("Export Series…") { seriesToExport = entry }
                Button("Score & Export Movie…") { openScoreSheet(for: entry) }
                    .disabled(browser.isExporting)
                Divider()
                Button(role: .destructive) {
                    seriesToDelete = entry
                } label: {
                    Label("Delete Series (\(frameCount) frames)", systemImage: "trash")
                }
            } else {
                Button(role: .destructive) {
                    entryToDelete = entry
                    showDeleteConfirmation = true
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        }
    }

    /// Frame-count badge, overlaid on the clip's cover frame.
    ///
    /// Drawn in the Dashboard's tokens rather than the raw black-on-white the draft
    /// used — that predates the paper palette and reads as a hole punched in the cell.
    ///
    /// An HStack rather than a Label: Label's title gets a tight width proposal in a
    /// narrow cell and truncates away entirely, leaving a play glyph and no count.
    ///
    /// The shadow is not decoration — the badge sits on an arbitrary image, so
    /// brass-on-brass is a real possibility and the pill needs its own edge.
    private func videoBadge(frameCount: Int, fps: Double?) -> some View {
        HStack(spacing: 3) {
            Image(systemName: "play.fill")
                .font(.system(size: 8, weight: .bold))
            Text("\(frameCount)")
                .font(TanqueDS.Font.monoSemiBold(10))
        }
        .foregroundStyle(DashboardDS.onBrass)
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(DashboardDS.brass.opacity(0.94), in: RoundedRectangle(cornerRadius: 4))
        .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
        .fixedSize()
        .padding(5)
        .help(fps.map { "\(frameCount) frames at \(Int($0)) fps" } ?? "\(frameCount) frames")
    }

    private func chooseFolderAndExportSeries(_ mode: DTSeriesExportMode,
                                             representative entry: DTGenerationEntry) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Export Here"
        panel.message = mode == .movie
            ? "Choose a folder for the assembled movie"
            : "Choose a folder for the exported frames"
        // A movie is assembled from frames, never saved as images: no choice to make.
        if mode != .movie { panel.addImageFormatChooser() }
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            browser.exportSeries(mode, representative: entry,
                                 format: mode == .movie ? .jpeg : DTImageExportFormat.saved,
                                 to: url)
        }
    }

    /// Score this clip: a soundtrack from a TanqueLoops loop or a YuE2 score.
    private func openScoreSheet(for entry: DTGenerationEntry) {
        // The sheet's ▶ Preview plays the soundtrack; the clip's own audio
        // shouldn't play over it.
        if isDetailPlaying {
            isDetailPlaying = false
            audio.pause()
        }
        Task { @MainActor in
            guard let model = await browser.scoreClipModel(for: entry) else { return }
            scoreEntry = entry
            scoreModel = model
        }
    }

    private func chooseFolderAndExportScored(_ soundtrack: ScoredSoundtrack,
                                             representative entry: DTGenerationEntry) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Export Here"
        panel.message = "Choose a folder for the scored movie"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            browser.exportSeries(.movie, representative: entry, soundtrack: soundtrack, to: url)
        }
    }

    /// Writes the frame currently under the scrubber.
    ///
    /// A save panel rather than the folder picker the other exports use — this
    /// writes exactly one file, so naming it is the point. The default name carries
    /// the frame number because "which frame was that" is the thing you lose.
    /// The format chooser keeps the name's extension in step with the format.
    private func exportCurrentFrame(_ entry: DTGenerationEntry) {
        let index = detailFrameIndex
        let rowid = browser.rowid(for: entry, frameIndex: index)
        let base = browser.selectedProject?.name.replacingOccurrences(of: ".sqlite3", with: "") ?? "frame"

        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        let initial = DTImageExportFormat.saved
        panel.allowedContentTypes = [initial == .png ? .png : .jpeg]
        panel.nameFieldStringValue = "\(base)-frame-\(String(format: "%04d", index + 1)).\(initial.fileExtension)"
        panel.message = "Save frame \(index + 1)"
        // Switching format keeps whatever name is in the field and swaps only the
        // extension. (Not used for the first name: an untouched panel reports
        // "Untitled", which would read as a name the user typed.)
        panel.addImageFormatChooser { format in
            let stem = (panel.nameFieldStringValue as NSString).deletingPathExtension
            panel.allowedContentTypes = [format == .png ? .png : .jpeg]
            panel.nameFieldStringValue = "\(stem).\(format.fileExtension)"
        }
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            let format = DTImageExportFormat.saved
            Task {
                browser.exportSummary = await browser.exportFrame(rowid: rowid,
                                                                  label: "frame \(index + 1)",
                                                                  format: format, to: url)
            }
        }
    }

    /// Asks how to treat clips before picking a folder — but only when the export
    /// actually contains one. For a project of stills the three modes are identical,
    /// so the sheet would be a step with one real answer.
    private func beginBulkExport(_ scope: DTProjectBrowserViewModel.ExportScope) {
        if browser.exportTouchesClips(scope) {
            bulkExportScope = BulkExportRequest(scope: scope)
        } else {
            chooseFolderAndExport(scope, mode: .coverFrame)
        }
    }

    private func chooseFolderAndExport(_ scope: DTProjectBrowserViewModel.ExportScope,
                                       mode: DTSeriesExportMode) {
        let plan = browser.exportPlan(scope, mode: mode)
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Export Here"
        panel.message = "Choose a folder — \(plan.summary(for: mode))"
        // Only when images will be written: an export of movies alone has no choice to make.
        let writesImages = !plan.images.isEmpty || !plan.frameSequences.isEmpty
        if writesImages { panel.addImageFormatChooser() }
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            browser.startExport(scope, mode: mode,
                                format: writesImages ? DTImageExportFormat.saved : .jpeg,
                                to: url)
        }
    }

    // MARK: - Right: Detail Panel

    private var detailColumn: some View {
        Group {
            if let entry = browser.selectedEntry {
                entryDetail(entry)
            } else {
                VStack {
                    Spacer()
                    Text("Select an image")
                        .foregroundStyle(DashboardDS.muted2)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            }
        }
        .background(DashboardDS.surf1)
        .onChange(of: browser.selectedEntry?.id) { _, _ in syncDetailClip() }
        // The clock starts when the frames do, not when the selection changed —
        // decoding a 369-frame clip takes long enough that the difference is
        // several seconds of clip already "played" before the first draw.
        .onChange(of: detailLoader.readyAt) { _, readyAt in
            guard readyAt != nil else { return }
            detailStartedAt = Date()
            detailFrameIndex = 0
            // Start sound with the picture, not when the clip was selected —
            // decoding the frames takes seconds.
            audio.play()
        }
    }

    private func entryDetail(_ entry: DTGenerationEntry) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // While the large view is open the picture (or clip) is there, so
                // nothing plays twice; this column keeps the actions and metadata.
                if largeViewOpen {
                    EmptyView()
                } else if let frameCount = browser.frameCount(for: entry) {
                    clipViewer(entry, frameCount: frameCount)
                } else if let img = entry.thumbnail {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .frame(maxWidth: .infinity)
                }

                // Action buttons
                VStack(spacing: 8) {
                    Button(action: { sendToGenerate(entry) }) {
                        Label("Send to Generate", systemImage: "arrow.right.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(DashboardPrimaryButtonStyle())

                    HStack(spacing: 8) {
                        Button("Copy Prompt") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(entry.prompt, forType: .string)
                        }
                        .buttonStyle(DashboardGhostButtonStyle())

                        Button("Copy Config") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(configJSON(for: entry), forType: .string)
                        }
                        .buttonStyle(DashboardGhostButtonStyle())
                    }

                    // The full picture once decoded, else the thumbnail: colours
                    // survive the downscale either way.
                    if let image = (largeImage?.rowid == entry.id ? largeImage?.image : nil) ?? entry.thumbnail {
                        Button("Extract Palette") {
                            NotificationCenter.default.post(name: .tanqueExtractPalette, object: image)
                        }
                        .buttonStyle(DashboardGhostButtonStyle())
                        .help("Find this image's main colours and the closest Wada palette")
                    }

                    // Own row, not squeezed into the HStack above — three items
                    // there wrapped "Copy Prompt"/"Copy Config" into a vertical
                    // stack of single letters at this panel's width.
                    HStack {
                        UseAsStoryStudioBaseMenu(configJSON: configJSON(for: entry), coverImage: entry.thumbnail)
                            .menuStyle(.borderlessButton)
                        Spacer()
                    }

                    // Scrubbing to the one good frame in a 257-frame clip and then
                    // being offered only "cover frame / every frame / .mp4" is the
                    // gap this closes. Only shown for clips — for a still, Export
                    // Series already means exactly this.
                    if browser.frameCount(for: entry) != nil {
                        Button("Export This Frame…") { exportCurrentFrame(entry) }
                            .buttonStyle(DashboardGhostButtonStyle())
                            .help("Write frame \(detailFrameIndex + 1) to disk.")
                    }
                }

                Rectangle().fill(DashboardDS.border).frame(height: 1)

                // Metadata
                VStack(alignment: .leading, spacing: 10) {
                    metadataRow("Prompt", value: entry.prompt.isEmpty ? "(none)" : entry.prompt)
                    if !entry.negativePrompt.isEmpty {
                        metadataRow("Negative", value: entry.negativePrompt)
                    }
                    metadataRow("Model", value: entry.model.isEmpty ? "Unknown" : entry.model)
                    metadataRow("Size", value: "\(entry.width) × \(entry.height)")
                    metadataRow("Steps", value: "\(entry.steps)")
                    metadataRow("Text Guidance", value: String(format: "%.1f", entry.guidanceScale))
                    metadataRow("Seed", value: "\(entry.seed)")
                    metadataRow("Sampler", value: entry.sampler)
                    if !entry.seedMode.isEmpty {
                        metadataRow("Seed Mode", value: entry.seedMode)
                    }
                    if entry.strength > 0 && entry.strength < 1 {
                        metadataRow("Strength", value: String(format: "%.2f", entry.strength))
                    }
                    if abs(entry.shift - 1.0) > 0.001 {
                        metadataRow("Shift", value: String(format: "%.2f", entry.shift))
                    }
                    if !entry.loras.isEmpty {
                        metadataRow("LoRAs", value: entry.loras.map { "\($0.file) (\(String(format: "%.2f", $0.weight)))" }.joined(separator: "\n"))
                    }
                    metadataRow("Date", value: DTProjectBrowserViewModel.formatDate(entry.wallClock))
                }
            }
            .padding(16)
        }
    }

    // MARK: - Clip viewer (detail column)

    /// The clip surface: frames, play/pause, scrubber. Shows the cover thumbnail
    /// until every frame has decoded, so playback never starts mid-clip.
    private func clipViewer(_ entry: DTGenerationEntry, frameCount: Int, fill: Bool = false) -> some View {
        let fps = browser.framesPerSecond(for: entry) ?? 25
        let ready = detailLoader.clipKey == entry.id && !detailLoader.frames.isEmpty
        let aspect = entry.height > 0 ? CGFloat(entry.width) / CGFloat(entry.height) : 1

        return VStack(spacing: 8) {
            ZStack {
                if ready {
                    DTClipPlaybackView(
                        frames: detailLoader.frames,
                        fps: fps,
                        pausedIndex: detailFrameIndex,
                        isPlaying: isDetailPlaying,
                        startedAt: detailStartedAt,
                        audioTime: { audio.currentTime }
                    )
                    .aspectRatio(aspect, contentMode: .fit)
                } else if let img = entry.thumbnail {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            // In the large view the clip takes all the height there is, too.
            .frame(maxWidth: .infinity, maxHeight: fill ? .infinity : nil)
            .overlay {
                if detailLoader.isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(DashboardDS.onBrass)
                        .padding(8)
                        .background(DashboardDS.brass.opacity(0.85), in: Circle())
                }
            }

            if ready {
                clipControls(fps: fps, frameCount: detailLoader.frames.count)
            } else {
                Text("\(frameCount) frames · \(Int(fps)) fps")
                    .font(TanqueDS.Font.mono(10.5))
                    .foregroundStyle(DashboardDS.muted)
            }
        }
    }

    /// Transport for the detail clip. Lives inside its own `TimelineView` so the
    /// scrubber and counter follow playback — they read the same clock the frames
    /// do, rather than being pushed from it.
    private func clipControls(fps: Double, frameCount: Int) -> some View {
        TimelineView(.animation(paused: !isDetailPlaying)) { context in
            let live = isDetailPlaying
                ? DTClipClock.frame(elapsed: context.date.timeIntervalSince(detailStartedAt),
                                    fps: fps, frameCount: frameCount)
                : detailFrameIndex

            HStack(spacing: 10) {
                Button {
                    if isDetailPlaying {
                        detailFrameIndex = live
                        isDetailPlaying = false
                        audio.pause()
                    } else {
                        // Rewind the origin so playback resumes from the scrubber.
                        detailStartedAt = Date().addingTimeInterval(-Double(detailFrameIndex) / fps)
                        isDetailPlaying = true
                        audio.resume(fromFrame: detailFrameIndex, fps: fps)
                    }
                } label: {
                    Image(systemName: isDetailPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 11))
                }
                .buttonStyle(.storyFlowHeaderIcon)
                .help(isDetailPlaying ? "Pause" : "Play")

                if audio.isAvailable {
                    Button {
                        audio.isMuted.toggle()
                        if audio.isMuted {
                            // The clock passes back to `Date`, so re-base it where
                            // the audio had reached — otherwise the picture jumps
                            // to wherever wall time happened to be.
                            detailStartedAt = Date().addingTimeInterval(-Double(live) / fps)
                            audio.stop()
                        } else if isDetailPlaying {
                            // Unmuting mid-playback hands the clock to the audio,
                            // so start it where the picture already is.
                            audio.resume(fromFrame: live, fps: fps)
                        }
                    } label: {
                        Image(systemName: audio.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.storyFlowHeaderIcon)
                    .help(audio.isMuted ? "Play this clip's sound" : "Mute")
                }

                Slider(
                    value: Binding(
                        get: { Double(live) },
                        set: {
                            isDetailPlaying = false
                            detailFrameIndex = Int($0.rounded())
                        }
                    ),
                    in: 0...Double(max(1, frameCount - 1)),
                    step: 1
                )
                .tint(DashboardDS.brass)

                Text("\(live + 1) / \(frameCount)")
                    .font(TanqueDS.Font.mono(10.5).monospacedDigit())
                    .foregroundStyle(DashboardDS.muted2)
            }
        }
    }

    /// Loads (or releases) the detail column's clip for the current selection.
    private func syncDetailClip() {
        guard let entry = browser.selectedEntry,
              let frameCount = browser.frameCount(for: entry),
              let url = browser.selectedProject?.url else {
            detailLoader.cancel()
            audio.unload()
            return
        }
        guard detailLoader.clipKey != entry.id else { return }
        detailFrameIndex = 0
        isDetailPlaying = true
        detailLoader.load(clipKey: entry.id,
                          frameRowids: browser.frameRowids(for: entry),
                          from: url)
        if let audioId = browser.audioId(for: entry) {
            audio.load(clipKey: entry.id,
                       audioId: audioId,
                       frameCount: frameCount,
                       fps: browser.framesPerSecond(for: entry) ?? 25,
                       from: url)
        } else {
            audio.unload()
        }
    }

    private func metadataRow(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            DashboardCardLabel(text: label)
            Text(value)
                .font(TanqueDS.Font.mono(11.5))
                .foregroundStyle(DashboardDS.text)
                .textSelection(.enabled)
        }
    }

    // MARK: - Actions

    /// The LoRAs a send installs: the entry's own, and none when it used none. Draw Things
    /// leaves an empty LoRA list out of a row entirely, so an empty list here means "made
    /// without LoRAs", never "not recorded". Keeping Generate's (as this used to) put a
    /// Krea LoRA on a Moss Image config that never had one.
    static func sentLoRAs(_ entry: DTGenerationEntry) -> [DrawThingsGenerationConfig.LoRAConfig] {
        entry.loras.map {
            DrawThingsGenerationConfig.LoRAConfig(file: $0.file, weight: Double($0.weight), mode: "all")
        }
    }

    private func sendToGenerate(_ entry: DTGenerationEntry) {
        let standIn = entry.thumbnail
        RecipeSession.shared.noteSend(from: "Project Browser", vm: vm) {
            if !entry.prompt.isEmpty         { vm.prompt         = entry.prompt }
            if !entry.negativePrompt.isEmpty { vm.negativePrompt = entry.negativePrompt }
            if entry.width  > 0             { vm.config.width   = entry.width }
            if entry.height > 0             { vm.config.height  = entry.height }
            if entry.steps  > 0             { vm.config.steps   = entry.steps }
            vm.config.guidanceScale = Double(entry.guidanceScale)
            let entrySeed = Int(entry.seed)
            if entrySeed < 0 {
                vm.randomizeSeed = true
                vm.config.seed = Int(UInt32.random(in: 0...UInt32.max))
            } else {
                vm.config.seed = entrySeed
            }
            if !entry.sampler.isEmpty       { vm.config.sampler  = entry.sampler }
            if !entry.seedMode.isEmpty      { vm.config.seedMode = entry.seedMode }
            if !entry.model.isEmpty         { vm.config.model    = entry.model }
            if entry.strength > 0           { vm.config.strength = Double(entry.strength) }
            if abs(entry.shift - 1.0) > 0.001 { vm.config.shift = Double(entry.shift) }
            vm.config.loras = Self.sentLoRAs(entry)
            // The image, deliberately resolved rather than taken from `entry`.
            //
            // Two things `entry.thumbnail` got wrong. For a clip it is always the COVER
            // frame, so scrubbing to frame 137 and pressing the button directly beneath
            // the scrubber silently handed Generate frame 0. And for everything it is the
            // HALF-size preview, so img2img started from a downscaled picture.
            //
            // Navigate immediately and fill the source in when it arrives: the metadata
            // above is already applied, and blocking the jump on a JPEG decode would make
            // the button feel broken.
            if let standIn { vm.sourceImage = standIn }   // instant stand-in
        }
        // The full image only replaces the stand-in it was meant for: after an Undo has
        // put the previous source back, a late arrival must not overwrite it.
        let rowid = browser.rowid(for: entry, frameIndex: detailFrameIndex)
        Task {
            if let full = await browser.fullImage(rowid: rowid),
               standIn == nil || vm.sourceImage === standIn {
                vm.sourceImage = full
            }
        }
        onNavigateToGenerate()
    }

    private func configJSON(for entry: DTGenerationEntry) -> String {
        var dict: [String: Any] = [
            "prompt": entry.prompt,
            "negativePrompt": entry.negativePrompt,
            "model": entry.model,
            "width": entry.width,
            "height": entry.height,
            "steps": entry.steps,
            "guidanceScale": entry.guidanceScale,
            "seed": entry.seed,
            "sampler": entry.sampler,
            "seedMode": entry.seedMode
        ]
        if entry.strength > 0 { dict["strength"] = entry.strength }
        if abs(entry.shift - 1.0) > 0.001 { dict["shift"] = entry.shift }
        if !entry.loras.isEmpty {
            dict["loras"] = entry.loras.map { ["file": $0.file, "weight": $0.weight] }
        }
        let data = try? JSONSerialization.data(withJSONObject: dict, options: .prettyPrinted)
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }
}
