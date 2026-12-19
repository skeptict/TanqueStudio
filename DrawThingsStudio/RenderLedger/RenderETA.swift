//
//  RenderETA.swift
//  TanqueStudio
//
//  How long a live render has left, and whether it still looks alive. Both come
//  from the ledger's own history of matching renders, never from the request
//  alone: a model and size this Mac hasn't rendered yet gets elapsed time only.
//
//  Pure: the activity strip hands in a snapshot of a live render and the rows.
//

import Foundation

// MARK: - Which renders are comparable

/// What makes two renders comparable for timing. Seed, prompt and LoRAs are left
/// out: they don't change how long the server takes.
nonisolated struct RenderHistoryKey: Hashable, Sendable {
    var model: String
    var width: Int
    var height: Int
    var steps: Int
    var frames: Int
    /// Images per render. A batch of 4 takes about four times as long.
    var stills: Int
    var hiresFix: Bool
    /// img2img samples only part of the steps, so it never shares history with text-to-image.
    var hasSource: Bool
    var server: String

    init(asked: RenderAsked, server: String) {
        model = asked.model
        width = asked.width
        height = asked.height
        steps = asked.steps
        frames = asked.isVideo ? max(asked.numFrames, 1) : 1
        stills = asked.isVideo ? 1 : asked.expectedStillCount
        hiresFix = asked.hiresFix
        hasSource = asked.hasSource
        self.server = server
    }
}

// MARK: - History

/// Up to the last 10 matching renders that came back with images.
nonisolated struct RenderHistory: Equatable, Sendable {
    nonisolated struct Sample: Equatable, Sendable {
        var duration: Double
        var stages: [StageSpan]
    }

    static let sampleLimit = 10

    /// Newest first, never empty.
    let samples: [Sample]

    init?(samples: [Sample]) {
        guard !samples.isEmpty else { return nil }
        self.samples = samples
    }

    /// The matching rows, newest first as the ledger keeps them. A row flagged for its
    /// size still counts: its timing is real. Rows that timed out, failed or came back
    /// empty don't, since none of them is a finished render.
    static func matching(_ key: RenderHistoryKey, in rows: [LedgerRow],
                         limit: Int = sampleLimit) -> RenderHistory? {
        var picked: [Sample] = []
        for row in rows {
            if picked.count >= limit { break }
            guard case .images(let count, _, _) = row.outcome, count > 0,
                  RenderHistoryKey(asked: row.asked, server: row.server) == key else { continue }
            picked.append(Sample(duration: row.duration, stages: row.stages))
        }
        return RenderHistory(samples: picked)
    }

    var median: Double { Self.percentile(samples.map(\.duration), 0.5) }
    var p25: Double { Self.percentile(samples.map(\.duration), 0.25) }
    var p75: Double { Self.percentile(samples.map(\.duration), 0.75) }

    /// How many progress events the server usually sends in `stage`: for sampling,
    /// the steps it really runs (img2img and some samplers run fewer than asked).
    func medianEvents(_ stage: String) -> Double? {
        let counts = samples.compactMap { $0.stages.first { $0.name == stage }?.events }
        return counts.isEmpty ? nil : Self.percentile(counts.map(Double.init), 0.5)
    }

    /// How long the rest of a render usually takes once `stage` ends.
    func medianAfter(_ stage: String) -> Double? {
        let tails = samples.compactMap { sample -> Double? in
            guard let span = sample.stages.last(where: { $0.name == stage }) else { return nil }
            return max(0, sample.duration - (span.start + span.duration))
        }
        return tails.isEmpty ? nil : Self.percentile(tails, 0.5)
    }

    /// The longest Draw Things has gone quiet in `stage` before and still finished:
    /// - before any stage: the wait for the first report
    /// - sampling: the longest average gap between steps
    /// - any other stage: its longest run, since it reports once and then goes quiet
    func longestQuiet(in stage: String) -> Double? {
        let values: [Double]
        if stage.isEmpty {
            values = samples.compactMap { $0.stages.first?.start }
        } else if RenderStageName.isSampling(stage) {
            values = samples.flatMap { $0.stages.filter { $0.name == stage && $0.events > 0 } }
                .map { $0.duration / Double($0.events) }
        } else {
            values = samples.flatMap { $0.stages.filter { $0.name == stage } }.map(\.duration)
        }
        return values.max()
    }

    /// Linear interpolation between the closest ranks.
    static func percentile(_ values: [Double], _ q: Double) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        let position = min(max(q, 0), 1) * Double(sorted.count - 1)
        let lower = Int(position.rounded(.down)), upper = Int(position.rounded(.up))
        return sorted[lower] + (sorted[upper] - sorted[lower]) * (position - Double(lower))
    }
}

// MARK: - A live render, frozen at one moment

nonisolated struct RenderProgress: Equatable, Sendable {
    /// Seconds since the render began.
    var elapsed: Double
    /// Seconds since Draw Things last reported something different.
    var idle: Double
    /// Normalised stage name; empty before the first report.
    var stage: String
    /// The stages so far, the open one measured up to now.
    var stages: [StageSpan]
    /// The watchdog's allowance for silence.
    var timeoutSeconds: Int

    var lastProgressOffset: Double { max(0, elapsed - idle) }

    var currentSpan: StageSpan? {
        guard let last = stages.last, last.name == stage else { return nil }
        return last
    }

    /// Average seconds per step in the sampling run under way, once two steps have arrived.
    var stepInterval: Double? {
        guard RenderStageName.isSampling(stage), let span = currentSpan, span.events >= 2 else { return nil }
        let interval = (lastProgressOffset - span.start) / Double(span.events - 1)
        return interval > 0 ? interval : nil
    }

    /// The last sampling run that has already ended, while a later stage is under way.
    var finishedSampling: StageSpan? {
        guard !RenderStageName.isSampling(stage) else { return nil }
        return stages.last { RenderStageName.isSampling($0.name) }
    }
}

extension LiveRender {
    func progress(at date: Date) -> RenderProgress {
        RenderProgress(elapsed: date.timeIntervalSince(startedAt), idle: idleSeconds(at: date),
                       stage: stage, stages: closedSpans(at: date), timeoutSeconds: timeoutSeconds)
    }

    var historyKey: RenderHistoryKey { RenderHistoryKey(asked: asked, server: server) }
}

// MARK: - Time left

nonisolated enum RenderETA {
    nonisolated enum Estimate: Equatable, Sendable {
        /// No matching render has finished yet: show elapsed time only.
        case unknown
        case remaining(seconds: Double)
        /// Already past what matching renders usually take in all.
        case overdue(usual: Double)
    }

    static func estimate(_ p: RenderProgress, history: RenderHistory?) -> Estimate {
        guard let history else { return .unknown }

        // Sampling: this run's own pace beats any total from history.
        if let interval = p.stepInterval, let span = p.currentSpan,
           let expected = history.medianEvents(p.stage), let after = history.medianAfter(p.stage) {
            let stepsLeft = max(0, expected - Double(span.events))
            return .remaining(seconds: max(0, interval * stepsLeft - p.idle) + after)
        }

        // After sampling: only the tail is left, so a slow sampling run doesn't turn
        // into "longer than usual" the moment decoding starts.
        if let sampled = p.finishedSampling, let after = history.medianAfter(sampled.name) {
            let left = after - (p.elapsed - (sampled.start + sampled.duration))
            if left > 0 { return .remaining(seconds: left) }
            return p.elapsed > history.median ? .overdue(usual: history.median) : .remaining(seconds: 0)
        }

        // Before sampling: the usual total, less the time already spent.
        let left = history.median - p.elapsed
        return left > 0 ? .remaining(seconds: left) : .overdue(usual: history.median)
    }

    /// "about 40s left", "finishing", "longer than usual (usually 9m 00s)"; nil with no history.
    static func words(_ estimate: Estimate) -> String? {
        switch estimate {
        case .unknown:
            return nil
        case .remaining(let seconds):
            return seconds < 1 ? "finishing" : "about \(RenderLedgerFormat.duration(seconds)) left"
        case .overdue(let usual):
            return "longer than usual (usually \(RenderLedgerFormat.duration(usual)))"
        }
    }

    /// The strip's time, kept short: "40s left", "over usual", or the time elapsed
    /// when there's no history to estimate from.
    static func shortWords(_ estimate: Estimate, elapsed: Double) -> String {
        switch estimate {
        case .unknown:              return RenderLedgerFormat.duration(elapsed)
        case .remaining(let s):     return s < 1 ? "finishing" : "\(RenderLedgerFormat.duration(s)) left"
        case .overdue:              return "over usual"
        }
    }

    /// The narrowest strip's time: "~7s" left, "over" usual, or the time elapsed
    /// when there's no history.
    static func briefWords(_ estimate: Estimate, elapsed: Double) -> String {
        switch estimate {
        case .unknown:              return RenderLedgerFormat.duration(elapsed)
        case .remaining(let s):     return s < 1 ? "now" : "~\(RenderLedgerFormat.duration(s))"
        case .overdue:              return "over"
        }
    }

    /// How full the bar is: sampling steps so far out of those the server usually
    /// runs here (the steps asked for, with no history); empty before sampling and
    /// full after it. Between progress reports it holds still.
    static func fraction(_ p: RenderProgress, history: RenderHistory?, askedSteps: Int) -> Double {
        if RenderStageName.isSampling(p.stage), let span = p.currentSpan {
            let expected = history?.medianEvents(p.stage) ?? Double(askedSteps)
            return min(1, Double(span.events) / max(expected, 1))
        }
        return p.finishedSampling == nil ? 0 : 1
    }

    /// The stage in plain words: "text encoding", "sampling, step 12 of 30", "decoding".
    static func stageWords(stage: String, step: Int?, askedSteps: Int) -> String {
        let words = RenderStageName.words(stage)
        guard RenderStageName.isSampling(stage), let step else { return words }
        // A second pass runs its own number of steps, which the request doesn't say.
        return stage == "sampling" ? "\(words), step \(step) of \(askedSteps)" : "\(words), step \(step)"
    }

    /// "usually 9m 10s to 12m 04s here", once three renders can say so.
    static func usualRange(_ history: RenderHistory) -> String? {
        guard history.samples.count >= 3 else { return nil }
        let low = RenderLedgerFormat.duration(history.p25), high = RenderLedgerFormat.duration(history.p75)
        return low == high ? "usually \(low) here" : "usually \(low) to \(high) here"
    }
}

// MARK: - Still moving, or not

/// Tells slow from stalled only where a signal differs between them, and otherwise
/// says how long it's been and when the watchdog gives up. It never says "stuck".
nonisolated enum RenderHealth: Equatable, Sendable {
    /// Progress arrived recently enough.
    case moving(lastUpdate: Double)
    /// Quiet for a while, but no longer than this stage has been quiet before.
    case withinPast(longest: Double)
    /// Past both. `givesUpAt` is the watchdog's allowance for silence.
    case noProgress(idle: Double, stage: String, givesUpAt: Double)

    /// No render is called quiet before this, whatever its pace.
    static let movingFloor: Double = 20

    static func classify(_ p: RenderProgress, history: RenderHistory?) -> RenderHealth {
        let threshold = max(movingFloor, 3 * (p.stepInterval ?? 0))
        if p.idle < threshold { return .moving(lastUpdate: p.idle) }
        if let longest = history?.longestQuiet(in: p.stage), p.idle < longest {
            return .withinPast(longest: longest)
        }
        return .noProgress(idle: p.idle, stage: p.stage, givesUpAt: Double(p.timeoutSeconds))
    }

    var words: String {
        switch self {
        case .moving(let seconds):
            return "Still moving · last update \(RenderLedgerFormat.duration(seconds)) ago"
        case .withinPast(let longest):
            return "Within what this stage has taken before (up to \(RenderLedgerFormat.duration(longest)))"
        case .noProgress(let idle, let stage, let limit):
            let quiet = RenderLedgerFormat.duration(idle), end = RenderLedgerFormat.duration(limit)
            if stage.isEmpty { return "No word from Draw Things for \(quiet) · gives up at \(end)" }
            return "No new progress for \(quiet) in \(RenderStageName.words(stage)) · gives up at \(end)"
        }
    }

    var needsAttention: Bool {
        if case .noProgress = self { return true }
        return false
    }
}

// MARK: - The collapsed strip

nonisolated struct RenderActivitySummary: Equatable, Sendable {
    var running: Int
    var queued: Int
    var flagged: Int

    /// Queued is what every live render's surface says is still to come after it.
    init(remaining: [Int], flagged: Int) {
        running = remaining.count
        queued = remaining.reduce(0) { $0 + max($1, 0) }
        self.flagged = max(flagged, 0)
    }

    /// Idle and nothing new flagged: the top bar looks exactly as it does today.
    var isVisible: Bool { running > 0 || flagged > 0 }

    /// "1 running · 4 queued"; nil when nothing is running.
    var activityText: String? {
        guard running > 0 else { return nil }
        return queued > 0 ? "\(running) running · \(queued) queued" : "\(running) running"
    }

    /// "1 running"; nil when nothing is running.
    var runningText: String? { running > 0 ? "\(running) running" : nil }

    /// "2 flagged", drawn in amber; nil when there's none.
    var flaggedText: String? { flagged > 0 ? "\(flagged) flagged" : nil }

    /// One sentence for VoiceOver: "1 render running, 4 queued, 2 flagged".
    var spoken: String {
        var parts: [String] = []
        if running > 0 { parts.append("\(running) render\(running == 1 ? "" : "s") running") }
        if queued > 0 { parts.append("\(queued) queued") }
        if flagged > 0 { parts.append("\(flagged) flagged") }
        return parts.isEmpty ? "No renders running" : parts.joined(separator: ", ")
    }
}
