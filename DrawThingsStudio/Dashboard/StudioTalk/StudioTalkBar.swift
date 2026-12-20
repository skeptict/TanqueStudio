//
//  StudioTalkBar.swift
//  Tanque Studio
//
//  "Talk to the studio": a slim field over the Focus Room canvas. Say a change in plain
//  words, see exactly which settings it would change, then Render, Apply without
//  rendering, or Cancel. Nothing is applied or rendered until one of those is pressed.
//
//  Apply goes through the recipe drawer's own Replace, so it gets the same toast, Undo
//  and Edit ▸ Undo as any other load. The card's rows are worked out against Generate as
//  it is when you press, so what it lists is what lands.
//

import SwiftUI
import SwiftData

struct StudioTalkBar: View {
    @Bindable var vm: GenerateViewModel
    let modelContext: ModelContext
    let onClose: () -> Void

    @State private var talk = TalkController.shared
    @State private var marks = TalkMarks.shared
    @State private var text = ""
    @FocusState private var fieldFocused: Bool

    /// The quick asks: what the chip says, and what it sends.
    static let chips: [(label: String, ask: String)] = [
        ("warmer", "warmer"),
        ("less busy", "less busy"),
        ("4 seeds", "try 4 seeds"),
        ("portrait", "make it portrait"),
    ]

    /// The chip that only makes sense with the picture: it turns the eye on and asks.
    static let lookChip = (label: "improve this?", ask: "what would improve this?")

    /// What the eye would send: the image the canvas shows (a clip's frame on screen,
    /// since scrubbing sets `generatedImage`).
    private var canvasImage: NSImage? { vm.generatedImage }

    /// "the render", or "frame 12" while a clip is showing, for labels.
    private var canvasImageName: String {
        vm.isSeriesActive ? "frame \(vm.seriesIndex + 1)" : "the render"
    }

    var body: some View {
        let endpoint = TalkController.Endpoint.live()
        VStack(alignment: .leading, spacing: 10) {
            switch talk.phase {
            case .proposal(let proposal, let instruction, let context):
                card(proposal, instruction: instruction, lookedAt: context.image,
                     confirmedVision: talk.seesImages[endpoint.identity] == true)
            case .failed(let failure):
                failureView(failure)
            case .working, .idle:
                EmptyView()
            }
            field(endpoint)
            if case .working(let instruction) = talk.phase {
                workingLine(instruction, endpoint: endpoint)
            } else {
                chipRow(endpoint)
            }
        }
        .padding(12)
        .frame(maxWidth: 560)
        .background(DashboardDS.bg.opacity(0.97), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(DashboardDS.border2, lineWidth: 1))
        .shadow(color: DashboardDS.text.opacity(0.12), radius: 10, y: 3)
        .padding(.horizontal, 24)
        .onAppear { fieldFocused = true }
        // Back from Settings… with another model: the old error named the old one.
        .onChange(of: endpoint.identity, initial: true) {
            talk.dropFailure(unlessFor: endpoint)
            talk.checkImageSupport(for: endpoint)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Talk to the studio")
    }

    // MARK: Field

    private func field(_ endpoint: TalkController.Endpoint) -> some View {
        HStack(spacing: 8) {
            eyeToggle(endpoint)
            TextField("Say a change \u{2014} warmer, less busy, 4 seeds\u{2026}", text: $text)
                .textFieldStyle(.plain)
                .font(TanqueDS.Font.mono(12))
                .foregroundStyle(DashboardDS.text)
                .focused($fieldFocused)
                .onSubmit { submit(text, endpoint: endpoint) }
                .accessibilityLabel("Change to ask for")
                .accessibilityHint("Return sends it to \(endpoint.displayName). Nothing changes until you choose Render or Apply.")
            if talk.isWorking {
                Button("Stop") { talk.stop() }
                    .buttonStyle(DashboardGhostButtonStyle())
                    .fixedSize()
                    .accessibilityLabel("Stop asking")
            } else {
                Button {
                    submit(text, endpoint: endpoint)
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(text.trimmingCharacters(in: .whitespaces).isEmpty
                                         ? DashboardDS.muted : DashboardDS.brass)
                }
                .buttonStyle(.plain)
                .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                .help("Ask \(endpoint.displayName) (Return)")
                .accessibilityLabel("Ask")
            }
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(DashboardDS.muted)
                    .padding(4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .help("Close (Esc)")
            .accessibilityLabel("Close Talk")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(DashboardDS.surf2, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(DashboardDS.border, lineWidth: 1))
    }

    /// Look at the canvas: off by default, per session. Shows a thumbnail of exactly what
    /// goes when it's on, so there's no doubt which image is sent.
    private func eyeToggle(_ endpoint: TalkController.Endpoint) -> some View {
        let blind = talk.cannotSeeImages(endpoint)
        let on = talk.looksAtCanvas && canvasImage != nil && !blind
        return HStack(spacing: 5) {
            Button { talk.looksAtCanvas.toggle() } label: {
                Image(systemName: on ? "eye.fill" : "eye.slash")
                    .font(.system(size: 12))
                    .foregroundStyle(on ? DashboardDS.brass : DashboardDS.muted2)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(canvasImage == nil || talk.isWorking || blind)
            .help(blind
                  ? "\u{201C}\(endpoint.model)\u{201D} can\u{2019}t see images, as \(endpoint.displayName) reports it. Pick a vision model (qwen3-vl, gemma3, llava) in Settings to use this."
                  : canvasImage == nil
                  ? "Nothing on the canvas to look at"
                  : on ? "Looking at \(canvasImageName): sent with your words. Needs a vision model (qwen3-vl, gemma3, llava)."
                       : "Look at the canvas: send \(canvasImageName) with your words. Needs a vision model (qwen3-vl, gemma3, llava).")
            .accessibilityLabel("Look at the canvas")
            .accessibilityValue(blind ? "Unavailable, \(endpoint.model) can\u{2019}t see images"
                                : on ? "On, sends \(canvasImageName)" : "Off")
            .accessibilityHint(blind ? "Pick a vision model in Settings to use this"
                               : canvasImage == nil ? "Nothing on the canvas yet"
                               : "Sends the image on the canvas with your words. Needs a vision model.")

            if on, let image = canvasImage {
                thumbnail(image, size: 20)
                    .help("Sends \(canvasImageName)")
                    .accessibilityLabel("Will send \(canvasImageName)")
            }
        }
    }

    private func thumbnail(_ image: NSImage, size: CGFloat) -> some View {
        Image(nsImage: image)
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(DashboardDS.border2, lineWidth: 1))
    }

    private func chipRow(_ endpoint: TalkController.Endpoint) -> some View {
        HStack(spacing: 6) {
            ForEach(Self.chips, id: \.label) { chip in
                Button { submit(chip.ask, endpoint: endpoint) } label: {
                    Text(chip.label)
                        .font(TanqueDS.Font.mono(10.5))
                        .foregroundStyle(DashboardDS.muted2)
                        .padding(.horizontal, 9).padding(.vertical, 3)
                        .background(DashboardDS.surf2, in: Capsule())
                        .overlay(Capsule().strokeBorder(DashboardDS.border, lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                // Five chips and the model name share 560 pt: chips keep their one line,
                // and the model name (middle-truncated) gives way.
                .fixedSize()
                .help("Ask for \u{201C}\(chip.ask)\u{201D}")
                .accessibilityLabel("Ask: \(chip.ask)")
            }
            if canvasImage != nil && !talk.cannotSeeImages(endpoint) {
                Button {
                    talk.looksAtCanvas = true
                    submit(Self.lookChip.ask, endpoint: endpoint)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "eye").font(.system(size: 9))
                        Text(Self.lookChip.label).font(TanqueDS.Font.mono(10.5))
                    }
                    .foregroundStyle(DashboardDS.muted2)
                    .padding(.horizontal, 9).padding(.vertical, 3)
                    .background(DashboardDS.surf2, in: Capsule())
                    .overlay(Capsule().strokeBorder(DashboardDS.border, lineWidth: 1))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .fixedSize()
                .help("Look at \(canvasImageName) and ask what would improve it. Needs a vision model.")
                .accessibilityLabel("Look at the canvas and ask what would improve it")
            }
            Spacer(minLength: 8)
            Text(endpoint.model.isEmpty ? endpoint.displayName : "\(endpoint.displayName) \u{00B7} \(endpoint.model)")
                .font(TanqueDS.Font.mono(10))
                .foregroundStyle(DashboardDS.muted)
                .lineLimit(1)
                .truncationMode(.middle)
                .help("The LLM Talk asks: Settings \u{25B8} LLM")
        }
    }

    private func workingLine(_ instruction: String, endpoint: TalkController.Endpoint) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            if talk.isLookingNow {
                // An icon, not words: the line truncates in the middle, which cut
                // ", with the image," in half.
                Image(systemName: "eye.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(DashboardDS.brass)
                    .help("Sent with the image on the canvas")
            }
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let seconds = max(0, Int(context.date.timeIntervalSince(talk.startedAt ?? context.date)))
                Text("Asking \(endpoint.model.isEmpty ? endpoint.displayName : endpoint.model) about \u{201C}\(instruction)\u{201D} \u{00B7} \(seconds) s")
                    .font(TanqueDS.Font.mono(10.5))
                    .foregroundStyle(DashboardDS.muted2)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(talk.isLookingNow ? "with the image on the canvas" : "")
    }

    // MARK: Proposal card

    @ViewBuilder
    private func card(_ proposal: StudioTalk.Proposal, instruction: String, lookedAt: NSImage?,
                      confirmedVision: Bool) -> some View {
        let landing = StudioTalk.landing(proposal, onto: RecipeSession.state(of: vm),
                                         prompt: vm.prompt, negativePrompt: vm.negativePrompt)
        let count = landing.allRows.count
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("\u{201C}\(instruction)\u{201D}")
                    .font(TanqueDS.Font.monoSemiBold(12.5))
                    .foregroundStyle(DashboardDS.text)
                    .lineLimit(2)
                Text(count == 0 ? "Nothing left to change \u{2014} Generate already matches"
                                : "This changes \(count) thing\(count == 1 ? "" : "s")")
                    .font(TanqueDS.Font.mono(10.5))
                    .foregroundStyle(DashboardDS.muted2)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            if let lookedAt {
                HStack(spacing: 6) {
                    thumbnail(lookedAt, size: 24)
                    // "Looked at" only when the server confirmed the model reads images
                    // (Ollama's capabilities). Elsewhere Talk can't tell, so it says what
                    // it knows: the image went.
                    Text(confirmedVision ? "Looked at the render" : "Sent the render with this ask")
                        .font(TanqueDS.Font.mono(10.5))
                        .foregroundStyle(DashboardDS.muted2)
                }
                .help(confirmedVision ? "The model reads images, as its server reports."
                      : "Only a vision model (qwen3-vl, gemma3, llava) can look at it, and this server doesn\u{2019}t say whether the model is one.")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(confirmedVision ? "Looked at the render" : "Sent the render with this ask")
            }

            if !proposal.note.isEmpty {
                Text(proposal.note)
                    .font(TanqueDS.Font.mono(11))
                    .foregroundStyle(DashboardDS.text)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                    if !landing.rows.isEmpty { settingsGrid(landing.rows) }
                    ForEach(landing.promptRows) { promptRow($0) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
            .frame(maxHeight: 240)
            .fixedSize(horizontal: false, vertical: true)

            if !proposal.adjustments.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(proposal.adjustments, id: \.self) { line in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Image(systemName: "exclamationmark.circle")
                                .font(.system(size: 10))
                                .foregroundStyle(DashboardDS.orange)
                                .accessibilityHidden(true)
                            Text(line)
                                .font(TanqueDS.Font.mono(10.5))
                                .foregroundStyle(DashboardDS.muted2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("Not as asked: \(line)")
                    }
                }
            }

            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { talk.dismiss() }
                    .buttonStyle(DashboardGhostButtonStyle())
                    .fixedSize()
                    .accessibilityHint("Drops this proposal. Nothing changes.")
                Button("Apply without rendering") { apply(landing, instruction: instruction) }
                    .buttonStyle(DashboardGhostButtonStyle())
                    .fixedSize()
                    .disabled(landing.isEmpty)
                    .accessibilityHint("Changes the settings, with Undo, and doesn\u{2019}t render.")
                Button(landing.renders > 1 ? "Render \(landing.renders)" : "Render") {
                    apply(landing, instruction: instruction)
                    vm.generate(in: modelContext)
                }
                .buttonStyle(DashboardPrimaryButtonStyle())
                .fixedSize()
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(vm.isGenerating)
                .help(vm.isGenerating ? "A render is already running." : "Apply, then render (\u{2318}Return)")
                .accessibilityLabel(landing.renders > 1 ? "Apply and render \(landing.renders) times" : "Apply and render")
            }
        }
        .padding(.bottom, 2)
        .overlay(alignment: .bottom) {
            Rectangle().fill(DashboardDS.border).frame(height: 1).offset(y: 6)
        }
    }

    /// The load diff's grid, as `LoadDiffView` lays it out.
    private func settingsGrid(_ rows: [RecipeDiffRow]) -> some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 7) {
            ForEach(rows) { row in
                GridRow {
                    Text(row.label)
                        .font(TanqueDS.Font.mono(11))
                        .foregroundStyle(DashboardDS.muted2)
                    Text(LoadDiffView.breakable(row.old))
                        .font(TanqueDS.Font.mono(11))
                        .strikethrough(true, color: DashboardDS.muted)
                        .foregroundStyle(DashboardDS.muted)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(DashboardDS.muted)
                        .accessibilityHidden(true)
                    Text(LoadDiffView.breakable(row.new))
                        .font(TanqueDS.Font.monoSemiBold(11))
                        .foregroundStyle(DashboardDS.orange)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(row.label): \(row.old), becomes \(row.new)")
            }
        }
    }

    /// A prompt change, before over after: too long for a grid row.
    private func promptRow(_ row: RecipeDiffRow) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(row.label)
                .font(TanqueDS.Font.mono(11))
                .foregroundStyle(DashboardDS.muted2)
            Text(row.old.isEmpty ? "(empty)" : row.old)
                .font(.system(size: 11.5))
                .strikethrough(true, color: DashboardDS.muted)
                .foregroundStyle(DashboardDS.muted)
                .lineLimit(3)
            Text(row.new.isEmpty ? "(empty)" : row.new)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(DashboardDS.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.label): \(row.old), becomes \(row.new)")
    }

    // MARK: Failure

    private func failureView(_ failure: TalkController.Failure) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: failure.unreachable ? "wifi.exclamationmark"
                  : failure.imageRejected ? "eye.slash" : "exclamationmark.bubble")
                .font(.system(size: 11))
                .foregroundStyle(DashboardDS.orange)
                .accessibilityHidden(true)
            Text(failure.message)
                .font(TanqueDS.Font.mono(11))
                .foregroundStyle(DashboardDS.text)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 4)
            if failure.imageRejected {
                Button("Ask without the image") { talk.askWithoutImage() }
                    .buttonStyle(.plain)
                    .font(TanqueDS.Font.monoSemiBold(11))
                    .foregroundStyle(DashboardDS.brass)
                    .fixedSize()
                    .accessibilityHint("Asks the same words again with no image, and turns Look at the canvas off")
            }
            if failure.unreachable || failure.imageRejected {
                Button("Settings\u{2026}") {
                    NotificationCenter.default.post(name: .tanqueNavigateToSettings, object: nil)
                }
                .buttonStyle(.plain)
                .font(TanqueDS.Font.monoSemiBold(11))
                .foregroundStyle(DashboardDS.brass)
                .fixedSize()
                .accessibilityHint("Opens Settings, where the LLM preset is chosen")
            }
            Button { talk.dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(DashboardDS.muted)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss message")
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: Actions

    private func submit(_ instruction: String, endpoint: TalkController.Endpoint) {
        let trimmed = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        marks.clear()
        text = ""
        talk.ask(trimmed, context: .init(current: RecipeSession.state(of: vm),
                                         prompt: vm.prompt, negativePrompt: vm.negativePrompt,
                                         image: talk.looksAtCanvas && !talk.cannotSeeImages(endpoint)
                                             ? canvasImage : nil),
                 endpoint: endpoint)
    }

    /// Applies what the card lists, through the drawer's Replace: its toast, its Undo, and
    /// Edit ▸ Undo named for the request.
    private func apply(_ landing: StudioTalk.Landing, instruction: String) {
        defer { talk.dismiss() }
        guard !landing.isEmpty else { return }
        let name = "Talk \u{201C}\(instruction.count > 32 ? String(instruction.prefix(31)) + "\u{2026}" : instruction)\u{201D}"
        let prompt = landing.prompt, negative = landing.negativePrompt
        let vm = vm
        RecipeSession.shared.replace(
            with: RecipeSession.Proposal(
                title: name, proposed: landing.state, rows: landing.allRows, provenance: name,
                afterApply: {
                    if let prompt { vm.prompt = prompt }
                    if let negative { vm.negativePrompt = negative }
                },
                replacesPromptOrSource: prompt != nil || negative != nil),
            vm: vm)
        marks.record(landing.allRows)
    }

    private func close() {
        talk.dismiss()
        onClose()
    }
}

// MARK: - Amber marks

/// Talk's mark on a drawer row that it changed, while the row still holds that value: an
/// amber tint for a settings row, an amber border for a text box. Drawn inside the row's
/// own bounds, since the drawer's sections clip anything that reaches past them.
struct TalkMarkModifier: ViewModifier {
    let marked: Bool
    var outline = false

    func body(content: Content) -> some View {
        content
            .background {
                if marked && !outline {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(DashboardDS.orange.opacity(0.16))
                        .accessibilityHidden(true)
                }
            }
            .overlay {
                if marked && outline {
                    RoundedRectangle(cornerRadius: 7)
                        .strokeBorder(DashboardDS.orange, lineWidth: 1.5)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }
}

extension View {
    /// Tints a settings row that Talk changed.
    func talkMark(_ marked: Bool) -> some View { modifier(TalkMarkModifier(marked: marked)) }
    /// Borders a text box that Talk changed.
    func talkMarkOutline(_ marked: Bool) -> some View {
        modifier(TalkMarkModifier(marked: marked, outline: true))
    }
}
