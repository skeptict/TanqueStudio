//
//  ScoreClipSheet.swift
//  TanqueStudio
//
//  Score this clip (Docs/yue2-score-clip-spec.md): give a video series a
//  soundtrack from a TanqueLoops loop or a YuE2 Studio score, hear it, and
//  export the movie with it. The YuE2 side lives in ScoreClipYuE2.swift.
//

import SwiftUI
import AppKit
import AVFoundation
import UniformTypeIdentifiers
import TanqueLoopsCore

/// What the exporter needs from a score: the track, the line the export's
/// message uses, and the record that goes in the movie's metadata.
struct ScoredSoundtrack {
    let audio: VideoAssembler.Audio
    let label: String
    let record: [String: Any]
}

@MainActor
@Observable
final class ScoreClipModel: Identifiable {

    enum Part: Hashable {
        case chain
        case pattern(PatternID)

        var source: ExportSource {
            switch self {
            case .chain: .chain
            case .pattern(let id): .pattern(id)
            }
        }
    }

    enum Source: String, CaseIterable, Hashable {
        case loop = "Loop"
        case yue2 = "YuE2"
    }

    var source: Source = .loop {
        didSet { if oldValue != source { stopPreview() } }
    }
    let yue2: YuE2ScoreModel

    let frameCount: Int
    let fps: Int32
    var duration: Double { Double(frameCount) / Double(max(fps, 1)) }

    /// The clip's own Draw Things audio, decoded. Nil when it has none, or when
    /// it couldn't be read (see `drawThingsNote`).
    private(set) var drawThings: ScoreFitter.Stereo?
    private(set) var drawThingsNote: String?

    private(set) var listing = LoopScoreSource.Listing()
    var selectedURL: URL? { didSet { if oldValue != selectedURL { part = .chain; startBar = 0 } } }
    var part: Part = .chain { didSet { if oldValue != part { startBar = 0 } } }
    var startBar = 0
    /// 0…1. 0 means the score replaces Draw Things' audio.
    var drawThingsLevel = 0.0
    var importMessage: String?
    private(set) var isPreviewing = false

    private let library: LoopScoreSource
    private var player: AVAudioPlayer?
    private var previewEnd: Task<Void, Never>?

    init(frameCount: Int, fps: Int32, drawThingsAudio: VideoAssembler.Audio?,
         clipPrompt: String = "", trackName: String = "clip",
         library: LoopScoreSource = LoopScoreSource(),
         yue2: YuE2ScoreModel? = nil) {
        self.frameCount = frameCount
        self.fps = fps
        self.library = library
        let duration = Double(frameCount) / Double(max(fps, 1))
        self.yue2 = yue2 ?? YuE2ScoreModel(clipDuration: duration, clipPrompt: clipPrompt, trackName: trackName)
        if let drawThingsAudio {
            do { drawThings = try ScoreFitter.decode(wav: drawThingsAudio.wav) } catch {
                drawThingsNote = "This clip has Draw Things audio, but it couldn’t be read, so the score will replace it."
            }
        }
        refresh()
        // Nothing to pick on the loop side yet: start where something can be made.
        if listing.items.isEmpty { source = .yue2 }
    }

    /// True when the chosen source has a score to export.
    var hasScore: Bool {
        switch source {
        case .loop: selected != nil
        case .yue2: yue2.song != nil && !yue2.isWorking
        }
    }

    var selected: LoopScoreSource.Item? {
        listing.items.first { $0.url == selectedURL }
    }

    /// The parts worth offering: the chain, then each pattern the chain plays.
    var parts: [Part] {
        guard let document = selected?.document else { return [.chain] }
        var seen = Set<PatternID>()
        let patterns = document.chain.filter { seen.insert($0).inserted }.map(Part.pattern)
        return [.chain] + patterns
    }

    var bars: Int {
        guard let document = selected?.document else { return 1 }
        return LoopRenderer.sequence(for: part.source, in: document).count
    }

    func refresh() {
        listing = library.list()
        if selected == nil { selectedURL = listing.items.first?.url }
    }

    func importLoops(_ urls: [URL]) {
        var failures: [String] = []
        var last: URL?
        for url in urls {
            do { last = try library.importLoop(from: url).url } catch {
                failures.append(error.localizedDescription)
            }
        }
        refresh()
        if let last { selectedURL = last }
        importMessage = failures.isEmpty ? nil : failures.joined(separator: " ")
    }

    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = true
        panel.message = "Choose loops shared from TanqueLoops (.tanque.json)."
        panel.begin { [weak self] response in
            guard response == .OK else { return }
            let urls = panel.urls
            Task { @MainActor in self?.importLoops(urls) }
        }
    }

    // MARK: — The soundtrack

    func soundtrack() -> ScoredSoundtrack? {
        switch source {
        case .loop: loopSoundtrack()
        case .yue2: yue2Soundtrack()
        }
    }

    private func yue2Soundtrack() -> ScoredSoundtrack? {
        guard hasScore, let score = yue2.excerpt() else { return nil }
        let (mixed, levels) = mixDrawThings(under: score)
        var record = yue2.record
        record.merge(levels) { _, new in new }
        return ScoredSoundtrack(audio: ScoreFitter.track(mixed), label: label, record: record)
    }

    private func loopSoundtrack() -> ScoredSoundtrack? {
        guard let item = selected else { return nil }
        let document = item.document
        let source = part.source
        let loop = ScoreFitter.Stereo(mono: LoopScoreSource.render(
            document: document, source: source, duration: duration, startBar: startBar))
        let (mixed, levels) = mixDrawThings(under: loop)

        var record: [String: Any] = [:]
        let loopRecord = LoopScoreSource.Record(document: document, source: source, startBar: startBar)
        if let json = try? loopRecord.json(),
           let object = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] {
            record = object
        }
        record.merge(levels) { _, new in new }

        return ScoredSoundtrack(audio: ScoreFitter.track(mixed), label: label, record: record)
    }

    /// The score with Draw Things' audio mixed under it at the slider's level,
    /// after matching its loudness to the score (so 100% = as loud as the score),
    /// plus the record entries saying so. No Draw Things audio: the score alone.
    private func mixDrawThings(under score: ScoreFitter.Stereo) -> (ScoreFitter.Stereo, [String: Any]) {
        guard let drawThings else { return (score, [:]) }
        let level = Float(drawThingsLevel)
        guard level > 0 else { return (score, ["drawThingsLevel": 0.0]) }
        let gain = ScoreFitter.matchGain(score: score, drawThings: drawThings)
        let mixed = ScoreFitter.mix(score: score, drawThings: drawThings, level: level * gain)
        return (mixed, ["drawThingsLevel": Double(level), "drawThingsMatchGain": Double(gain)])
    }

    /// What the export will say it did, e.g. "loop dusk loop 04 (chain, 68 bpm,
    /// ×0.34 from bar 1) + Draw Things audio at 40%".
    var label: String {
        var text: String
        switch source {
        case .yue2:
            guard yue2.song != nil else { return yue2.label }
            text = yue2.label
        case .loop:
            guard let document = selected?.document else { return "no loop chosen" }
            let repeats = LoopScoreSource.repeats(document: document, source: part.source, duration: duration)
            text = "loop \(document.name) (\(LoopScoreSource.Record.label(part.source)), \(document.bpm) bpm, "
                + String(format: "×%.2f", repeats) + " from bar \(startBar + 1))"
        }
        if drawThings != nil {
            text += drawThingsLevel > 0
                ? " + Draw Things audio at \(Int((drawThingsLevel * 100).rounded()))%"
                : ", replacing Draw Things audio"
        }
        return text
    }

    // MARK: — Preview

    func togglePreview() {
        if isPreviewing { stopPreview(); return }
        guard let wav = soundtrack()?.audio.wav,
              let player = try? AVAudioPlayer(data: wav) else { return }
        self.player = player
        player.play()
        isPreviewing = true
        let seconds = player.duration
        previewEnd = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds + 0.1))
            guard !Task.isCancelled else { return }
            self?.isPreviewing = false
        }
    }

    func stopPreview() {
        previewEnd?.cancel()
        player?.stop()
        player = nil
        isPreviewing = false
    }
}

struct ScoreClipSheet: View {
    @State var model: ScoreClipModel
    /// Called with the chosen soundtrack; the sheet has already closed.
    let onExport: (ScoredSoundtrack) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var isDropTarget = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(DashboardDS.border)
            VStack(alignment: .leading, spacing: 16) {
                Picker("Source", selection: $model.source) {
                    ForEach(ScoreClipModel.Source.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(model.yue2.isWorking)
                switch model.source {
                case .loop:
                    loopSection
                    if model.selected != nil {
                        partSection
                        startSection
                    }
                case .yue2:
                    ScoreClipYuE2Section(model: model.yue2)
                }
                drawThingsSection
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
            Divider().overlay(DashboardDS.border)
            footer
        }
        .frame(width: 540)
        .frame(minHeight: 420)
        .background(DashboardDS.bg)
        .foregroundStyle(DashboardDS.text)
        // System controls take their colours from the environment, not
        // foregroundStyle: pin it to the paper palette, as Compose does.
        .environment(\.colorScheme, .light)
        .overlay {
            if isDropTarget {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(DashboardDS.brass, lineWidth: 2)
                    .padding(4)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            model.importLoops(urls)
            return true
        } isTargeted: { isDropTarget = $0 }
        .onDisappear {
            model.stopPreview()
            // Closed while a job runs (Close, Keep Job): stop waiting, leave the job.
            model.yue2.stopWaiting()
        }
    }

    // MARK: - Header / footer

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Score this clip").font(TanqueDS.Font.monoSemiBold(14))
            Spacer()
            Text("\(model.frameCount) frames · " + String(format: "%.2f s", model.duration) + " at \(model.fps) fps")
                .font(TanqueDS.Font.mono(11))
                .foregroundStyle(DashboardDS.muted)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(model.label)
                .font(TanqueDS.Font.mono(10.5))
                .foregroundStyle(DashboardDS.muted2)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button(model.isPreviewing ? "■ Stop" : "▶ Preview") { model.togglePreview() }
                    .buttonStyle(ScoreButtonStyle())
                    .disabled(!model.hasScore)
                    .help("Plays the soundtrack exactly as it will be exported.")
                Spacer()
                if model.yue2.runningJobID != nil {
                    Button("Close, Keep Job") { dismiss() }
                        .buttonStyle(ScoreButtonStyle())
                        .help("Closes this sheet and leaves the job running in YuE2 Studio. Its score appears under Use an existing score when it’s done.")
                }
                Button("Cancel") {
                    // Cancel means cancel: a running YuE2 job goes too.
                    if model.yue2.runningJobID != nil { model.yue2.cancelJob() }
                    dismiss()
                }
                    .buttonStyle(ScoreButtonStyle())
                    .keyboardShortcut(.cancelAction)
                    .help(model.yue2.runningJobID != nil ? "Cancels the YuE2 job and closes." : "")
                let canExport = model.hasScore
                Button("Export Movie…") {
                    guard let soundtrack = model.soundtrack() else { return }
                    model.stopPreview()
                    dismiss()
                    onExport(soundtrack)
                }
                .buttonStyle(DashboardPrimaryButtonStyle())
                .disabled(!canExport)
                // DashboardPrimaryButtonStyle doesn't dim when disabled.
                .opacity(canExport ? 1 : 0.45)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    // MARK: - Sections

    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(TanqueDS.Font.mono(10)).tracking(1.0).foregroundStyle(DashboardDS.muted)
    }

    private var loopSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("LOOP")
            HStack(spacing: 10) {
                if model.listing.items.isEmpty {
                    Text("No loops yet. Import a .tanque.json shared from TanqueLoops, or drop one here.")
                        .font(TanqueDS.Font.mono(11))
                        .foregroundStyle(DashboardDS.muted2)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Picker("Loop", selection: Binding(get: { model.selectedURL },
                                                      set: { model.selectedURL = $0 })) {
                        ForEach(model.listing.items) { item in
                            Text("\(item.document.name) — \(item.document.bpm) bpm, kit \(item.document.kit)")
                                .tag(Optional(item.url))
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    Spacer(minLength: 0)
                }
                Button("Import Loop…") { model.chooseFiles() }
                    .buttonStyle(ScoreButtonStyle())
                    .fixedSize()
            }
            if let message = model.importMessage {
                Text(message).font(TanqueDS.Font.mono(10.5)).foregroundStyle(DashboardDS.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !model.listing.refused.isEmpty {
                Text("Couldn’t load: " + model.listing.refused.joined(separator: ", "))
                    .font(TanqueDS.Font.mono(10.5)).foregroundStyle(DashboardDS.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var partSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("PLAY")
            Picker("Play", selection: $model.part) {
                ForEach(model.parts, id: \.self) { part in
                    switch part {
                    case .chain: Text("Chain").tag(part)
                    case .pattern(let id): Text("Pattern \(id.rawValue)").tag(part)
                    }
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if let document = model.selected?.document {
                let pass = LoopScoreSource.passSeconds(document: document, source: model.part.source)
                let repeats = LoopScoreSource.repeats(document: document, source: model.part.source,
                                                      duration: model.duration)
                Text("\(model.bars) bar\(model.bars == 1 ? "" : "s") at \(document.bpm) bpm = "
                     + String(format: "%.2f s a pass; this clip plays it ×%.2f.", pass, repeats))
                    .font(TanqueDS.Font.mono(10.5))
                    .foregroundStyle(DashboardDS.muted2)
            }
        }
    }

    private var startSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("START")
            Stepper(value: $model.startBar, in: 0...max(0, model.bars - 1)) {
                Text("At bar \(model.startBar + 1) of \(model.bars)")
                    .font(TanqueDS.Font.mono(11.5))
            }
            .disabled(model.bars < 2)
        }
    }

    @ViewBuilder
    private var drawThingsSection: some View {
        if model.drawThings != nil {
            VStack(alignment: .leading, spacing: 8) {
                sectionTitle("DRAW THINGS AUDIO")
                HStack(spacing: 10) {
                    Slider(value: $model.drawThingsLevel, in: 0...1, step: 0.05)
                    Text("\(Int((model.drawThingsLevel * 100).rounded()))%")
                        .font(TanqueDS.Font.mono(11.5))
                        .frame(width: 40, alignment: .trailing)
                }
                Text(model.drawThingsLevel > 0
                     ? "Mixed under the score; 100% is as loud as the score."
                     : "At 0% the score replaces the clip’s own audio.")
                    .font(TanqueDS.Font.mono(10.5))
                    .foregroundStyle(DashboardDS.muted2)
            }
        } else if let note = model.drawThingsNote {
            Text(note).font(TanqueDS.Font.mono(10.5)).foregroundStyle(DashboardDS.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Content-sized bordered button, as Compose uses (DashboardGhostButtonStyle is
/// full-width).
struct ScoreButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(TanqueDS.Font.monoSemiBold(11.5))
            .foregroundStyle(DashboardDS.muted2)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(DashboardDS.border2, lineWidth: 1))
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : (isEnabled ? 1 : 0.4))
    }
}
