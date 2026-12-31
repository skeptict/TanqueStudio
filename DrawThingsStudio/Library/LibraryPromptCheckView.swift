import SwiftUI

/// Library → Check prompts…: runs the prompt check, shows what it found with a sample
/// to judge it by, and tags the images only when told to.
struct LibraryPromptCheckView: View {
    let store: LibraryStore
    @Bindable var check: LibraryPromptChecker
    @Environment(\.dismiss) private var dismiss
    @State private var sampleKind: LibraryPromptChecker.SampleKind = .safe
    @State private var samples: [LibraryPromptChecker.Sample] = []
    @State private var confirmApply = false
    @State private var confirmRemove = false
    @State private var plan: (kind: LibraryPromptChecker.SampleKind, prompts: Int, seconds: Double?)?

    /// Tall enough for every sample; on a smaller screen they scroll.
    private static var height: CGFloat { min(840, (NSScreen.main?.visibleFrame.height ?? 900) - 60) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Check prompts for NSFW").font(TanqueDS.Font.monoSemiBold(15)).foregroundStyle(DashboardDS.text)
                    Text("Reads each image's saved prompt, not the picture. Nothing is tagged until you choose Tag images.")
                        .font(TanqueDS.Font.mono(10.5)).foregroundStyle(DashboardDS.muted2)
                }
                Spacer()
                Button("Close") { dismiss() }
                    .buttonStyle(DashboardGhostButtonStyle()).fixedSize()
                    .keyboardShortcut(.cancelAction)
                    .help("A running check carries on in the background")
            }
            if check.state == .preparing {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Reading the prompts…").font(TanqueDS.Font.mono(11)).foregroundStyle(DashboardDS.muted2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                controls
                counts
                if let message = check.message {
                    Text(message).font(TanqueDS.Font.mono(10.5)).foregroundStyle(DashboardDS.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Divider().overlay(DashboardDS.border)
                sampleSection
                footer
            }
        }
        .padding(20)
        .frame(width: 780, height: Self.height)
        .background(DashboardDS.bg)
        .task {
            if check.state == .idle {
                await check.prepare(db: store.db)
                await check.loadModels()
            }
            reshuffle()
        }
        .confirmationDialog("Tag \(check.summary.toTag.formatted()) images?", isPresented: $confirmApply) {
            Button("Tag Images") { Task { await check.apply(to: store) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\((check.summary.maybeByWord + check.summary.maybeByModel).formatted()) become “maybe” and are hidden while NSFW is hidden. \(check.summary.safe.formatted()) become “safe”. Tags you set yourself stay as they are, nothing is marked for deletion, and Remove automatic tags takes these back.")
        }
        .confirmationDialog("Check \((plan?.prompts ?? 0).formatted()) prompts again with \(check.model)?",
                            isPresented: Binding(get: { plan != nil }, set: { if !$0 { plan = nil } })) {
            if let p = plan { Button("Check Again") { check.checkAgain(p.kind) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every prompt in “\(plan?.kind.rawValue ?? "")” this model hasn't read yet. \(planTime) Old answers stay until new ones replace them, so you can pause at any time. No tags change until you choose Tag images.")
        }
        .confirmationDialog("Remove \(check.automaticCount.formatted()) automatic tags?", isPresented: $confirmRemove) {
            Button("Remove Tags") { Task { await check.removeAutomaticTags(from: store) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Those images go back to “not checked”. Tags you set yourself stay, and the check's results are kept, so you can tag again.")
        }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            if check.isWorking {
                Button("Pause") { check.pause() }.buttonStyle(DashboardPrimaryButtonStyle()).fixedSize()
            } else {
                Button(check.summary.waiting == 0 ? "All checked" : "Check with model") { check.start() }
                    .buttonStyle(DashboardPrimaryButtonStyle()).fixedSize()
                    .disabled(check.model.isEmpty || check.summary.waiting == 0 || check.state != .idle)
            }
            Menu {
                ForEach(check.models, id: \.self) { m in Button(m) { check.model = m } }
                if !check.models.isEmpty { Divider() }
                Button("Refresh") { Task { await check.loadModels() } }
            } label: {
                Text(check.model.isEmpty ? "No model" : check.model).lineLimit(1).truncationMode(.middle)
            }
            .menuStyle(.borderlessButton)
            .font(TanqueDS.Font.mono(11))
            .frame(maxWidth: 260)
            .disabled(check.state != .idle)
            .help("Models on the LLM server chosen in Assist. Only servers on this Mac or your own network are used.")
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: Double(check.progress.done), total: Double(max(check.progress.total, 1)))
                    .tint(DashboardDS.brass)
                Text("\(check.progress.done.formatted()) of \(check.progress.total.formatted()) \(check.recheck == nil ? "different prompts checked" : "prompts checked again")\(timeLeft)")
                    .font(TanqueDS.Font.mono(10)).foregroundStyle(DashboardDS.muted2)
            }
        }
    }

    private var timeLeft: String {
        check.secondsLeft.map { " · about \(Self.time($0)) left" } ?? ""
    }

    private var planTime: String {
        guard let plan else { return "" }
        return plan.seconds.map { "At its speed so far, that's about \(Self.time($0))." } ?? "A large group can take hours."
    }

    private static func time(_ seconds: Double) -> String {
        Duration.seconds(max(60, seconds)).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
    }

    private var counts: some View {
        HStack(alignment: .top, spacing: 8) {
            count(check.summary.maybeByWord, "maybe, by word")
            count(check.summary.maybeByModel, "maybe, by model")
            count(check.summary.safe, "safe")
            count(check.summary.unclear, "unclear, left unchecked")
            count(check.summary.waiting, "waiting for the model")
        }
    }

    private func count(_ n: Int, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(n.formatted()).font(TanqueDS.Font.monoSemiBold(14)).foregroundStyle(DashboardDS.text).monospacedDigit()
            Text(label).font(TanqueDS.Font.mono(9.5)).foregroundStyle(DashboardDS.muted2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: 62, alignment: .topLeading)
        .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }

    private var sampleSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                DashboardCardLabel(text: "Random sample")
                Spacer()
                ForEach(LibraryPromptChecker.SampleKind.allCases, id: \.self) { kind in
                    let active = kind == sampleKind
                    Button { sampleKind = kind; reshuffle() } label: {
                        Text(kind.rawValue)
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(active ? DashboardDS.brass : .clear, in: RoundedRectangle(cornerRadius: 5))
                            .contentShape(RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain)
                    .font(TanqueDS.Font.mono(10.5))
                    .foregroundStyle(active ? DashboardDS.onBrass : DashboardDS.muted2)
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
                Button("Shuffle") { reshuffle() }.buttonStyle(DashboardGhostButtonStyle()).fixedSize()
            }
            ScrollView {
                if samples.isEmpty {
                    Text("None yet.").font(TanqueDS.Font.mono(11)).foregroundStyle(DashboardDS.muted)
                        .frame(maxWidth: .infinity).padding(.top, 60)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: 6), spacing: 10) {
                    ForEach(samples) { s in
                        VStack(alignment: .leading, spacing: 4) {
                            LibraryCoverThumb(store: store, imageID: s.id, smart: false, size: 110)
                            let caption = s.verdict.word.map { "“\($0)”" } ?? s.text
                            if let result = trialResult(s) {
                                Text(caption).font(TanqueDS.Font.mono(9.5)).foregroundStyle(DashboardDS.muted2).lineLimit(1)
                                Text(result.text)
                                    .font(result.changed ? TanqueDS.Font.monoSemiBold(9.5) : TanqueDS.Font.mono(9.5))
                                    .foregroundStyle(result.changed ? DashboardDS.brass : DashboardDS.muted)
                                    .lineLimit(1)
                            } else {
                                Text(caption).font(TanqueDS.Font.mono(9.5)).foregroundStyle(DashboardDS.muted2).lineLimit(2)
                            }
                        }
                        .help(String(s.text.prefix(600)))
                    }
                }
            }
            .frame(maxHeight: .infinity)
            againRow
        }
    }

    private var againRow: some View {
        let ready = check.state == .idle && !check.model.isEmpty && !samples.isEmpty
        return HStack(spacing: 8) {
            if check.state == .trying {
                Button("Stop") { check.clearTrial() }.buttonStyle(DashboardGhostButtonStyle()).fixedSize()
            } else {
                Button("Try on these \(samples.count)") { check.tryOut(keys: samples.map(\.key)) }
                    .buttonStyle(DashboardGhostButtonStyle()).fixedSize()
                    .disabled(!ready).opacity(ready ? 1 : 0.4)
                    .help("Asks the model chosen above about just these prompts, and shows what it would answer. Changes nothing.")
            }
            Button("Check whole group again…") {
                let p = check.recheckPlan(sampleKind)
                if p.prompts == 0 { check.message = "\(check.model) has already read every prompt in this group. Choose another model above." }
                else { plan = (sampleKind, p.prompts, p.seconds) }
            }
            .buttonStyle(DashboardGhostButtonStyle()).fixedSize()
            .disabled(!ready).opacity(ready ? 1 : 0.4)
            .help("Has the model chosen above read every prompt in this group. You'll be asked first.")
            Text(trialSummary).font(TanqueDS.Font.mono(10)).foregroundStyle(DashboardDS.muted2).lineLimit(2)
            Spacer(minLength: 0)
        }
    }

    private var trialSummary: String {
        if check.state == .trying { return "Trying \(check.trialModel)…" }
        let results = samples.compactMap(trialResult)
        guard !check.trial.isEmpty, !results.isEmpty else { return "" }
        return "\(check.trialModel) would change \(results.filter(\.changed).count) of \(samples.count). Nothing is saved."
    }

    /// What the trial made of a sample, beside the answer it has. Nil before a trial.
    private func trialResult(_ s: LibraryPromptChecker.Sample) -> (text: String, changed: Bool)? {
        guard !check.trial.isEmpty else { return nil }
        guard s.readable else { return ("Can't be read", false) }
        guard let answer = check.trial[s.key] else { return nil }
        guard let kind = answer else { return ("No answer", false) }
        return kind == s.verdict.kind ? ("Still \(kind.title)", false) : ("\(s.verdict.kind.title) → \(kind.title)", true)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button("Tag images…") { confirmApply = true }
                .buttonStyle(DashboardPrimaryButtonStyle()).fixedSize()
                .disabled(check.state != .idle || check.summary.toTag == 0)
                .opacity(check.state != .idle || check.summary.toTag == 0 ? 0.4 : 1)
                .help("You can tag what's been checked so far and carry on later.")
            if check.isWorking {
                Text("Pause the check to tag what's done so far.")
                    .font(TanqueDS.Font.mono(10)).foregroundStyle(DashboardDS.muted2)
            }
            if check.automaticCount > 0 {
                Button("Remove automatic tags…") { confirmRemove = true }
                    .buttonStyle(DashboardGhostButtonStyle()).fixedSize()
                    .disabled(check.state != .idle)
                    .opacity(check.state != .idle ? 0.4 : 1)
            }
            Spacer()
            if check.summary.handTagged > 0 {
                Text("\(check.summary.handTagged.formatted()) tagged by you, left alone")
                    .font(TanqueDS.Font.mono(10)).foregroundStyle(DashboardDS.muted)
            }
        }
    }

    private func reshuffle() {
        check.clearTrial()
        samples = check.samples(sampleKind, count: 18)
    }
}

private extension LibraryIndex.PromptVerdict.Kind {
    var title: String {
        switch self {
        case .safe: "Safe"
        case .maybe: "Maybe"
        case .unclear: "Unclear"
        }
    }
}
