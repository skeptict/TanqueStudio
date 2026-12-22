//
//  RenderLedgerView.swift
//  TanqueStudio
//
//  Labs → Ledger: every render from every surface, asked vs got, newest first.
//

import SwiftUI
import AppKit

struct RenderLedgerView: View {
    var ledger: RenderLedger = .shared
    /// Opens the surface a row came from.
    let onGoTo: (RenderSurface) -> Void
    /// Loads a row's prompt and config into Generate and goes there.
    let onSendToGenerate: (LedgerRow) -> Void

    enum Filter: Hashable { case all, flagged, running }

    @State private var filter: Filter = .all
    @State private var selection: UUID?
    @State private var copiedNote: String?

    /// `ledger` defaults inside the body, not in the signature: a default argument is
    /// evaluated outside the main actor, where `RenderLedger.shared` can't be read.
    init(ledger: RenderLedger? = nil, initialSelection: UUID? = nil,
         onGoTo: @escaping (RenderSurface) -> Void,
         onSendToGenerate: @escaping (LedgerRow) -> Void) {
        self.ledger = ledger ?? .shared
        self.onGoTo = onGoTo
        self.onSendToGenerate = onSendToGenerate
        _selection = State(initialValue: initialSelection)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Rectangle().fill(DashboardDS.border).frame(height: 1)
            HStack(alignment: .top, spacing: 0) {
                table
                if let row = selectedRow {
                    Rectangle().fill(DashboardDS.border).frame(width: 1)
                    detail(row)
                        .frame(width: 280)
                }
            }
        }
        .background(DashboardDS.bg)
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(DashboardDS.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 40)
        .padding(.bottom, 24)
        // Flags shown here are no longer news for the top bar's activity strip.
        .onAppear { ledger.markAttentionSeen() }
        .onDisappear { ledger.markAttentionSeen() }
    }

    // MARK: Data

    private var flaggedCount: Int { ledger.rows.filter { $0.verdict.status.needsAttention }.count }

    private var visibleRows: [LedgerRow] {
        switch filter {
        case .all:     return ledger.rows
        case .flagged: return ledger.rows.filter { $0.verdict.status.needsAttention }
        case .running: return []
        }
    }

    private var visibleLive: [LiveRender] { filter == .flagged ? [] : ledger.live }

    /// The stage bar gives way to the detail panel, which lists every stage anyway —
    /// so the table still fits the narrowest window the other Labs tabs allow.
    private var showStages: Bool { selectedRow == nil }

    private var selectedRow: LedgerRow? {
        guard let selection else { return nil }
        return ledger.rows.first { $0.id == selection }
    }

    /// Rows grouped by calendar day, newest day first.
    private var days: [(day: Date, rows: [LedgerRow])] {
        let cal = Calendar.current
        var out: [(Date, [LedgerRow])] = []
        for row in visibleRows {
            let day = cal.startOfDay(for: row.startedAt)
            if let last = out.last, last.0 == day { out[out.count - 1].1.append(row) } else { out.append((day, [row])) }
        }
        return out
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            Text("Render ledger")
                .font(TanqueDS.Font.monoSemiBold(14))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(DashboardDS.text)
                .padding(.trailing, 6)
            chip("All", .all, count: nil)
            chip("Flagged", .flagged, count: flaggedCount)
            chip("Running", .running, count: ledger.live.count)
            Spacer()
            Text("every render from every surface · newest first")
                .font(TanqueDS.Font.mono(10.5))
                .foregroundStyle(DashboardDS.muted)
                .lineLimit(1)
            Button("Open Request Log") { RequestLogger.shared.openLog() }
                .buttonStyle(DashboardGhostButtonStyle())
                .fixedSize()
                .help("The raw request, stage and stall log behind these rows")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(DashboardDS.surf1)
    }

    private func chip(_ title: String, _ value: Filter, count: Int?) -> some View {
        let on = filter == value
        let text = count.map { "\(title) · \($0)" } ?? title
        return Button { filter = value } label: {
            Text(text)
                .font(TanqueDS.Font.mono(11))
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(on ? DashboardDS.brassSubtle : DashboardDS.surf2, in: Capsule())
                .overlay(Capsule().strokeBorder(on ? DashboardDS.brass : DashboardDS.border, lineWidth: 1))
                .foregroundStyle(on ? DashboardDS.brass : DashboardDS.muted2)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(count.map { "\(title), \($0)" } ?? title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Table

    private var table: some View {
        VStack(spacing: 0) {
            LedgerColumns(when: "When", from: "From", asked: "Asked", askedDetails: nil, got: "Got",
                          stages: AnyView(Text("Stages")), status: "Status", statusColor: DashboardDS.muted,
                          showStages: showStages)
                .font(TanqueDS.Font.mono(10.5))
                .foregroundStyle(DashboardDS.muted)
                .padding(.vertical, 7)
                .accessibilityHidden(true)
            Rectangle().fill(DashboardDS.border).frame(height: 1)

            if visibleLive.isEmpty && visibleRows.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if !visibleLive.isEmpty {
                            TimelineView(.periodic(from: .now, by: 1)) { context in
                                VStack(spacing: 0) {
                                    ForEach(visibleLive) { entry in
                                        LiveLedgerRow(entry: entry, now: context.date, showStages: showStages)
                                    }
                                }
                            }
                        }
                        ForEach(days, id: \.day) { group in
                            dayHeader(group.day, count: group.rows.count)
                            ForEach(group.rows) { row in
                                rowButton(row)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Text(filter == .all ? "No renders recorded yet"
                 : filter == .flagged ? "Nothing flagged" : "Nothing running")
                .font(TanqueDS.Font.monoSemiBold(12))
                .foregroundStyle(DashboardDS.muted2)
            Text("Every render from Generate, the Render Queue, StoryFlow, Story Studio and the Style Browser lands here.")
                .font(TanqueDS.Font.mono(11))
                .foregroundStyle(DashboardDS.muted)
                .multilineTextAlignment(.center)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func dayHeader(_ day: Date, count: Int) -> some View {
        Text(Self.dayLabel(day) + " · \(count)")
            .font(TanqueDS.Font.mono(10))
            .tracking(0.8)
            .foregroundStyle(DashboardDS.muted)
            .padding(.horizontal, 14)
            .padding(.top, 10).padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func rowButton(_ row: LedgerRow) -> some View {
        let verdict = row.verdict
        let selected = row.id == selection
        return Button {
            selection = selected ? nil : row.id
            copiedNote = nil
        } label: {
            LedgerColumns(
                when: Self.timeLabel(row.startedAt),
                from: row.label,
                asked: RenderLedgerFormat.modelName(row.asked.model),
                askedDetails: RenderLedgerFormat.askedDetails(row.asked),
                got: RenderLedgerFormat.got(row.outcome, asked: row.asked),
                stages: AnyView(StageBar(spans: row.stages, total: row.duration)),
                status: verdict.summary,
                // Not green when it depends on a setting nothing here can see.
                statusColor: verdict.dependsOnBridge && verdict.status == .ok
                    ? DashboardDS.muted2 : Self.color(for: verdict.status),
                showStages: showStages)
            .font(TanqueDS.Font.mono(11))
            .foregroundStyle(DashboardDS.text)
            .padding(.vertical, 7)
            .background(selected ? DashboardDS.brassSubtle
                        : verdict.status.needsAttention ? DashboardDS.orange.opacity(0.09) : .clear)
            .overlay(alignment: .leading) {
                if selected { DashboardDS.brass.frame(width: 3) }
            }
            .overlay(alignment: .bottom) { Rectangle().fill(DashboardDS.border).frame(height: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.dashboardPlain)
        .help(row.asked.model)
        // On the Button itself: wrapping it in a new accessibility element
        // (`children: .ignore`) drops the press action, and VoiceOver can't open the row.
        .accessibilityLabel(Self.spoken(row, verdict: verdict))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint("Shows details")
    }

    // MARK: Detail

    private func detail(_ row: LedgerRow) -> some View {
        let verdict = row.verdict
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.label.uppercased())
                        .font(TanqueDS.Font.mono(10)).tracking(0.8)
                        .foregroundStyle(DashboardDS.muted)
                    Text(row.startedAt.formatted(date: .abbreviated, time: .standard))
                        .font(TanqueDS.Font.mono(10.5))
                        .foregroundStyle(DashboardDS.muted2)
                }

                LedgerThumbnail(url: ledger.thumbnailURL(for: row))

                Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 8) {
                    GridRow {
                        fact("Asked", RenderLedgerFormat.asked(row.asked))
                        fact("Got", RenderLedgerFormat.got(row.outcome, asked: row.asked),
                             color: verdict.status == .ok ? (verdict.dependsOnBridge ? DashboardDS.muted2 : DashboardDS.green)
                                 : verdict.status == .cancelled ? DashboardDS.muted2 : DashboardDS.orange)
                    }
                    GridRow {
                        fact("Server", row.presetName.map { "\($0) (\(row.server))" } ?? row.server)
                        fact("Took", RenderLedgerFormat.duration(row.duration))
                    }
                }

                if !verdict.flags.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(verdict.flags.enumerated()), id: \.offset) { _, flag in
                            Text(flag.text)
                                .font(TanqueDS.Font.mono(11))
                                .foregroundStyle(DashboardDS.text)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DashboardDS.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Flagged: " + verdict.flags.map(\.text).joined(separator: " "))
                }
                ForEach(verdict.notes, id: \.self) { note in
                    Text(note).font(TanqueDS.Font.mono(10.5)).foregroundStyle(DashboardDS.muted2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !row.stages.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        label("Stages")
                        ForEach(Array(row.stages.enumerated()), id: \.offset) { _, span in
                            HStack {
                                Text(RenderStageName.words(span.name) + (span.events > 1 ? " ×\(span.events)" : ""))
                                Spacer()
                                Text(RenderLedgerFormat.duration(span.duration))
                            }
                            .font(TanqueDS.Font.mono(10.5))
                            .foregroundStyle(DashboardDS.muted2)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }

                if !row.prompt.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        label("Prompt")
                        Text(row.prompt)
                            .font(TanqueDS.Font.mono(10.5))
                            .foregroundStyle(DashboardDS.muted2)
                            .lineLimit(4)
                            .help(row.prompt)
                    }
                }
                if row.asked.hasSource {
                    Text("Made from a source image\(row.asked.hasMask ? " and mask" : ""), which the ledger doesn't keep. "
                         + "Send to Generate loads the settings only.")
                        .font(TanqueDS.Font.mono(10)).foregroundStyle(DashboardDS.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(spacing: 6) {
                    Button("Reveal Output in Finder") {
                        if let path = row.outputs.first { RenderLedger.revealOutput(path) }
                    }
                    .disabled(row.outputs.isEmpty)
                    .help(row.outputs.first ?? "Nothing was saved from this render")
                    Button("Send to Generate") { onSendToGenerate(row) }
                        .help("Replaces Generate's prompt and settings with this render's")
                    Button("Copy Config for Draw Things") {
                        copiedNote = DTConfigClipboard.copyPanelConfig(RenderLedger.config(for: row)).message
                    }
                    if row.surface != .other {
                        Button("Go to \(Self.surfaceDestination(row.surface))") { onGoTo(row.surface) }
                    }
                }
                .buttonStyle(DashboardGhostButtonStyle())
                if let copiedNote {
                    Text(copiedNote).font(TanqueDS.Font.mono(10.5)).foregroundStyle(DashboardDS.green)
                }
            }
            .padding(16)
        }
        .background(DashboardDS.surf1)
    }

    private func label(_ text: String) -> some View {
        Text(text.uppercased())
            .font(TanqueDS.Font.mono(9.5)).tracking(0.8)
            .foregroundStyle(DashboardDS.muted)
    }

    private func fact(_ title: String, _ value: String, color: Color = DashboardDS.text) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            label(title)
            Text(value)
                .font(TanqueDS.Font.mono(11))
                .foregroundStyle(color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: Words

    static func color(for status: RenderStatus) -> Color {
        switch status {
        case .ok:        return DashboardDS.green
        case .flagged:   return DashboardDS.orange
        case .failed:    return DashboardDS.red
        case .cancelled: return DashboardDS.muted
        case .running:   return DashboardDS.brass
        }
    }

    static func surfaceDestination(_ surface: RenderSurface) -> String {
        switch surface {
        case .generate, .inpaint: return "Generate"
        default:                  return surface.displayName
        }
    }

    private static func timeLabel(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    private static func dayLabel(_ day: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return "TODAY" }
        if cal.isDateInYesterday(day) { return "YESTERDAY" }
        return day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()).uppercased()
    }

    static func spoken(_ row: LedgerRow, verdict: RenderVerdict) -> String {
        "\(row.label), \(timeLabel(row.startedAt)). Asked \(RenderLedgerFormat.asked(row.asked)). "
        + "Got \(RenderLedgerFormat.got(row.outcome, asked: row.asked)). "
        + "\(verdict.summary). Took \(RenderLedgerFormat.duration(row.duration))."
    }
}

// MARK: - Pieces

/// The six columns, shared by the header and every row so they line up.
private struct LedgerColumns: View {
    let when: String
    let from: String
    let asked: String
    /// Shown whole after `asked`, which truncates first.
    let askedDetails: String?
    let got: String
    let stages: AnyView
    let status: String
    let statusColor: Color
    var showStages = true

    var body: some View {
        HStack(spacing: 10) {
            Text(when).lineLimit(1).frame(width: 60, alignment: .leading)
            Text(from).foregroundStyle(DashboardDS.brass).lineLimit(1).truncationMode(.middle)
                .frame(minWidth: 80, maxWidth: .infinity, alignment: .leading)
            // Size, frames and steps get their room first; the model name takes what's left.
            HStack(spacing: 0) {
                if let askedDetails {
                    Text(asked).lineLimit(1).truncationMode(.tail)
                        .frame(minWidth: 22, alignment: .leading)
                    Text(" · ").fixedSize()
                    Text(askedDetails).lineLimit(1).truncationMode(.tail).layoutPriority(1)
                } else {
                    Text(asked).lineLimit(1)
                }
            }
            .frame(minWidth: 100, maxWidth: .infinity, alignment: .leading)
            Text(got).lineLimit(1).truncationMode(.tail)
                .frame(minWidth: 90, maxWidth: .infinity, alignment: .leading)
            if showStages {
                stages.frame(width: 120, alignment: .leading)
            }
            Text(status).foregroundStyle(statusColor).lineLimit(1)
                .frame(width: 126, alignment: .leading)
        }
        .padding(.horizontal, 14)
    }
}

/// Before sampling · sampling · after, sized by time, with the total beside it.
private struct StageBar: View {
    let spans: [StageSpan]
    let total: Double

    var body: some View {
        let parts = Self.split(spans)
        let sum = max(parts.pre + parts.sampling + parts.post, 0.001)
        HStack(spacing: 6) {
            GeometryReader { geo in
                HStack(spacing: 0) {
                    DashboardDS.muted.frame(width: geo.size.width * parts.pre / sum)
                    DashboardDS.brass.frame(width: geo.size.width * parts.sampling / sum)
                    DashboardDS.muted2.frame(width: geo.size.width * parts.post / sum)
                }
            }
            .frame(width: 54, height: 5)
            .background(DashboardDS.surf3)
            .clipShape(RoundedRectangle(cornerRadius: 2.5))
            Text(RenderLedgerFormat.duration(total))
                .font(TanqueDS.Font.mono(10))
                .foregroundStyle(DashboardDS.muted2)
        }
        .accessibilityHidden(true)
    }

    static func split(_ spans: [StageSpan]) -> (pre: Double, sampling: Double, post: Double) {
        guard let firstSampling = spans.firstIndex(where: { RenderStageName.isSampling($0.name) }) else {
            return (spans.reduce(0) { $0 + $1.duration }, 0, 0)
        }
        var pre = 0.0, sampling = 0.0, post = 0.0
        for (i, span) in spans.enumerated() {
            if i < firstSampling { pre += span.duration }
            else if RenderStageName.isSampling(span.name) { sampling += span.duration }
            else { post += span.duration }
        }
        return (pre, sampling, post)
    }
}

/// A render still in flight, ticking once a second.
private struct LiveLedgerRow: View {
    let entry: LiveRender
    let now: Date
    let showStages: Bool

    var body: some View {
        let elapsed = now.timeIntervalSince(entry.startedAt)
        LedgerColumns(
            when: "now",
            from: entry.ticket.label,
            asked: RenderLedgerFormat.modelName(entry.asked.model),
            askedDetails: RenderLedgerFormat.askedDetails(entry.asked),
            got: stageText,
            stages: AnyView(StageBar(spans: entry.closedSpans(at: now), total: elapsed)),
            status: "running",
            statusColor: DashboardDS.brass,
            showStages: showStages)
        .font(TanqueDS.Font.mono(11))
        .foregroundStyle(DashboardDS.text)
        .padding(.vertical, 7)
        .background(DashboardDS.brassSubtle.opacity(0.6))
        .overlay(alignment: .bottom) { Rectangle().fill(DashboardDS.border).frame(height: 1) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(entry.ticket.label), running. \(stageText). "
                            + "\(RenderLedgerFormat.duration(elapsed)) so far.")
    }

    private var stageText: String {
        let words = RenderStageName.words(entry.stage)
        if RenderStageName.isSampling(entry.stage), let step = entry.step {
            return entry.stage == "sampling" ? "\(words) \(step)/\(entry.asked.steps)" : "\(words) \(step)"
        }
        return words
    }
}

/// Loads its thumbnail once per row, not on every redraw of the panel.
private struct LedgerThumbnail: View {
    let url: URL?
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8).fill(DashboardDS.surf2)
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .padding(4)
            } else {
                Text(url == nil ? "no image" : "")
                    .font(TanqueDS.Font.mono(10.5))
                    .foregroundStyle(DashboardDS.muted)
            }
        }
        .frame(height: 170)
        .task(id: url) { image = url.flatMap { NSImage(contentsOf: $0) } }
        .accessibilityLabel(image == nil ? "No image" : "Output thumbnail")
    }
}
