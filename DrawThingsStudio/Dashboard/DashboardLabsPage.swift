import SwiftUI

// MARK: - Labs: pill-tabs over the real StoryFlow / Story Studio / Workflow
// Builder destinations (not a mocked preview — see design_handoff_layout_forks
// /README.md, Fork 4: only the shell around Labs changes for the spike).

struct DashboardLabsPage: View {
    let storyFlowVM: StoryFlowViewModel
    /// The app's real Generate session — the same instance the Focus Room shows.
    /// Story Studio's "Send to Generate" writes a scene's config, prompt and
    /// source image into this, so it has to be the live one.
    let generateVM: GenerateViewModel
    /// Switch the app to the Focus Room. Story Studio calls this immediately
    /// after populating `generateVM`.
    let onNavigateToGenerate: () -> Void
    /// Opens the Style Browser on a new set with this subject (Writing Desk).
    var onSendToStyleBrowser: (String) -> Void = { _ in }
    /// Owned by DashboardRootView: this page is rebuilt every time Labs is
    /// entered, and a running queue has to outlive that.
    let renderQueue: RenderQueueController
    let compareChoice: CompareChoice
    /// Opens the Compare board on these jobs' results.
    let onCompareJobs: ([RenderQueueJob]) -> Void
    /// Film Finish's image and settings, held above this page so they survive leaving it.
    let filmFinish: FilmFinishSession
    /// Held by DashboardRootView so Labs reopens on the tab it was left on —
    /// this page itself is rebuilt on every visit.
    @Binding var selectedTab: LabsTab
    /// Switches the app to another section (the Ledger's "Go to Style Browser").
    var onNavigate: (DashboardMode) -> Void = { _ in }
    /// Owned here rather than passed in, so the open project folder and any unsaved cast edits
    /// survive a switch to another Labs tab and back.
    @State private var castVM = StoryFlowCastViewModel()

    enum LabsTab: String, CaseIterable {
        case storyFlow = "StoryFlow"
        case castStaging = "Cast & Staging"
        case storyStudio = "Story Studio"
        case renderQueue = "Render Queue"
        case library = "Library"
        case writingDesk = "Writing Desk"
        case ledger = "Ledger"
        case filmFinish = "Film Finish"

        /// The tabs to offer. Writing Desk is built on `RealityView`, which
        /// needs macOS 15, so it is left out on macOS 14.
        static var available: [LabsTab] {
            if #available(macOS 15, *) { return allCases }
            return allCases.filter { $0 != .writingDesk }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Labs")
                    .font(TanqueDS.Font.monoSemiBold(18))
                    .foregroundStyle(DashboardDS.text)
                Text("Experimental workflows")
                    .font(TanqueDS.Font.mono(11.5))
                    .foregroundStyle(DashboardDS.muted)
            }
            .padding(.horizontal, 40)
            .padding(.top, 32)
            .padding(.bottom, 16)

            pillTabs
                .padding(.horizontal, 40)
                .padding(.bottom, 20)

            Group {
                switch selectedTab {
                case .storyFlow:
                    StoryFlowView(vm: storyFlowVM)
                case .castStaging:
                    StoryFlowCastPane(vm: castVM)
                case .storyStudio:
                    // Both handed down from DashboardRootView, which owns the
                    // real session and the mode switch.
                    //
                    // These used to be `GenerateViewModel()` and `{}` — a
                    // throwaway session and a no-op — from when Labs was a spike
                    // with no Generate destination to reach. The consequence was
                    // that **"Send to Generate" silently did nothing**: it wrote
                    // a scene's config, prompt and source image into a view model
                    // nothing was displaying, then called an empty closure. The
                    // button looked like it worked. See the sibling wiring on
                    // DTProjectBrowserView, which had it right all along.
                    StoryStudioView(generateVM: generateVM,
                                    onNavigateToGenerate: onNavigateToGenerate)
                case .renderQueue:
                    RenderQueueView(controller: renderQueue, compareChoice: compareChoice, onCompare: onCompareJobs)
                case .library:
                    LibraryView(generateVM: generateVM, onNavigateToGenerate: onNavigateToGenerate)
                case .writingDesk:
                    if #available(macOS 15, *) {
                        WritingDeskView(
                            onSendToGenerate: { prompt in
                                generateVM.prompt = prompt
                                onNavigateToGenerate()
                            },
                            onSendToStyleBrowser: onSendToStyleBrowser)
                    }
                case .ledger:
                    RenderLedgerView(onGoTo: goTo, onSendToGenerate: sendToGenerate)
                case .filmFinish:
                    FilmFinishLabView(session: filmFinish)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - Ledger actions

    /// Opens the surface a ledger row came from.
    private func goTo(_ surface: RenderSurface) {
        switch surface {
        case .generate, .inpaint: onNavigateToGenerate()
        case .renderQueue:        selectedTab = .renderQueue
        case .storyFlow:          selectedTab = .storyFlow
        case .storyStudio:        selectedTab = .storyStudio
        case .styleBrowser:       onNavigate(.styleBrowser)
        case .other:              break
        }
    }

    /// Same shape as the Style Browser's Send to Generate: the render's whole config,
    /// seed included, with randomize off so Generate reproduces it.
    private func sendToGenerate(_ row: LedgerRow) {
        let config = RenderLedger.config(for: row)
        generateVM.prompt = row.prompt
        generateVM.negativePrompt = row.negativePrompt
        generateVM.config = config
        generateVM.randomizeSeed = false
        onNavigateToGenerate()
    }

    private var pillTabs: some View {
        HStack(spacing: 2) {
            ForEach(LabsTab.available, id: \.self) { tab in
                let active = tab == selectedTab
                // Padding and fill live inside the label: applied to the Button
                // itself they sat outside its hit area, so only the text responded.
                Button { selectedTab = tab } label: {
                    Text(tab.rawValue)
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .background(active ? DashboardDS.brass : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .font(TanqueDS.Font.mono(11))
                .foregroundStyle(active ? DashboardDS.onBrass : DashboardDS.muted2)
            }
        }
        .padding(4)
        .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(DashboardDS.border, lineWidth: 1))
        .fixedSize()
    }
}
