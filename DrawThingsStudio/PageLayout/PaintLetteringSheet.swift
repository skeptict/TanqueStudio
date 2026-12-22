//
//  PaintLetteringSheet.swift
//  TanqueStudio
//
//  Paint with Model: have Draw Things paint lettering into a panel's take,
//  from its typed balloons or from an instruction and a box. The take on the
//  left, what to paint on the right, results along the bottom.
//

import SwiftUI
import SwiftData

struct PaintLetteringSheet: View {
    let panel: PagePanel
    let page: StoryPage
    let scene: StoryScene
    let project: StoryProject
    let geometry: PageGeometry
    /// The language the page is showing; nil = the source language.
    let language: LetteringLanguage?
    var onShowLanguage: (String) -> Void = { _ in }

    private enum Mode { case balloons, instruction }

    /// Ready-made instructions. The quoted words are for the user to replace.
    private enum Start: String, CaseIterable, Identifiable {
        case sign = "Paint a sign or inscription"
        case soundEffect = "Add a sound effect"
        case fix = "Fix misspelled text"
        case caption = "Fill an empty caption box"
        case balloon = "Add a speech balloon"
        var id: String { rawValue }

        var instruction: String {
            let what = switch self {
            case .sign: "Paint a weathered wooden sign with white hand-painted capitals reading \"BAIT & TACKLE\"."
            case .soundEffect: "Paint a large comic sound effect in bold yellow hand-painted letters with a thick black outline, reading \"KA-BOOM!\"."
            case .fix: "Correct the misspelled lettering so it reads \"THE RIGHT WORDS\", in the same style and place."
            case .caption: "Fill the empty caption box with neat black comic capitals reading \"MEANWHILE…\"."
            case .balloon: "Add a white oval comic speech balloon with a thin black outline, containing black comic capitals reading \"HELLO!\"."
            }
            return what + " " + LetteringPaint.keepRest
        }
        /// Works on something already in the picture.
        var changes: Bool { self == .fix || self == .caption }
        var isBalloon: Bool { self == .caption || self == .balloon }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var painter = LetteringPainter()
    @State private var config = LetteringPaintSettings.load()
    @State private var mode = Mode.balloons
    @State private var skipped: Set<UUID> = []
    @State private var languages: Set<String> = []
    @State private var start = Start.sign
    @State private var instruction = Start.sign.instruction
    /// Pixels of the take.
    @State private var box: CGRect?
    @State private var variants = 1
    @State private var shownResult: UUID?
    @State private var used: Set<UUID> = []

    private var source: LetteringLanguage { LetteringLanguage(code: project.letteringSourceLanguage) }
    private var allLanguages: [LetteringLanguage] { [source] + project.letteringLanguages }

    // MARK: What is on the panel

    private var ratio: Double { geometry.panelRects.first { $0.panel.id == panel.slotID }?.ratio ?? 1 }
    private var panelRect: CGRect { geometry.panelRects.first { $0.panel.id == panel.slotID }?.rect ?? .zero }

    /// Typed balloons are painted on clean art; an instruction works on what the page shows.
    private var take: PageTake? {
        PageLayoutController.take(for: panel, project: project, language: language, clean: mode == .balloons, context: modelContext)
    }

    /// The part of the take the panel shows, in its pixels.
    private func visible(_ take: PageTake) -> CGRect {
        PageLayoutController.effectiveCrop(panel, take: take, panelRatio: ratio).pixelRect(in: take.pixelSize)
    }

    private var items: [LetteringItem] {
        page.readingLettering.filter { item in
            guard !item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            if item.anchorPanelID == panel.id { return true }
            return item.anchorPanelID == nil
                && panelRect.contains(LetteringController.point(item.centerX, item.centerY, in: geometry.trimRect))
        }
    }

    private var chosen: [LetteringItem] { items.filter { !skipped.contains($0.id) } }

    private func composed(_ item: LetteringItem, _ code: String) -> ComposedLettering {
        LetteringController.compose(item, on: page, geometry: geometry, style: .decode(project.letteringStyleJSON),
                                    language: code == source.code ? nil : allLanguages.first { $0.code == code })
    }

    private func untranslated(_ code: String) -> Int {
        chosen.filter { composed($0, code).status.contains(.untranslated) }.count
    }

    private func elements(_ code: String, _ take: PageTake) -> [LetteringPaint.Element] {
        let visible = visible(take)
        return chosen.map { item in
            let c = composed(item, code)
            let toTake = CGAffineTransform(translationX: visible.minX, y: visible.minY)
                .scaledBy(x: visible.width / max(1e-6, panelRect.width), y: visible.height / max(1e-6, panelRect.height))
                .translatedBy(x: -panelRect.minX, y: -panelRect.minY)
            let full = LetteringRenderer.bodyRect(c).applying(toTake)
            // One that hangs over the gutter has to come inside to be painted, and
            // a model fills its box, so leave a little room at the panel's edge.
            let room = min(visible.width, visible.height) * 0.02
            let body = LetteringPaint.nudged(full, into: visible.insetBy(dx: room, dy: room))
            let tip = c.tail.applying(toTake)
            return LetteringPaint.Element(
                kind: c.kind, text: c.text, body: body,
                tail: c.kind.hasTail ? CGPoint(x: min(max(tip.x, visible.minX), visible.maxX),
                                               y: min(max(tip.y, visible.minY), visible.maxY)) : nil,
                rotation: Double(c.rotation), fillHex: c.fillHex, strokeHex: c.strokeHex, textHex: c.textHex)
        }
    }

    // MARK: Request

    private var jobs: [LetteringPainter.Job] {
        guard let take else { return [] }
        let boxes = LetteringPaint.followsBoxes(config.model)
        switch mode {
        case .balloons:
            guard !chosen.isEmpty else { return [] }
            return allLanguages.filter { languages.contains($0.code) && untranslated($0.code) == 0 }.map { language in
                let elements = elements(language.code, take)
                let painted = elements.flatMap(\.painted)
                let region = LetteringPaint.region(for: painted, in: take.pixelSize)
                return .init(language: language.code, prompt: LetteringPaint.prompt(elements, region: region, boxes: boxes),
                             region: region, boxes: painted,
                             texts: Dictionary(uniqueKeysWithValues: zip(chosen.map(\.id), elements.map(\.text))))
            }
        case .instruction:
            guard !instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
            let region = LetteringPaint.region(for: box.map { [$0] } ?? [], in: take.pixelSize)
            // Painting over a painted take keeps its balloons.
            let under = PaintedTakes.record(take.id, in: scene)
            return [.init(language: under?.language ?? language?.code ?? source.code,
                          prompt: LetteringPaint.prompt(instruction, edit: start.changes ? .change : .add, box: box,
                                                        region: region, boxes: boxes),
                          region: region, boxes: box.map { [$0] }, texts: under?.texts ?? [:])]
        }
    }

    private func paint(_ jobs: [LetteringPainter.Job]) {
        guard let take else { return }
        LetteringPaintSettings.save(config)
        shownResult = nil
        painter.start(.init(scene: scene, source: take, baseID: PaintedTakes.record(take.id, in: scene)?.baseID ?? take.id,
                            jobs: jobs, variants: variants, config: config), context: modelContext)
    }

    private func use(_ result: LetteringPainter.Result) {
        guard let id = result.takeID else { return }
        PageLayoutController.setTake(id, for: scene, panel: panel, keepingCrop: true, context: modelContext)
        try? modelContext.save()
        used = used.filter { other in painter.results.first { $0.id == other }?.language != result.language }
        used.insert(result.id)
        if PaintedTakes.record(id, in: scene) != nil { onShowLanguage(result.language) }
    }

    // MARK: Body

    var body: some View {
        let jobs = jobs
        VStack(alignment: .leading, spacing: TanqueDS.Spacing.md) {
            HStack(spacing: 8) {
                Image(systemName: "paintbrush").foregroundStyle(TanqueDS.Color.brass)
                Text("Paint with Model · Panel \(panel.slotID)").tanqueSectionLabel()
                Spacer()
                TanqueSegmented(selection: $mode, options: [(.balloons, "Typed balloons"), (.instruction, "Instruction")])
                    .disabled(painter.isRunning)
            }
            HStack(alignment: .top, spacing: TanqueDS.Spacing.lg) {
                preview.frame(maxWidth: .infinity, maxHeight: .infinity)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if mode == .balloons { balloonOptions } else { instructionOptions }
                        Divider()
                        HStack {
                            Text("Variants")
                            Spacer()
                            TanqueSegmented(selection: $variants, options: (1...4).map { ($0, "\($0)") })
                        }
                        Divider()
                        settings
                    }
                    .disabled(painter.isRunning)
                }
                .frame(width: 290)
            }
            if !painter.results.isEmpty { strip }
            footer(jobs)
        }
        .font(TanqueDS.Font.bodySmall)
        .foregroundStyle(TanqueDS.Color.textPrimary)
        .padding(TanqueDS.Spacing.lg)
        .frame(width: 960, height: 700)
        .background(TanqueDS.Color.surface1)
        .environment(\.colorScheme, .dark)
        .task {
            languages = [language?.code ?? source.code]
            if items.isEmpty { mode = .instruction }
            await painter.loadModels()
            // A different build of the same model beats a missing one.
            if !painter.models.isEmpty, config.model == LetteringPaintSettings.defaultModel,
               !ModelAvailability.isAvailable(config.model, in: painter.models),
               let other = painter.models.first(where: { $0.filename.lowercased().contains("flux_3_klein") }) {
                config.model = other.filename
            }
        }
        .onChange(of: painter.results.count) { _, _ in shownResult = painter.results.last { $0.image != nil }?.id }
        .onChange(of: mode) { _, _ in shownResult = nil }
        .onDisappear {
            painter.stop()
            LetteringPaintSettings.save(config)
        }
    }

    // MARK: Preview

    private var preview: some View {
        GeometryReader { proxy in
            if let result = painter.results.first(where: { $0.id == shownResult }), let image = result.image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                    .accessibilityLabel("Painted result")
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .overlay(alignment: .bottom) {
                        Button("Back to the Original") { shownResult = nil }.controlSize(.small).padding(8)
                    }
            } else if let take, let image = PageImageCache.shared.image(id: take.id, path: take.filePath) {
                let scale = min(proxy.size.width / take.pixelSize.width, proxy.size.height / take.pixelSize.height)
                let size = CGSize(width: take.pixelSize.width * scale, height: take.pixelSize.height * scale)
                Image(nsImage: image).resizable()
                    .frame(width: size.width, height: size.height)
                    .accessibilityLabel("Take being painted")
                    .overlay { marks(take, scale: scale).allowsHitTesting(false) }
                    .overlay {
                        if mode == .instruction, !painter.isRunning {
                            Color.clear.contentShape(Rectangle())
                                .gesture(boxGesture(take, scale: scale))
                                .accessibilityHidden(true)
                        }
                    }
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }
        }
    }

    private func marks(_ take: PageTake, scale: CGFloat) -> some View {
        let visible = visible(take)
        let elements = mode == .balloons ? elements(languages.first ?? source.code, take) : []
        return Canvas { ctx, size in
            func view(_ r: CGRect) -> CGRect { r.applying(CGAffineTransform(scaleX: scale, y: scale)) }
            // Dim what the panel's crop hides.
            var outside = Path(CGRect(origin: .zero, size: size))
            outside.addRect(view(visible))
            ctx.fill(outside, with: .color(.black.opacity(0.55)), style: FillStyle(eoFill: true))
            func mark(_ rect: CGRect, dash: [CGFloat]) {
                ctx.fill(Path(view(rect)), with: .color(TanqueDS.Color.brass.opacity(0.16)))
                ctx.stroke(Path(view(rect)), with: .color(TanqueDS.Color.brass), style: StrokeStyle(lineWidth: 1.5, dash: dash))
            }
            for element in elements {
                if let tail = element.tailRect { mark(tail, dash: [3, 3]) }
                mark(element.body, dash: [])
                ctx.draw(Text(element.text).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white),
                         in: view(element.body).insetBy(dx: 3, dy: 3))
            }
            if mode == .instruction, let box { mark(box, dash: []) }
        }
    }

    private func boxGesture(_ take: PageTake, scale: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                let a = value.startLocation, b = value.location
                let rect = CGRect(x: min(a.x, b.x) / scale, y: min(a.y, b.y) / scale,
                                  width: abs(a.x - b.x) / scale, height: abs(a.y - b.y) / scale)
                    .intersection(CGRect(origin: .zero, size: take.pixelSize))
                box = rect.isNull || rect.width < 16 || rect.height < 16 ? nil : rect
            }
    }

    // MARK: Options

    @ViewBuilder
    private var balloonOptions: some View {
        if items.isEmpty {
            note("This panel has no typed balloons. Add some in Letter mode, or use an instruction.")
        } else {
            Text("Balloons").tanqueSectionLabel()
            ForEach(items) { item in
                Toggle(isOn: Binding(get: { !skipped.contains(item.id) }, set: { on in
                    if on { skipped.remove(item.id) } else { skipped.insert(item.id) }
                })) {
                    Label(item.text, systemImage: item.kind.symbol).lineLimit(2)
                }
                .toggleStyle(.checkbox)
            }
            Divider()
            Text(allLanguages.count > 1 ? "Languages" : "Language").tanqueSectionLabel()
            ForEach(allLanguages) { language in
                let missing = untranslated(language.code)
                Toggle(isOn: Binding(get: { languages.contains(language.code) && missing == 0 }, set: { on in
                    if on { languages.insert(language.code) } else { languages.remove(language.code) }
                })) {
                    HStack(spacing: 4) {
                        Text(language.name)
                        if missing > 0 { Text("\(missing) not translated").foregroundStyle(TanqueDS.Color.textMuted) }
                    }
                }
                .toggleStyle(.checkbox)
                .disabled(missing > 0)
            }
            note("Each language gets its own take, painted on the same clean art. Check the spelling: a model can still slip.")
        }
    }

    @ViewBuilder
    private var instructionOptions: some View {
        HStack {
            Text("Instruction").tanqueSectionLabel()
            Spacer()
            Menu("Start From") {
                ForEach(Start.allCases) { option in
                    Button(option.rawValue) { start = option; instruction = option.instruction }
                }
            }
            .fixedSize()
            .controlSize(.small)
        }
        TextEditor(text: $instruction)
            .font(TanqueDS.Font.body)
            .scrollContentBackground(.hidden)
            .padding(4)
            .frame(height: 130)
            .background(TanqueDS.Color.surface2)
            .clipShape(RoundedRectangle(cornerRadius: TanqueDS.Layout.inputCornerRadius))
            .overlay(RoundedRectangle(cornerRadius: TanqueDS.Layout.inputCornerRadius)
                .strokeBorder(TanqueDS.Color.surfaceBorder, lineWidth: 1))
            .accessibilityLabel("Instruction")
        if box == nil {
            note("Drag a box on the picture to change only that part. Without one, the whole take is repainted and small details may shift.")
        } else {
            HStack {
                Text("Only the box will change.").foregroundStyle(TanqueDS.Color.textSecondary)
                Spacer()
                Button("Clear Box") { box = nil }.buttonStyle(.borderless).foregroundStyle(TanqueDS.Color.brass)
            }
        }
        if start.isBalloon {
            note("Words painted this way stay in one language. A typed balloon can be translated, and painted in every language.")
        }
        if let take, let under = PaintedTakes.record(take.id, in: scene) {
            note("This starts from the take painted in \(LetteringLanguage(code: under.language).name), so other languages won’t get it. To have it in all of them, place the original take first.")
        }
    }

    @ViewBuilder
    private var settings: some View {
        Text("Model").tanqueSectionLabel()
        HStack(spacing: 6) {
            TextField("Model file", text: $config.model)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Model")
            Menu {
                ForEach(painter.models) { model in
                    Button(model.name) { config = LetteringPaintSettings.recommended(for: model.filename, current: config) }
                }
            } label: { Image(systemName: "chevron.up.chevron.down") }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(painter.models.isEmpty)
                .accessibilityLabel("Choose Model")
        }
        if let warning = painter.connectionNote ?? (ModelAvailability.isAvailable(config.model, in: painter.models)
            ? nil : ModelAvailability.unlistedWarning(for: [config.model], outputs: "these paintings")) {
            Text(warning).foregroundStyle(TanqueDS.Color.brass).fixedSize(horizontal: false, vertical: true)
        }
        if !LetteringPaint.followsBoxes(config.model) {
            note("This model isn’t told exact boxes, only a rough position. FLUX.3 follows boxes.")
        }
        number("Steps", Binding(get: { Double(config.steps) }, set: { config.steps = max(1, Int($0)) }))
        number("Guidance", $config.guidanceScale)
        number("Shift", $config.shift)
        Button("Use Recommended Settings") {
            config = LetteringPaintSettings.recommended(for: LetteringPaintSettings.defaultModel)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(TanqueDS.Color.brass)
        .help("FLUX.3 Klein with Draw Things’ own settings")
    }

    private func number(_ label: String, _ value: Binding<Double>) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField(label, value: value, format: .number)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .labelsHidden()
                .frame(width: 70)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).foregroundStyle(TanqueDS.Color.textSecondary).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Results

    private var strip: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 10) {
                ForEach(painter.results) { result in
                    VStack(spacing: 4) {
                        if let image = result.image {
                            Button { shownResult = result.id } label: {
                                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                                    .frame(height: 92)
                                    .overlay(Rectangle().strokeBorder(result.id == shownResult ? TanqueDS.Color.brass : TanqueDS.Color.surfaceBorder,
                                                                      lineWidth: result.id == shownResult ? 2 : 1))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Show \(LetteringLanguage(code: result.language).name) result")
                            HStack(spacing: 6) {
                                Text(LetteringLanguage(code: result.language).name).foregroundStyle(TanqueDS.Color.textSecondary).fixedSize()
                                if used.contains(result.id) {
                                    Label("Used", systemImage: "checkmark").foregroundStyle(TanqueDS.Color.connected).fixedSize()
                                } else {
                                    Button("Use This") { use(result) }
                                        .buttonStyle(.borderless)
                                        .foregroundStyle(TanqueDS.Color.brass)
                                        .disabled(painter.isRunning)
                                }
                            }
                        } else {
                            Text(result.error ?? "")
                                .foregroundStyle(TanqueDS.Color.brass)
                                .frame(width: 220, height: 92)
                                .textSelection(.enabled)
                        }
                    }
                }
            }
        }
        .frame(height: 118)
    }

    private func footer(_ jobs: [LetteringPainter.Job]) -> some View {
        HStack {
            if painter.isRunning {
                ProgressView().controlSize(.small)
                Text(painter.progress)
            } else {
                Text(painter.message ?? "Every result is saved as a take. The original stays.")
                    .foregroundStyle(painter.message == nil ? TanqueDS.Color.textSecondary : TanqueDS.Color.brass)
                    .textSelection(.enabled)
            }
            Spacer()
            if painter.isRunning { Button("Stop") { painter.stop() } }
            Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            let count = jobs.count * variants
            Button(count > 1 ? "Paint \(count)" : "Paint") { paint(jobs) }
                .tint(TanqueDS.Color.brass)
                .disabled(count == 0 || painter.isRunning || config.model.isEmpty)
        }
    }
}
