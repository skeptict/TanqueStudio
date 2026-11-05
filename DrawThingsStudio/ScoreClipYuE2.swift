//
//  ScoreClipYuE2.swift
//  TanqueStudio
//
//  Score this clip, phase 2: the YuE2 source (Docs/yue2-score-clip-spec.md).
//  Asks YuE2 Studio for an instrumental, files it as a take on the clip's track
//  in the "Tanque Studio scores" project, and cuts an excerpt the clip's length.
//  YuE2 jobs and songs are never deleted from here.
//

import SwiftUI

@MainActor
@Observable
final class YuE2ScoreModel {

    /// A finished score, decoded and ready to cut.
    struct Song {
        let job: YuE2Job
        let stereo: ScoreFitter.Stereo
        var seconds: Double { Double(stereo.count) / ScoreFitter.sampleRate }
    }

    /// Where the model keeps the scores project id, so tests never touch
    /// `AppSettings.shared`.
    struct Store {
        var address: String
        var projectID: String
        var saveProjectID: (String) -> Void

        @MainActor static var live: Store {
            let settings = AppSettings.shared
            return Store(address: settings.yue2BaseURL,
                         projectID: settings.yue2ScoresProjectID,
                         saveProjectID: { settings.yue2ScoresProjectID = $0 })
        }
    }

    static let styleOperationID = "08-clip-to-score-style"

    let clipDuration: Double
    let clipPrompt: String
    /// The clip's track in the scores project: one per clip, each score a take.
    let trackName: String

    var style = ""
    /// Blank lets YuE2 pick; the seed it used is recorded either way.
    var seedText = ""
    /// Where the excerpt starts in the song, in seconds.
    var start = 0.0

    private(set) var song: Song?
    private(set) var error: String?
    private(set) var notice: String?

    // A running job.
    private(set) var isWorking = false
    private(set) var workLabel = ""
    private(set) var workStarted: Date?
    private(set) var runningJobID: String?
    private(set) var queuePosition: Int?
    private(set) var stage: String?
    private(set) var fraction: Double?

    // Use an existing score.
    private(set) var existing: [YuE2Job] = []
    private(set) var isLoadingExisting = false
    private(set) var hasLoadedExisting = false

    // ✨
    private(set) var isDrafting = false
    private(set) var draftError: String?

    private var store: Store
    private let makeClient: (String) -> YuE2Client?
    private var task: Task<Void, Never>?

    init(clipDuration: Double, clipPrompt: String, trackName: String,
         store: Store? = nil,
         makeClient: @escaping (String) -> YuE2Client? = { YuE2Client.url(from: $0).map { YuE2Client(baseURL: $0) } }) {
        self.clipDuration = clipDuration
        self.clipPrompt = clipPrompt
        self.trackName = trackName
        self.store = store ?? .live
        self.makeClient = makeClient
    }

    var address: String { YuE2Client.url(from: store.address)?.absoluteString ?? store.address }

    var pinnedSeed: Int? { Int(seedText.trimmingCharacters(in: .whitespaces)) }

    var canGenerate: Bool {
        !isWorking && !style.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (seedText.trimmingCharacters(in: .whitespaces).isEmpty || pinnedSeed != nil)
    }

    // MARK: — Generate

    func generate() {
        guard canGenerate, let client = client() else { return }
        let style = self.style.trimmingCharacters(in: .whitespacesAndNewlines)
        let seed = pinnedSeed
        begin("Filing in \(YuE2Client.scoresProjectName)…")
        task = Task {
            do {
                let project = try await client.scoresProject(cachedID: store.projectID)
                if project.id != store.projectID {
                    store.projectID = project.id
                    store.saveProjectID(project.id)
                }
                let track = try await client.scoreTrack(projectID: project.id, name: trackName)
                workLabel = "Submitting…"
                let job = try await client.submitScore(style: style, seed: seed, trackID: track.id, title: nil)
                runningJobID = job.id
                queuePosition = job.position.flatMap { $0 > 0 ? $0 : nil }
                workLabel = queuePosition == nil ? "Starting…" : "Queued"
                let finished = try await client.waitUntilFinished(job.id, onProgress: { progress in
                    Task { @MainActor in self.show(progress) }
                }, onPosition: { position in
                    Task { @MainActor in self.queuePosition = position > 0 ? position : nil }
                })
                runningJobID = nil
                guard finished.hasAudio else {
                    finish(error: "YuE2 job \(Self.short(finished.id)) ended \(finished.status)"
                           + (finished.error.map { ": \($0)" } ?? "."))
                    return
                }
                try await load(finished, from: client)
            } catch {
                // A cancelled URLSession request throws URLError, not CancellationError.
                if error is CancellationError || Task.isCancelled { finish() }
                else { finish(error: error.localizedDescription) }
            }
        }
    }

    /// Cancels the YuE2 job as well as the wait for it.
    func cancelJob() {
        let id = runningJobID
        task?.cancel()
        task = nil
        finish(notice: id.map { "Cancelled YuE2 job \(Self.short($0))." })
        guard let id, let client = client() else { return }
        Task { _ = try? await client.cancel(id) }
    }

    /// Stops waiting but leaves the job running in YuE2. Its score turns up
    /// under Use an existing score once it's done.
    func stopWaiting() {
        task?.cancel()
        task = nil
    }

    // MARK: — Use an existing score

    func loadExisting() {
        guard !isLoadingExisting, let client = client() else { return }
        isLoadingExisting = true
        error = nil
        Task {
            defer { isLoadingExisting = false; hasLoadedExisting = true }
            do {
                let project = try await client.scoresProject(cachedID: store.projectID)
                if project.id != store.projectID {
                    store.projectID = project.id
                    store.saveProjectID(project.id)
                }
                existing = try await client.finishedScores(projectID: project.id).filter(\.hasAudio)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    func use(_ job: YuE2Job) {
        guard !isWorking, let client = client() else { return }
        begin("Downloading job \(Self.short(job.id))…")
        task = Task {
            do { try await load(job, from: client) }
            catch {
                if error is CancellationError || Task.isCancelled { finish() }
                else { finish(error: error.localizedDescription) }
            }
        }
    }

    /// For tests: a decoded song without a server.
    func setSong(_ song: Song) {
        self.song = song
        start = 0
    }

    private func load(_ job: YuE2Job, from client: YuE2Client) async throws {
        workLabel = "Downloading…"
        let flac = try await client.audioFLAC(job.id)
        workLabel = "Decoding…"
        let stereo = try await Task.detached(priority: .userInitiated) {
            try ScoreFitter.decode(wav: flac)
        }.value
        try Task.checkCancellation()
        song = Song(job: job, stereo: stereo)
        if let style = job.params?.style, self.style.isEmpty { self.style = style }
        start = 0
        finish()
    }

    // MARK: — ✨ Draft the style from the clip's prompt

    func draftStyle() {
        guard !isDrafting else { return }
        let input = clipPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else {
            draftError = "This clip has no prompt to draft from."
            return
        }
        guard let operation = LLMOperationLoader.operation(id: Self.styleOperationID) else {
            draftError = "The Clip → Score Style operation is missing from the LLM Operations folder and the app bundle."
            return
        }
        let settings = AppSettings.shared
        let model = settings.llmModelName.trimmingCharacters(in: .whitespaces)
        guard !model.isEmpty else {
            draftError = "No LLM model is set. Choose one in Settings → LLM."
            return
        }
        isDrafting = true
        draftError = nil
        Task {
            defer { isDrafting = false }
            do {
                let raw = try await LLMService.runOperation(
                    systemPrompt: operation.systemPrompt, input: input, model: model,
                    baseURL: settings.llmEffectiveBaseURL, provider: settings.llmProvider,
                    apiKey: settings.llmAPIKey)
                let line = PromptComposition.cleanedProse(raw)
                guard !line.isEmpty else { draftError = "\(model) returned an empty reply."; return }
                style = line
            } catch {
                draftError = "\(model) at \(settings.llmEffectiveBaseURL): \(error.localizedDescription)"
            }
        }
    }

    // MARK: — The excerpt

    /// The latest start that still gives a full-length excerpt.
    var latestStart: Double { max(0, (song?.seconds ?? 0) - clipDuration) }

    var effectiveStart: Double {
        ScoreFitter.excerptStart(songSeconds: song?.seconds ?? 0, start: start, duration: clipDuration)
    }

    func nudge(by seconds: Double) {
        start = min(max(0, effectiveStart + seconds), latestStart)
    }

    func excerpt() -> ScoreFitter.Stereo? {
        guard let song else { return nil }
        return ScoreFitter.excerpt(of: song.stereo, start: effectiveStart, duration: clipDuration)
    }

    /// "YuE2 score (job c7f1c2c1, 0:42–0:50)".
    var label: String {
        guard let song else { return "no YuE2 score yet" }
        let from = effectiveStart
        return "YuE2 score (job \(Self.short(song.job.id)), \(Self.clock(from))–\(Self.clock(from + clipDuration)))"
    }

    /// What goes in the movie's metadata, so the score can be found and re-cut.
    var record: [String: Any] {
        guard let song else { return [:] }
        var record: [String: Any] = [
            "source": "yue2",
            "jobID": song.job.id,
            "seed": song.job.seed,
            "start": (effectiveStart * 1000).rounded() / 1000,
            "duration": (clipDuration * 1000).rounded() / 1000,
            "server": address,
        ]
        if let style = song.job.params?.style { record["style"] = style }
        if let title = song.job.title { record["title"] = title }
        return record
    }

    // MARK: — Helpers

    static func short(_ id: String) -> String { String(id.prefix(8)) }

    static func clock(_ seconds: Double) -> String {
        let tenths = Int((max(0, seconds) * 10).rounded())
        let whole = tenths / 10
        let frac = tenths % 10
        return String(format: "%d:%02d", whole / 60, whole % 60) + (frac == 0 ? "" : ".\(frac)")
    }

    private func client() -> YuE2Client? {
        guard let client = makeClient(store.address) else {
            error = "“\(store.address)” isn’t an address YuE2 Studio can be reached at. Check Settings → Audio."
            return nil
        }
        return client
    }

    private func begin(_ label: String) {
        isWorking = true
        workLabel = label
        workStarted = Date()
        error = nil
        notice = nil
        stage = nil
        fraction = nil
        queuePosition = nil
    }

    private func finish(error: String? = nil, notice: String? = nil) {
        isWorking = false
        runningJobID = nil
        queuePosition = nil
        stage = nil
        fraction = nil
        workStarted = nil
        self.error = error
        if let notice { self.notice = notice }
    }

    /// Only `stage` events say where the job is; the stream also carries
    /// `token` and `abc` (the score being planned) events with no stage, which
    /// must not blank the line.
    func show(_ progress: YuE2Progress) {
        guard isWorking, progress.type == "stage" else { return }
        queuePosition = nil
        workLabel = "Generating"
        var text = progress.label ?? progress.stage ?? "working"
        if let completed = progress.completed, let total = progress.total, total > 0 {
            fraction = min(1, Double(completed) / Double(total))
        } else {
            fraction = nil
            if let completed = progress.completed, let unit = progress.unit { text += " · \(completed) \(unit)" }
        }
        stage = text
    }
}

// MARK: - The YuE2 side of the sheet

struct ScoreClipYuE2Section: View {
    @Bindable var model: YuE2ScoreModel
    @State private var showExisting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            styleSection
            if model.isWorking { progressSection }
            if let error = model.error {
                Text(error).font(TanqueDS.Font.mono(10.5)).foregroundStyle(DashboardDS.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            } else if let notice = model.notice {
                Text(notice).font(TanqueDS.Font.mono(10.5)).foregroundStyle(DashboardDS.muted2)
            }
            if model.song != nil { excerptSection }
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(TanqueDS.Font.mono(10)).tracking(1.0).foregroundStyle(DashboardDS.muted)
    }

    private var styleSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                sectionTitle("STYLE")
                Spacer()
                Button {
                    model.draftStyle()
                } label: {
                    Label(model.isDrafting ? "Drafting…" : "Draft from prompt", systemImage: "sparkles")
                }
                .buttonStyle(.borderless)
                .font(TanqueDS.Font.mono(10.5))
                .foregroundStyle(DashboardDS.brass)
                .disabled(model.isDrafting || model.isWorking || model.clipPrompt.isEmpty)
                // A borderless button tinted with foregroundStyle doesn't dim itself.
                .opacity(model.isDrafting || model.isWorking || model.clipPrompt.isEmpty ? 0.45 : 1)
                .help("Ask the LLM in Settings → LLM for a music style that suits this clip’s prompt.")
            }
            TextField("ambient synth pad, slow, warm, instrumental, 70 BPM", text: $model.style, axis: .vertical)
                .textFieldStyle(.plain)
                .font(TanqueDS.Font.mono(11.5))
                .lineLimit(2...4)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 6).fill(DashboardDS.surf1))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(DashboardDS.border, lineWidth: 1))
                .disabled(model.isWorking)
            if let draftError = model.draftError {
                Text(draftError).font(TanqueDS.Font.mono(10.5)).foregroundStyle(DashboardDS.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Text("Seed").font(TanqueDS.Font.mono(11)).foregroundStyle(DashboardDS.muted2)
                TextField("random", text: $model.seedText)
                    .textFieldStyle(.plain)
                    .font(TanqueDS.Font.mono(11.5))
                    .frame(width: 110)
                    .padding(.horizontal, 6).padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 5).fill(DashboardDS.surf1))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(DashboardDS.border, lineWidth: 1))
                    .disabled(model.isWorking)
                Spacer()
                Button("Use an existing score…") {
                    showExisting = true
                    model.loadExisting()
                }
                .buttonStyle(ScoreButtonStyle())
                .disabled(model.isWorking)
                .popover(isPresented: $showExisting, arrowEdge: .bottom) { existingList }
                Button("Generate") { model.generate() }
                    .buttonStyle(ScoreButtonStyle())
                    .disabled(!model.canGenerate)
                    .help("A new instrumental from YuE2 Studio, filed as a take on this clip’s track. Non-commercial use only (CC BY-NC 4.0).")
            }
        }
    }

    private var progressSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            // TimelineView, not a repeatForever animation, which once slid a
            // whole sheet: this redraws once a second and animates nothing.
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let elapsed = model.workStarted.map { Int(context.date.timeIntervalSince($0)) } ?? 0
                HStack(spacing: 8) {
                    Text(statusLine).font(TanqueDS.Font.mono(11))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .layoutPriority(1)
                    Spacer(minLength: 0)
                    Text(String(format: "%d:%02d", elapsed / 60, elapsed % 60))
                        .font(TanqueDS.Font.mono(11)).foregroundStyle(DashboardDS.muted2)
                        .fixedSize()
                    if model.runningJobID != nil {
                        Button("Cancel Job") { model.cancelJob() }
                            .buttonStyle(ScoreButtonStyle())
                            .fixedSize()
                            .help("Cancels the job in YuE2 Studio.")
                    }
                }
            }
            if let fraction = model.fraction {
                ProgressView(value: fraction).tint(DashboardDS.brass)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(DashboardDS.surf1))
    }

    private var statusLine: String {
        var text = model.workLabel
        if let position = model.queuePosition { text += " — \(position) ahead in YuE2’s queue" }
        if let stage = model.stage { text += ": \(stage)" }
        if let id = model.runningJobID { text += " (job \(YuE2ScoreModel.short(id)))" }
        return text
    }

    private var excerptSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("EXCERPT")
            if let song = model.song {
                Text("Job \(YuE2ScoreModel.short(song.job.id)) · seed \(song.job.seed) · "
                     + YuE2ScoreModel.clock(song.seconds) + " long")
                    .font(TanqueDS.Font.mono(10.5)).foregroundStyle(DashboardDS.muted2)
                    .textSelection(.enabled)
            }
            HStack(spacing: 10) {
                Stepper(value: $model.start, in: 0...max(0, model.latestStart), step: 1) {
                    Text("From \(YuE2ScoreModel.clock(model.effectiveStart)) to "
                         + YuE2ScoreModel.clock(model.effectiveStart + model.clipDuration))
                        .font(TanqueDS.Font.mono(11.5))
                }
                .disabled(model.latestStart <= 0)
                Button("+5 s") { model.nudge(by: 5) }
                    .buttonStyle(ScoreButtonStyle())
                    .disabled(model.effectiveStart >= model.latestStart)
                    .help("YuE2 songs open with a quiet intro; skip ahead.")
                Spacer(minLength: 0)
            }
            if model.latestStart <= 0, let song = model.song, song.seconds < model.clipDuration {
                Text("The song is shorter than the clip, so the end is silent.")
                    .font(TanqueDS.Font.mono(10.5)).foregroundStyle(DashboardDS.orange)
            }
        }
    }

    private var existingList: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.isLoadingExisting {
                Text("Loading…").foregroundStyle(DashboardDS.muted2).padding()
            } else if model.existing.isEmpty {
                Text(model.hasLoadedExisting && model.error == nil
                     ? "No finished scores in \(YuE2Client.scoresProjectName) yet."
                     : (model.error ?? "Loading…"))
                    .foregroundStyle(DashboardDS.muted2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(model.existing) { job in
                            Button {
                                showExisting = false
                                model.use(job)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(job.params?.style ?? job.title ?? job.id).lineLimit(2)
                                        .font(TanqueDS.Font.mono(11))
                                    Text([job.take?.trackName, "seed \(job.seed)",
                                          job.timing?.audioSeconds.map { YuE2ScoreModel.clock($0) },
                                          YuE2ScoreModel.short(job.id)]
                                        .compactMap { $0 }.joined(separator: " · "))
                                        .font(TanqueDS.Font.mono(10)).foregroundStyle(DashboardDS.muted2)
                                        .lineLimit(1).truncationMode(.middle)
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .padding(.horizontal, 12)
                            .frame(height: Self.rowHeight)
                            Divider()
                        }
                    }
                }
                // A ScrollView in a popover has no height of its own and collapses
                // to one row: size it to the rows, up to five.
                .frame(height: min(5, CGFloat(model.existing.count)) * (Self.rowHeight + 1))
            }
        }
        .frame(width: 380)
        .foregroundStyle(DashboardDS.text)
        .background(DashboardDS.bg)
        // A popover is its own window: it doesn't inherit the sheet's light scheme.
        .preferredColorScheme(.light)
    }

    private static let rowHeight: CGFloat = 58
}
