import SwiftUI
import SwiftData

// MARK: - Navigation

enum DashboardMode: Hashable {
    case dashboard, focus, projects, styleBrowser, palettes, labs, settings
}

// MARK: - Toast (mirrors CommandDeckToast — this fork doesn't share code with
// that one on purpose, see DashboardDS.swift)

struct DashboardToast: Identifiable {
    let id = UUID()
    let title: String
    let subtitle: String
}

struct DashboardToastView: View {
    let toast: DashboardToast
    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 6)
                .fill(LinearGradient(colors: [DashboardDS.brass, Color(hex: "#cbb98f")],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(toast.title).font(TanqueDS.Font.mono(12)).foregroundStyle(DashboardDS.text)
                if !toast.subtitle.isEmpty {
                    Text(toast.subtitle).font(TanqueDS.Font.mono(10)).foregroundStyle(DashboardDS.muted)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(DashboardDS.border2, lineWidth: 1))
        .shadow(color: .black.opacity(0.12), radius: 16, y: 6)
    }
}

// MARK: - Root shell
//
// Replaces ContentView's sidebar + NavigationSplitView entirely (as of
// v0.9.25) — a real home screen (Dashboard) instead of always landing on
// Generate, and a full-bleed Focus Room instead of four stacked panels. See
// design_handoff_dashboard_final/README.md.

struct DashboardRootView: View {
    /// The one Generate session that persists its config between launches.
    @State private var generateVM = GenerateViewModel(configStore: .standard)
    @State private var storyFlowVM = StoryFlowViewModel()
    /// Here rather than in its own section, which `.id(mode)` rebuilds on every
    /// visit: a running style batch keeps going, and stays controllable, after leaving.
    @State private var styleBrowser = StyleBrowserController()
    /// Here so the Palette Browser's filters and selection survive leaving it.
    @State private var paletteBrowser = PaletteBrowserController()
    /// Here for the same reason: an Assist run keeps going after leaving Generate.
    @State private var assist = AssistController()
    @State private var renderQueue = RenderQueueController()
    /// Held here, like the Palettes and Render Queue controllers, so Film Finish keeps its
    /// image and settings when you switch Labs tabs or leave Labs.
    @State private var filmFinish = FilmFinishSession()
    @State private var labsTab: DashboardLabsPage.LabsTab = .storyFlow
    // Deliberately nil until .task below: DTProjectBrowserViewModel's init()
    // synchronously enumerates + stats every bookmarked project folder
    // (DTProjectBrowserViewModel.swift's restoreBookmarks() -> reloadAllProjects()).
    // Constructing it eagerly as a plain @State default blocks the very first
    // view body evaluation — i.e. before the window exists — and if a
    // bookmarked folder lives on a slow/external volume (or macOS pops a
    // security-scoped-resource consent dialog), the app hangs with no
    // window ever appearing and nothing in Console to explain why. Deferred
    // construction means the window shows first; the Projects mini-list
    // just populates a beat later.
    @State private var dtProjectsVM: DTProjectBrowserViewModel?
    @State private var mode: DashboardMode = .dashboard
    @State private var transitionDirection: ScreenTransitionDirection = .forward
    @State private var toast: DashboardToast?
    @State private var showWelcome = !AppSettings.shared.welcomeSeen
    /// The open ⌘K bar, or nil. Its commands are a snapshot taken on open.
    @State private var commandBar: CommandBarSession?
    /// The Compare board, while it's open. Closing it ends the comparison.
    @State private var compare: CompareSession?
    /// What's ⌘-clicked for Compare on the current screen.
    @State private var compareChoice = CompareChoice()
    /// Ids of recently run commands, newest first. This session only.
    @State private var commandRecents: [String] = []
    @State private var commandBarFocus = CommandBarFocusReturn()
    /// A DT project the ⌘K bar asked the Project Browser to open on arrival.
    @State private var pendingDTProjectURL: URL?
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        VStack(spacing: 0) {
            DashboardTopBar(mode: mode, crumb: breadcrumb, isConnected: generateVM.lastConnectionSucceeded,
                            isChecking: generateVM.isLoadingAssets,
                            activity: navActivity, onNavigate: { navigate(to: $0) },
                            onToggleCommandBar: toggleCommandBar,
                            onOpenLedger: {
                                labsTab = .ledger
                                navigate(to: .labs)
                            })
                // Only the screen below animates. The breadcrumb changes width with
                // the mode, and under the screen's animation the nav labels slid
                // sideways to follow it — which read as the transition itself.
                .transaction { $0.animation = nil }
            ZStack {
                DashboardDS.bg.ignoresSafeArea()
                content
                    .id(mode)
                    .transition(transitionStyle.transition(for: transitionDirection))
                    // Later screens sit above earlier ones, so the screen that moves is
                    // always the one on top — entering going forward, leaving going back.
                    // +1 keeps every screen above the background: at an equal zIndex a
                    // departing Dashboard was drawn behind it and vanished instantly.
                    .zIndex(Double(ScreenTransitionStyle.order(of: mode) + 1))
            }
        }
        .background(DashboardDS.bg)
        // DashboardDS is a hardcoded light "paper" palette (bg #f0ebe0, text
        // #1a140c) and Info.plist pins no appearance, so the app follows the
        // system. Under macOS Dark Mode every control that uses a semantic
        // colour — the model search field, .menu Pickers, any unstyled Text —
        // resolves to near-white and lands on that cream background: measured
        // 1.19:1 contrast against DashboardDS.bg and 1.50:1 for control text on
        // surf2, versus 17.66:1 and 14.00:1 in Light. WCAG's floor for body
        // text is 4.5:1, so those controls are genuinely unreadable, which is
        // what a beta tester reported on 0.9.28.
        //
        // HelpWindow, WelcomeSheet and GenerateRightPanel pin .dark for their own
        // theme. SettingsView and DTProjectBrowserView used to, and are both on
        // the paper palette now, so no screen in `content` flips scheme mid-
        // transition. The alternative — making DashboardDS appearance-aware — is
        // a real design project, not a fix.
        .preferredColorScheme(.light)
        .overlay(alignment: .bottomTrailing) {
            if let toast {
                DashboardToastView(toast: toast)
                    .padding(24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.25), value: toast?.id)
        .overlay {
            if let session = commandBar {
                CommandBarView(commands: session.commands,
                               context: session.context,
                               recents: commandRecents,
                               fallback: librarySearchCommand,
                               onRun: runCommand,
                               onClose: { closeCommandBar(restoreFocus: true) })
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.14), value: commandBar?.id)
        .overlay {
            if let session = compare {
                CompareBoardView(session: session,
                                 onClose: { compare = nil },
                                 onSend: { sendFromCompare($0, more: false) },
                                 onMore: { sendFromCompare($0, more: true) })
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.14), value: compare?.id)
        .sheet(isPresented: $generateVM.showConfigPicker) {
            ConfigPickerSheet(vm: generateVM)
        }
        // Mirrors ContentView's first-run welcome flow (WelcomeSheet, shown
        // once via AppSettings.welcomeSeen) and Help menu's reopen command —
        // ContentView is gone, this is the only place either still works.
        .sheet(isPresented: $showWelcome) {
            WelcomeSheet(onOpenSettings: { navigate(to: .settings) })
        }
        .onReceive(NotificationCenter.default.publisher(for: .tanqueShowWelcome)) { _ in
            showWelcome = true
        }
        .onAppear {
            generateVM.loadAssets()
            if dtProjectsVM == nil { dtProjectsVM = DTProjectBrowserViewModel() }
        }
        // Recipe loads and Send to Generate go on this window's undo list (Edit ▸ Undo).
        .onAppear { RecipeSession.shared.undoManager = undoManager }
        .onChange(of: undoManager) { _, manager in RecipeSession.shared.undoManager = manager }
        // A choice belongs to the screen it was made on.
        .onChange(of: mode) { _, _ in compareChoice.clear() }
        .onChange(of: labsTab) { _, _ in compareChoice.clear() }
        .onChange(of: generateVM.isGenerating) { was, isNow in
            guard was, !isNow else { return }
            guard generateVM.errorMessage == nil, generateVM.lastRunDelivered else { return }
            showGeneratedToast()
        }
        .onChange(of: generateVM.transientWarning) { _, warning in
            if let warning {
                toast = DashboardToast(title: warning, subtitle: "")
                generateVM.transientWarning = nil
                Task {
                    try? await Task.sleep(for: .seconds(3.2))
                    withAnimation { toast = nil }
                }
            }
        }
        // Mirrors GenerateView's listener — without this, changing the DT
        // address in Settings and testing it there never refreshes this
        // fork's models list; only a relaunch would pick it up.
        .onReceive(NotificationCenter.default.publisher(for: .tanqueDTConnectionVerified)) { _ in
            if generateVM.models.isEmpty { generateVM.loadAssets() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .tanqueDTServerChanged)) { _ in
            generateVM.serverDidChange()
        }
        // Extract Palette, from any image view: off to Palettes, which opens the sheet.
        .onReceive(NotificationCenter.default.publisher(for: .tanqueExtractPalette)) { note in
            guard let image = note.object as? NSImage else { return }
            paletteBrowser.pendingExtraction = PaletteExtraction(image: image)
            navigate(to: .palettes)
        }
        // "Settings…" in Assist's and Talk's can't-reach-the-LLM errors. Its listener
        // lived in ContentView and went with it (fadc537), leaving both links dead.
        .onReceive(NotificationCenter.default.publisher(for: .tanqueNavigateToSettings)) { _ in
            navigate(to: .settings)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch mode {
        case .dashboard:
            DashboardHomeView(
                vm: generateVM,
                dtProjectsVM: dtProjectsVM,
                onEnterFocus: { navigate(to: .focus) },
                onSelectImage: { image in
                    selectGalleryImage(image)
                    navigate(to: .focus)
                },
                onNavigate: { navigate(to: $0) },
                onOpenLabsTab: { tab in
                    labsTab = tab
                    navigate(to: .labs)
                }
            )
        case .focus:
            FocusRoomView(vm: generateVM, assist: assist, modelContext: modelContext, onSelectImage: selectGalleryImage,
                          compareChoice: compareChoice, onCompare: compareChosen)
        case .projects:
            DTProjectBrowserView(vm: generateVM, onNavigateToGenerate: { navigate(to: .focus) },
                                 pendingProjectURL: $pendingDTProjectURL)
        case .styleBrowser:
            StyleBrowserView(controller: styleBrowser,
                             generateVM: generateVM,
                             onNavigateToGenerate: { navigate(to: .focus) },
                             compareChoice: compareChoice, onCompare: compareStyles)
        case .palettes:
            PaletteBrowserView(controller: paletteBrowser,
                               generateVM: generateVM,
                               onNavigateToGenerate: { navigate(to: .focus) })
        case .labs:
            DashboardLabsPage(storyFlowVM: storyFlowVM,
                              generateVM: generateVM,
                              onNavigateToGenerate: { navigate(to: .focus) },
                              onSendToStyleBrowser: { subject in
                                  styleBrowser.pendingSubject = subject
                                  navigate(to: .styleBrowser)
                              },
                              renderQueue: renderQueue,
                              compareChoice: compareChoice,
                              onCompareJobs: compareJobs,
                              filmFinish: filmFinish,
                              selectedTab: $labsTab,
                              onNavigate: { navigate(to: $0) })
        case .settings:
            SettingsView()
        }
    }

    /// Work still running in a section, for the top bar's dot. Shown only while
    /// you're somewhere else — on the section itself its own UI says so.
    private var navActivity: [DashboardMode: String] {
        var activity: [DashboardMode: String] = [:]
        if assist.isProcessing { activity[.focus] = "Assist is running" }
        if styleBrowser.isRunning { activity[.styleBrowser] = "Style Browser is rendering" }
        else if styleBrowser.isPaused { activity[.styleBrowser] = "Style Browser batch is paused" }
        return activity
    }

    private var transitionStyle: ScreenTransitionStyle {
        AppSettings.shared.screenTransition.resolved(reduceMotion: reduceMotion)
    }

    /// The only place `mode` changes.
    private func navigate(to target: DashboardMode) {
        guard target != mode else { return }
        guard let animation = transitionStyle.animation else {
            mode = target
            return
        }
        transitionDirection = ScreenTransitionStyle.direction(from: mode, to: target)
        withAnimation(animation) { mode = target }
    }

    private var breadcrumb: [DashboardCrumb] {
        var crumbs = [DashboardCrumb(id: .dashboard, label: "Dashboard")]
        switch mode {
        case .dashboard: break
        case .focus: crumbs.append(.init(id: .focus, label: "Focus Room"))
        case .projects: crumbs.append(.init(id: .projects, label: "Projects"))
        case .styleBrowser: crumbs.append(.init(id: .styleBrowser, label: "Style Browser"))
        case .palettes: crumbs.append(.init(id: .palettes, label: "Palettes"))
        case .labs: crumbs.append(.init(id: .labs, label: "Labs"))
        case .settings: crumbs.append(.init(id: .settings, label: "Settings"))
        }
        return crumbs
    }

    // Mirrors GalleryStripView's private selectImage(_:) — same security-scoped
    // bookmark fallback path. Shared by the Dashboard's Recent Generations strip
    // and the Focus Room filmstrip, both of which need to load a real TSImage
    // onto the canvas.
    private func selectGalleryImage(_ tsImage: TSImage) {
        generateVM.selectedGalleryID = tsImage.id
        let url = URL(fileURLWithPath: tsImage.filePath)
        guard FileManager.default.fileExists(atPath: tsImage.filePath) else {
            generateVM.errorMessage = "Image file not found at: \(tsImage.filePath)"
            return
        }
        func applyLoadedImage(_ image: NSImage) {
            generateVM.generatedImage = image
            generateVM.currentImageSource = tsImage.source
            if let json = tsImage.configJSON, let meta = ImageStorageManager.decodeConfigJSON(json) {
                generateVM.currentMetadata = meta
            } else if tsImage.source == .imported {
                generateVM.currentMetadata = PNGMetadataParser.parse(url: url)
            } else {
                generateVM.currentMetadata = nil
            }
            generateVM.errorMessage = nil
        }
        if let data = try? ImageFolderAccess.readData(at: url), let image = NSImage(data: data) {
            applyLoadedImage(image)
            return
        }
        if ImageFolderAccess.reauthorizeFolder(containing: url),
           let data = try? ImageFolderAccess.readData(at: url), let image = NSImage(data: data) {
            applyLoadedImage(image)
            return
        }
        generateVM.errorMessage = "Could not load image at: \(tsImage.filePath)"
    }

    // MARK: - Compare board

    private func openCompare(_ items: [CompareItem], from source: CompareChoice.Source) {
        guard items.count >= 2 else {
            showCommandToast("Nothing to compare", "Fewer than two of those images are still there")
            return
        }
        compareChoice.clear()
        compare = CompareSession(items: Array(items.prefix(CompareSession.maxImages)), source: source.rawValue)
    }

    private func compareJobs(_ jobs: [RenderQueueJob]) {
        openCompare(CompareSources.queue(jobs, in: modelContext), from: .renderQueue)
    }

    private func compareStyles(_ keys: [String]) {
        guard let set = styleBrowser.selectedSet else { return }
        openCompare(CompareSources.styles(keys, in: set, controller: styleBrowser), from: .styleBrowser)
    }

    /// Whatever is chosen on this screen: ⌘K's Compare, and the filmstrip's button.
    private func compareChosen() {
        let ids = compareChoice.ids
        switch compareChoice.source {
        case .filmstrip:
            openCompare(CompareSources.gallery(ids, in: modelContext), from: .filmstrip)
        case .renderQueue:
            let jobs = (try? modelContext.fetch(FetchDescriptor<RenderQueueJob>())) ?? []
            let byID = Dictionary(jobs.map { ($0.id.uuidString, $0) }, uniquingKeysWith: { a, _ in a })
            compareJobs(ids.compactMap { byID[$0] })
        case .styleBrowser:
            compareStyles(ids)
        }
    }

    /// Send to Generate, or More like this: the image's settings through the recipe's send,
    /// with its toast and Undo. More like this rolls a new seed and asks for 4 renders; it
    /// never starts one.
    private func sendFromCompare(_ item: CompareItem, more: Bool) {
        RecipeSession.shared.noteSend(from: "Compare", vm: generateVM) {
            var state = item.sendState(current: RecipeSession.state(of: generateVM))
            if more {
                state.randomizeSeed = true
                state.config.batchCount = 4
            }
            RecipeSession.shared.apply(state, to: generateVM)
            generateVM.prompt = item.metadata?.prompt ?? item.prompt
            if let negative = item.metadata?.negativePrompt { generateVM.negativePrompt = negative }
        }
        compare = nil
        navigate(to: .focus)
    }

    // MARK: - Command bar

    private func toggleCommandBar() {
        // The Compare board covers the screen the commands act on; Esc closes it first.
        guard compare == nil else { return }
        if commandBar != nil {
            closeCommandBar(restoreFocus: true)
            return
        }
        commandBarFocus.save()
        commandBar = CommandBarSession(
            commands: makeCommands(),
            context: CommandContext(mode: mode, hasCanvasImage: generateVM.generatedImage != nil))
    }

    private func closeCommandBar(restoreFocus: Bool) {
        commandBar = nil
        if restoreFocus { commandBarFocus.restore() } else { commandBarFocus.discard() }
    }

    private func runCommand(_ command: StudioCommand) {
        commandRecents = CommandRanker.recording(command.id, in: commandRecents)
        let before = mode
        command.perform()
        // Focus goes back where it was, unless the command took you somewhere else.
        closeCommandBar(restoreFocus: mode == before && compare == nil)
    }

    private func showCommandToast(_ title: String, _ subtitle: String = "") {
        toast = DashboardToast(title: title, subtitle: subtitle)
        Task {
            try? await Task.sleep(for: .seconds(3.2))
            withAnimation { toast = nil }
        }
    }

    private func makeCommands() -> [StudioCommand] {
        var list: [StudioCommand] = []
        let settings = AppSettings.shared

        // Sections
        let sections: [(DashboardMode, String, String, [String])] = [
            (.dashboard, "Dashboard", "house", ["home", "go to"]),
            (.focus, "Generate", "wand.and.stars", ["focus room", "canvas", "go to"]),
            (.projects, "Project Browser", "folder", ["dt projects", "draw things", "go to"]),
            (.styleBrowser, "Style Browser", "square.grid.3x3", ["styles", "go to"]),
            (.palettes, "Palettes", "paintpalette", ["colours", "colors", "swatches", "go to"]),
            (.labs, "Labs", "flask", ["go to"]),
            (.settings, "Settings", "gearshape", ["preferences", "go to"]),
        ]
        for (target, title, symbol, keywords) in sections {
            list.append(StudioCommand(id: "nav.\(title)", title: title, group: .navigate,
                                      keywords: keywords, symbol: symbol, isChecked: mode == target,
                                      perform: { navigate(to: target) }))
        }

        // Lettering is four clicks deep in Story Studio; this goes straight there.
        let letter = LetterShortcut.shared.target(in: modelContext)
        list.append(StudioCommand(id: "story.letter",
                                  title: letter?.isLastShown == true ? "Letter This Page" : "Letter a Page",
                                  subtitle: letter?.label ?? "Story Studio", group: .labs,
                                  keywords: ["lettering", "balloon", "speech", "bubble", "caption", "text",
                                             "comic", "story studio", "this page"],
                                  symbol: "character.bubble",
                                  perform: { openLettering(letter) }))

        // Labs tabs
        for tab in DashboardLabsPage.LabsTab.available {
            list.append(StudioCommand(id: "labs.\(tab.rawValue)", title: tab.rawValue, subtitle: "Labs",
                                      group: .labs, keywords: ["labs", "go to"], symbol: "flask",
                                      isChecked: mode == .labs && labsTab == tab,
                                      perform: {
                                          labsTab = tab
                                          navigate(to: .labs)
                                      }))
        }

        // Draw Things server presets
        let activeServer = settings.activeDTServerPreset
        for preset in settings.dtServerPresets {
            list.append(StudioCommand(id: "dt.\(preset.id)", title: preset.name, subtitle: preset.address,
                                      group: .server, keywords: ["draw things", "dt", "dt+", "server", "switch"],
                                      symbol: "server.rack", isChecked: preset.id == activeServer?.id,
                                      perform: {
                                          settings.applyDTServerPreset(preset)
                                          showCommandToast("Switched to \(preset.name)", preset.address)
                                      }))
        }
        list.append(StudioCommand(id: "dt.edit", title: "Edit Server Presets…", group: .server,
                                  keywords: ["draw things", "dt", "server"], symbol: "slider.horizontal.3",
                                  perform: { navigate(to: .settings) }))

        // LLM presets
        let activeLLM = settings.activeLLMPreset
        for preset in settings.llmPresets {
            let model = preset.modelName.isEmpty ? "" : " · \(preset.modelName)"
            list.append(StudioCommand(id: "llm.\(preset.id)", title: preset.name,
                                      subtitle: preset.provider.displayName + model,
                                      group: .llm, keywords: ["llm", "assist", "model", "switch", preset.provider.displayName],
                                      symbol: "text.bubble", isChecked: preset.id == activeLLM?.id,
                                      perform: {
                                          settings.applyLLMPreset(preset)
                                          showCommandToast("Switched to \(preset.name)", "LLM preset")
                                      }))
        }

        // What's chosen for Compare on this screen
        if compareChoice.canCompare {
            list.append(StudioCommand(id: "compare.selected",
                                      title: "Compare \(compareChoice.ids.count) Selected Images",
                                      subtitle: "side by side", group: .generate,
                                      keywords: ["compare", "side by side", "a/b", "board"],
                                      symbol: "rectangle.split.2x1", perform: compareChosen))
        }

        // Generate / Cancel
        if generateVM.isGenerating {
            list.append(StudioCommand(id: "gen.cancel", title: "Cancel Generation", group: .generate,
                                      keywords: ["stop", "abort", "render"], symbol: "stop.circle",
                                      perform: { generateVM.cancelGeneration() }))
        } else {
            list.append(StudioCommand(id: "gen.run", title: "Generate Image", group: .generate,
                                      keywords: ["render", "run", "draw things"], symbol: "sparkles",
                                      perform: {
                                          navigate(to: .focus)
                                          generateVM.generate(in: modelContext)
                                      }))
        }

        // Assist operations: open Generate's Assist section on that operation.
        // Nothing is sent to the LLM until Run is pressed there.
        assist.loadOperationsIfNeeded()
        for op in assist.operations {
            list.append(StudioCommand(id: "assist.\(op.id)", title: "Assist: \(op.name)",
                                      group: .assist, keywords: ["assist", "llm", "operation"],
                                      symbol: "sparkle",
                                      perform: {
                                          navigate(to: .focus)
                                          assist.selectedOperationID = op.id
                                          assist.fillInput(metadataPrompt: generateVM.currentMetadata?.prompt,
                                                           prompt: generateVM.prompt)
                                          assist.revealRequested = true
                                      }))
        }

        // The image on Generate's canvas.
        if let image = generateVM.generatedImage {
            list.append(StudioCommand(id: "img.source", title: "Use as img2img Source", group: .image,
                                      keywords: ["image", "send", "source"], symbol: "photo.on.rectangle.angled",
                                      perform: {
                                          generateVM.sourceImage = image
                                          showCommandToast("Set as img2img source")
                                      }))
            list.append(StudioCommand(id: "img.moodboard", title: "Add to Moodboard", group: .image,
                                      keywords: ["image", "reference"], symbol: "rectangle.stack.badge.plus",
                                      perform: {
                                          generateVM.addToMoodboard(image)
                                          showCommandToast("Added to moodboard",
                                                           "\(generateVM.moodboardEntries.count) on the board")
                                      }))
            list.append(StudioCommand(id: "img.palette", title: "Extract Palette", group: .image,
                                      keywords: ["image", "colours", "colors", "swatches"], symbol: "paintpalette",
                                      perform: {
                                          NotificationCenter.default.post(name: .tanqueExtractPalette, object: image)
                                      }))
        }
        // The panel's config, so it doesn't need an image on the canvas.
        list.append(StudioCommand(id: "gen.copyConfig", title: "Copy Config for Draw Things", group: .generate,
                                  keywords: ["clipboard", "dt", "settings", "json"], symbol: "doc.on.clipboard",
                                  perform: {
                                      let result = DTConfigClipboard.copyPanelConfig(generateVM.config)
                                      showCommandToast(result.message, result == .failed ? "" : "Paste into Draw Things")
                                  }))
        if generateVM.generatedImage != nil, let meta = generateVM.currentMetadata,
           !generateVM.configDivergenceFromDisplayedImage.isEmpty {
            list.append(StudioCommand(id: "img.copyImageConfig", title: "Copy Image's Config for Draw Things",
                                      subtitle: "differs from the panel", group: .image,
                                      keywords: ["clipboard", "dt", "settings", "json"], symbol: "doc.on.clipboard",
                                      perform: {
                                          let result = DTConfigClipboard.copyImageConfig(from: meta,
                                                                                         keepingCanvasFrom: generateVM.config)
                                          showCommandToast(result.message)
                                      }))
        }

        // Draw Things projects, from the same bookmarked folders the Project Browser reads.
        for project in dtProjectsVM?.projects ?? [] {
            list.append(StudioCommand(id: "project.\(project.url.path)", title: project.name,
                                      subtitle: project.folderName, group: .projects,
                                      keywords: ["project", "dt", "draw things", "open"], symbol: "folder",
                                      perform: {
                                          pendingDTProjectURL = project.url
                                          navigate(to: .projects)
                                      }))
        }

        return list
    }

    private func openLettering(_ target: LetterShortcut.Target?) {
        LetterShortcut.shared.request = target
        labsTab = .storyStudio
        navigate(to: .labs)
        if target == nil {
            showCommandToast("No story to letter yet", "Add a project and a chapter first")
        } else if target?.pageID == nil {
            showCommandToast("No pages yet", "Add Page… starts one, then choose Letter")
        }
    }

    /// The last row when nothing matches: search the Library for the typed text.
    private func librarySearchCommand(_ text: String) -> StudioCommand? {
        StudioCommand(id: "library.search", title: "Search Library for \u{2018}\(text)\u{2019}",
                      group: .library, symbol: "magnifyingglass",
                      perform: {
                          LibraryStore.shared.query.text = text
                          labsTab = .library
                          navigate(to: .labs)
                      })
    }

    private func showGeneratedToast() {
        let modelName = URL(fileURLWithPath: generateVM.config.model)
            .deletingPathExtension().lastPathComponent
        toast = DashboardToast(
            title: "Generated",
            subtitle: "\(generateVM.config.width)\u{00D7}\(generateVM.config.height) \u{00B7} \(modelName)"
        )
        Task {
            try? await Task.sleep(for: .seconds(3.2))
            withAnimation { toast = nil }
        }
    }
}
