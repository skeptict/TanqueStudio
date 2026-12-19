//
//  ActivityStripView.swift
//  TanqueStudio
//
//  The top bar's render activity: what's rendering anywhere in the app, what's
//  queued behind it, and anything flagged since the Ledger was last shown.
//  Idle, it draws nothing, so the top bar looks exactly as it did before.
//
//  It gives up detail before width: the window's minimum size comes from its
//  content, so a strip that wouldn't shrink would widen the window mid-render.
//

import SwiftUI

struct ActivityStripView: View {
    let ledger: RenderLedger
    let onOpenLedger: () -> Void

    @State private var showPopover = false

    /// `ledger` defaults inside the body: a default argument is evaluated outside
    /// the main actor, where `RenderLedger.shared` can't be read.
    init(ledger: RenderLedger? = nil, onOpenLedger: @escaping () -> Void) {
        self.ledger = ledger ?? .shared
        self.onOpenLedger = onOpenLedger
    }

    var body: some View {
        let summary = RenderActivitySummary(remaining: ledger.live.map(\.ticket.remaining),
                                            flagged: ledger.unseenAttention.count)
        if summary.isVisible {
            Button { showPopover.toggle() } label: {
                // Ticks only while something runs; flagged-only has nothing to update.
                if let first = ledger.live.first {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        StripLabel(summary: summary, timing: timing(first, at: context.date))
                    }
                } else {
                    StripLabel(summary: summary, timing: nil)
                }
            }
            .buttonStyle(.dashboardPlain)
            .popover(isPresented: $showPopover, arrowEdge: .bottom) {
                ActivityPopover(ledger: ledger) {
                    showPopover = false
                    onOpenLedger()
                }
            }
            .help("\(summary.spoken). Click for details.")
            .accessibilityLabel(summary.spoken)
            .accessibilityHint("Shows render activity")
        }
    }

    private func timing(_ entry: LiveRender, at date: Date) -> StripLabel.Timing {
        let progress = entry.progress(at: date)
        let history = RenderHistory.matching(entry.historyKey, in: ledger.rows)
        let estimate = RenderETA.estimate(progress, history: history)
        return StripLabel.Timing(
            fraction: RenderETA.fraction(progress, history: history, askedSteps: entry.asked.steps),
            time: RenderETA.shortWords(estimate, elapsed: progress.elapsed),
            brief: RenderETA.briefWords(estimate, elapsed: progress.elapsed))
    }
}

// MARK: - Collapsed

private struct StripLabel: View {
    struct Timing {
        var fraction: Double
        /// "7s left"
        var time: String
        /// "~7s"
        var brief: String
    }

    let summary: RenderActivitySummary
    let timing: Timing?

    var body: some View {
        // Widest first. The top bar's free space is often only 120 to 170 points,
        // so detail goes in order of least use: the queued count, then the bar's
        // words, then the words themselves. The last form is a dot, a number and a
        // flag, which keeps the strip's minimum width, and so the window's, tiny.
        ViewThatFits(in: .horizontal) {
            words(queued: true, bar: true)
            words(queued: true, bar: false)
            words(queued: false, bar: true)
            words(queued: false, bar: false)
            numbers(bar: true, time: true)
            numbers(bar: false, time: true)
            numbers(bar: false, time: false)
        }
        .font(TanqueDS.Font.mono(10.5))
        .lineLimit(1)
        .contentShape(Rectangle())
    }

    private var dotColor: Color { summary.running > 0 ? DashboardDS.brass : DashboardDS.orange }

    private var dot: some View { Circle().fill(dotColor).frame(width: 6, height: 6) }

    private func separator() -> some View { Text("·").foregroundStyle(DashboardDS.muted) }

    /// "● 1 running · 2 queued ▬▬ 7s left · 1 flagged", or parts of it.
    private func words(queued: Bool, bar: Bool) -> some View {
        HStack(spacing: 6) {
            dot
            if let activity = queued ? summary.activityText : summary.runningText {
                Text(activity).foregroundStyle(DashboardDS.muted2)
            }
            if let timing {
                if bar { ActivityBar(fraction: timing.fraction).frame(width: 40) } else { separator() }
                Text(timing.time).foregroundStyle(DashboardDS.muted)
            }
            if let flagged = summary.flaggedText {
                if summary.running > 0 { separator() }
                Text(flagged).foregroundStyle(DashboardDS.orange)
            }
        }
        .fixedSize()
    }

    /// "● 1 ▬ ~7s ⚑1": the same facts, in numbers.
    private func numbers(bar: Bool, time: Bool) -> some View {
        HStack(spacing: 5) {
            dot
            if summary.running > 0 {
                Text("\(summary.running)").foregroundStyle(DashboardDS.muted2)
            }
            if let timing {
                if bar { ActivityBar(fraction: timing.fraction).frame(width: 24) }
                if time { Text(timing.brief).foregroundStyle(DashboardDS.muted) }
            }
            if summary.flagged > 0 {
                HStack(spacing: 2) {
                    Image(systemName: "flag.fill").imageScale(.small)
                    Text("\(summary.flagged)")
                }
                .foregroundStyle(DashboardDS.orange)
            }
        }
        .fixedSize()
    }
}

/// A thin progress bar, drawn at its value: no animation, so Reduce Motion has
/// nothing to turn off. Between progress reports it holds still.
private struct ActivityBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { geo in
            DashboardDS.brass.frame(width: geo.size.width * min(max(fraction, 0), 1))
        }
        .frame(height: 5)
        .background(DashboardDS.surf3)
        .clipShape(RoundedRectangle(cornerRadius: 2.5))
        .accessibilityHidden(true)
    }
}

// MARK: - Popover

private struct ActivityPopover: View {
    let ledger: RenderLedger
    let onOpenLedger: () -> Void

    /// The last few flags, newest first: enough to see what happened, not a second ledger.
    private static let flagLimit = 3

    var body: some View {
        VStack(alignment: .leading, spacing: TanqueDS.Spacing.md) {
            Text("RENDER ACTIVITY")
                .font(TanqueDS.Font.monoSemiBold(10.5))
                .foregroundStyle(DashboardDS.muted)
                .accessibilityAddTraits(.isHeader)

            if ledger.live.isEmpty {
                Text("Nothing rendering right now.")
                    .font(TanqueDS.Font.bodySmall)
                    .foregroundStyle(DashboardDS.muted)
            } else {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    VStack(alignment: .leading, spacing: TanqueDS.Spacing.sm) {
                        ForEach(ledger.live) { entry in
                            LiveActivityCard(entry: entry, rows: ledger.rows, now: context.date)
                        }
                    }
                }
            }

            let queued = ledger.live.filter { $0.ticket.remaining > 0 }
            if !queued.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(queued) { entry in
                        Text("\(entry.ticket.surface.displayName): \(entry.ticket.remaining) more queued")
                    }
                }
                .font(TanqueDS.Font.bodySmall)
                .foregroundStyle(DashboardDS.muted2)
            }

            let flagged = Array(ledger.unseenAttention.prefix(Self.flagLimit))
            if !flagged.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("FLAGGED SINCE YOU LAST LOOKED")
                        .font(TanqueDS.Font.monoSemiBold(10))
                        .foregroundStyle(DashboardDS.muted)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(flagged) { row in
                        let verdict = row.verdict
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(row.label).foregroundStyle(DashboardDS.text)
                                .lineLimit(1).truncationMode(.tail)
                            Spacer(minLength: 4)
                            Text(verdict.flags.first?.short ?? verdict.summary)
                                .foregroundStyle(DashboardDS.orange)
                                .lineLimit(1)
                        }
                        .font(TanqueDS.Font.bodySmall)
                        .accessibilityElement(children: .combine)
                    }
                }
            }

            Rectangle().fill(DashboardDS.border).frame(height: 1)

            Button("Open Ledger", action: onOpenLedger)
                .buttonStyle(DashboardGhostButtonStyle())
                .help("Labs → Ledger: every render, what was asked and what came back")
        }
        .padding(TanqueDS.Spacing.md)
        .frame(width: 320)
        .background(DashboardDS.bg)
    }
}

/// One render in flight: who asked, the stage in words, progress, time, and health.
private struct LiveActivityCard: View {
    let entry: LiveRender
    let rows: [LedgerRow]
    let now: Date

    var body: some View {
        let progress = entry.progress(at: now)
        let history = RenderHistory.matching(entry.historyKey, in: rows)
        let estimate = RenderETA.estimate(progress, history: history)
        let health = RenderHealth.classify(progress, history: history)
        let stage = RenderETA.stageWords(stage: entry.stage, step: entry.step, askedSteps: entry.asked.steps)
        let elapsed = RenderLedgerFormat.duration(progress.elapsed)
        let time = [elapsed + " elapsed", RenderETA.words(estimate)].compactMap { $0 }.joined(separator: " · ")
        let usual = history.flatMap(RenderETA.usualRange)

        VStack(alignment: .leading, spacing: 5) {
            Text(entry.ticket.label)
                .font(TanqueDS.Font.monoSemiBold(11))
                .foregroundStyle(DashboardDS.text)
                .lineLimit(1).truncationMode(.tail)
            Text(RenderLedgerFormat.asked(entry.asked))
                .font(TanqueDS.Font.mono(10.5))
                .foregroundStyle(DashboardDS.muted2)
                .lineLimit(1).truncationMode(.middle)
            ActivityBar(fraction: RenderETA.fraction(progress, history: history, askedSteps: entry.asked.steps))
            Text(stage)
                .font(TanqueDS.Font.mono(10.5))
                .foregroundStyle(DashboardDS.text)
            Text(time)
                .font(TanqueDS.Font.mono(10.5))
                .foregroundStyle(DashboardDS.muted2)
            if let usual {
                Text(usual)
                    .font(TanqueDS.Font.mono(10))
                    .foregroundStyle(DashboardDS.muted)
            }
            Text(health.words)
                .font(TanqueDS.Font.mono(10))
                .foregroundStyle(health.needsAttention ? DashboardDS.orange : DashboardDS.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(TanqueDS.Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 6))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([entry.ticket.label, stage, time, usual, health.words]
            .compactMap { $0 }.joined(separator: ". "))
    }
}
