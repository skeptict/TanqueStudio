//
//  RenderLedgerModels.swift
//  TanqueStudio
//
//  What one render asked Draw Things for, what came back, and the verdict on the
//  difference. Pure value types: the verdict is recomputed from the stored inputs
//  every time a row is read, so a better check later re-judges old rows too.
//

import Foundation

// MARK: - Who asked

/// The part of the app a render came from. Raw values are stored in the ledger file.
nonisolated enum RenderSurface: String, Codable, CaseIterable, Sendable {
    case generate, inpaint, renderQueue, storyFlow, storyStudio, styleBrowser, other

    var displayName: String {
        switch self {
        case .generate:     return "Generate"
        case .inpaint:      return "Generate · inpaint"
        case .renderQueue:  return "Render Queue"
        case .storyFlow:    return "StoryFlow"
        case .storyStudio:  return "Story Studio"
        case .styleBrowser: return "Style Browser"
        case .other:        return "Other"
        }
    }
}

/// Bound by a surface around its `generateImage` call so the funnel knows who asked.
///
/// A `@TaskLocal` rather than a parameter: every surface reaches Draw Things through
/// `DrawThingsProvider`, whose signatures are fixed, and fakes in tests ignore it.
nonisolated struct RenderTicket: Sendable {
    let id: UUID
    var surface: RenderSurface
    var label: String
    /// Renders this surface will start after this one, for the activity strip's
    /// "queued" count. 0 when it can't know (StoryFlow loops, wildcards).
    var remaining: Int

    init(id: UUID = UUID(), surface: RenderSurface, label: String? = nil, remaining: Int = 0) {
        self.id = id
        self.surface = surface
        self.label = label ?? surface.displayName
        self.remaining = remaining
    }
}

nonisolated enum RenderTicketScope {
    @TaskLocal static var current: RenderTicket?
}

extension RenderTicket {
    /// Runs `operation` with this ticket bound, so the render it starts is recorded under it.
    @MainActor
    func run<R>(_ operation: () async throws -> R) async rethrows -> R {
        try await RenderTicketScope.$current.withValue(self, operation: operation)
    }
}

// MARK: - Asked

/// The request as it went on the wire: after the seed roll, the 64-snap and the RDS shift.
nonisolated struct RenderAsked: Codable, Equatable, Sendable {
    var model: String
    var width: Int
    var height: Int
    var steps: Int
    /// Frames Draw Things was asked for, as sent: a 0 in the config goes out as 14 on a
    /// video model (`convertConfig`), and as 1 otherwise.
    var numFrames: Int
    /// From `DrawThingsGenerationConfig.isVideoModel`, never from `numFrames > 1`: every
    /// still's config carries a frame count, and filtering on that alone is how a log
    /// parse once reported "771 of 798 video requests short" for what was 20 of 47.
    var isVideo: Bool
    var batchSize: Int
    var batchCount: Int
    var hiresFix: Bool
    var hasSource: Bool
    var hasMask: Bool
    var seed: Int
    var loraCount: Int

    /// Images a still render should return.
    var expectedStillCount: Int { max(1, batchSize) * max(1, batchCount) }
}

// MARK: - Got

nonisolated enum RenderOutcome: Codable, Equatable, Sendable {
    /// `width`/`height` are the first image's pixel size.
    case images(count: Int, width: Int, height: Int)
    /// Draw Things answered successfully with no images.
    case empty
    /// The client watchdog gave up. `stage` and `idleSeconds` say where it went quiet.
    case timedOut(allowanceSeconds: Int, stage: String, idleSeconds: Int)
    case failed(message: String)
    case cancelled
}

/// Time spent in one stage. Stage names are normalised (see `RenderStageName`).
nonisolated struct StageSpan: Codable, Equatable, Sendable {
    var name: String
    /// Seconds from the start of the render.
    var start: Double
    var duration: Double
    /// Distinct progress reports inside the stage (sampling steps, mostly).
    var events: Int
}

/// The two progress paths name stages differently: the high-level client reports
/// `textEncoding`, the service path's signposts `textEncoded`. One spelling each.
nonisolated enum RenderStageName {
    static func canonical(_ raw: String) -> String {
        switch raw {
        case "textEncoded":             return "textEncoding"
        case "imageEncoded":            return "imageEncoding"
        case "imageDecoded":            return "imageDecoding"
        case "secondPassImageEncoded":  return "secondPassImageEncoding"
        case "secondPassImageDecoded":  return "secondPassImageDecoding"
        case "faceRestored":            return "faceRestoration"
        case "imageUpscaled":           return "imageUpscaling"
        default:                        return raw
        }
    }

    static func words(_ name: String) -> String {
        switch name {
        case "textEncoding":            return "text encoding"
        case "imageEncoding":           return "image encoding"
        case "sampling":                return "sampling"
        case "imageDecoding":           return "decoding"
        case "secondPassImageEncoding": return "second pass: encoding"
        case "secondPassSampling":      return "second pass: sampling"
        case "secondPassImageDecoding": return "second pass: decoding"
        case "faceRestoration":         return "face restoration"
        case "imageUpscaling":          return "upscaling"
        case "":                        return "waiting for Draw Things"
        default:                        return name
        }
    }

    static func isSampling(_ name: String) -> Bool {
        name == "sampling" || name == "secondPassSampling"
    }

    /// "sampling(step: 3)" and the signpost's "sampling(…Sampling:\nstep: 3\n)" → (sampling, 3).
    static func parse(_ description: String) -> (name: String, step: Int?) {
        let raw = String(description.prefix { $0 != "(" })
        var step: Int?
        if let range = description.range(of: #"step: (\d+)"#, options: .regularExpression) {
            step = Int(description[range].dropFirst("step: ".count))
        }
        return (canonical(raw), step)
    }
}

// MARK: - Frame grid

nonisolated enum DTFrameGrid {
    /// The fewest frames Draw Things can legitimately return for `asked`.
    ///
    /// It works in latent frames and floors the request onto its grid —
    /// `(n − 1) / 8 + 1` for LTX, `(n − 1) / 4 + 1` for Wan and the others
    /// (`LocalImageGenerator.swift`, DT checkout of 2026-07-25) — so 120 asked comes back
    /// as 113 on LTX and 117 on Wan, and neither is a short render. Using the coarser
    /// grid for every model errs towards not flagging. Common counts (25, 81, 97, 121)
    /// sit on both grids.
    static func minimumFrames(asked: Int) -> Int {
        guard asked > 1 else { return max(asked, 1) }
        return ((asked - 1) / 8) * 8 + 1
    }

    /// Draw Things renders in multiples of 64 and floors anything else.
    static func floor64(_ value: Int) -> Int {
        max(64, (value / 64) * 64)
    }
}

// MARK: - Verdict

nonisolated enum RenderStatus: String, Sendable {
    case running, ok, flagged, failed, cancelled

    /// Counts under the Ledger's Flagged chip and the strip's "flagged".
    var needsAttention: Bool { self == .flagged || self == .failed }
}

nonisolated struct RenderFlag: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case extraImages, fewerImages, shortClip, sizeMismatch
        case modelUnlisted, likelySubstituted
        case empty, timedOut, failed
    }
    var kind: Kind
    /// The status column's few words.
    var short: String
    /// The detail panel's sentence.
    var text: String
}

nonisolated struct RenderVerdict: Equatable, Sendable {
    var status: RenderStatus
    var flags: [RenderFlag]
    /// Worth saying, not worth amber.
    var notes: [String]
    /// The model was only on DT+, so "ok" holds only if Bridge Mode was on.
    var dependsOnBridge = false

    /// The status column: the first flag's words, or the status itself.
    var summary: String {
        switch status {
        case .running:   return "running"
        case .ok:        return dependsOnBridge ? "ok if via DT+" : "ok"
        case .cancelled: return "cancelled"
        case .flagged, .failed: return flags.first?.short ?? status.rawValue
        }
    }

    static let running = RenderVerdict(status: .running, flags: [], notes: [])

    /// Asked vs got. `modelListed` is nil when the server's model list couldn't be
    /// checked — never treated as "not listed" (see `ModelAvailability`).
    @MainActor
    static func evaluate(asked: RenderAsked, outcome: RenderOutcome?, modelListed: Bool?,
                         onDTPlus: Bool? = nil) -> RenderVerdict {
        guard let outcome else { return .running }
        var flags: [RenderFlag] = []
        var notes: [String] = []
        let bridged = modelListed == false && onDTPlus == true
        let unlisted = modelListed == false && !bridged
        if bridged {
            notes.append("“\(asked.model)” wasn't on this server. DT+ has it, if Bridge Mode was on in Draw "
                       + "Things. If it was off, Draw Things used a different model, and it doesn't say so.")
        }
        let unlistedFlag = RenderFlag(
            kind: .modelUnlisted, short: "model not listed",
            text: onDTPlus == false
                ? "“\(asked.model)” isn't on this server or on DT+. Draw Things may have rendered a "
                    + "different model, and it says nothing when it does."
                : "“\(asked.model)” isn't in this server's model list. Bridge Mode often still "
                    + "serves it, but if it can't, Draw Things renders a different model and says nothing.")

        switch outcome {
        case .cancelled:
            return RenderVerdict(status: .cancelled, flags: [], notes: [])

        case .failed(let message):
            flags.append(RenderFlag(kind: .failed, short: "failed", text: message))
            if unlisted { flags.append(unlistedFlag) }
            return RenderVerdict(status: .failed, flags: flags, notes: notes)

        case .timedOut(let allowance, let stage, let idle):
            let words = RenderStageName.words(stage)
            flags.append(RenderFlag(
                kind: .timedOut, short: "timed out",
                text: "No new progress for \(RenderLedgerFormat.duration(Double(max(idle, allowance)))) "
                    + "in \(words), so Tanque Studio stopped waiting. Draw Things may still be working on it."))
            if unlisted { flags.append(unlistedFlag) }
            return RenderVerdict(status: .failed, flags: flags, notes: notes)

        case .empty:
            flags.append(RenderFlag(kind: .empty, short: "nothing returned",
                                    text: "Draw Things answered but sent back no image. "
                                        + DrawThingsDiagnostics.noImageReturned))
            if unlisted { flags.append(unlistedFlag) }
            return RenderVerdict(status: .failed, flags: flags, notes: notes)

        case .images(let count, let width, let height):
            var extra = false
            if asked.isVideo {
                let minimum = DTFrameGrid.minimumFrames(asked: asked.numFrames)
                if minimum < asked.numFrames {
                    notes.append("Draw Things rounds clip lengths to its frame grid, so \(asked.numFrames) "
                               + "frames asked can come back as \(minimum).")
                }
                if count < minimum {
                    flags.append(RenderFlag(
                        kind: .shortClip, short: "short clip",
                        text: "Draw Things returned \(count) of \(asked.numFrames) frames. "
                            + "The clip was kept, but it's shorter than asked."))
                } else if count > asked.numFrames {
                    extra = true
                    flags.append(RenderFlag(
                        kind: .extraImages, short: "extra frames",
                        text: "Draw Things returned \(count) frames for \(asked.numFrames) asked."))
                }
            } else {
                let expected = asked.expectedStillCount
                if count > expected {
                    extra = true
                    flags.append(RenderFlag(
                        kind: .extraImages, short: "extra images",
                        text: "Draw Things returned \(count) images for \(expected) asked. Extra images are "
                            + "one sign it rendered a different model than the one named (9 for 1, "
                            + "seen 2026-09-07); they can also be leftover previews."))
                } else if count < expected {
                    flags.append(RenderFlag(
                        kind: .fewerImages, short: "fewer images",
                        text: "Draw Things returned \(count) of \(expected) images."))
                }
            }

            let wantW = DTFrameGrid.floor64(asked.width), wantH = DTFrameGrid.floor64(asked.height)
            if width > 0, height > 0, (width != wantW || height != wantH) {
                flags.append(RenderFlag(
                    kind: .sizeMismatch, short: "size differs",
                    text: "Asked for \(wantW)×\(wantH), got \(width)×\(height)."))
            }

            if unlisted || bridged {
                if extra {
                    flags.insert(RenderFlag(
                        kind: .likelySubstituted, short: "likely substituted",
                        text: "The model isn't in this server's list and more came back than was asked "
                            + "for, the pattern Draw Things shows when it quietly swaps in another model. "
                            + "Draw Things never says which model it used."), at: 0)
                }
                if unlisted { flags.append(unlistedFlag) }
            }
            return RenderVerdict(status: flags.isEmpty ? .ok : .flagged, flags: flags, notes: notes,
                                 dependsOnBridge: bridged)
        }
    }
}

// MARK: - One row

nonisolated struct LedgerRow: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var surface: RenderSurface
    var label: String
    var startedAt: Date
    var finishedAt: Date
    /// `host:port`
    var server: String
    var presetName: String?
    var asked: RenderAsked
    var outcome: RenderOutcome
    var modelListed: Bool?
    /// Whether DT+ listed the model when this render began. Nil if unchecked, or in rows
    /// from before 0.9.70.
    var onDTPlus: Bool? = nil
    var stages: [StageSpan]
    var prompt: String
    var negativePrompt: String
    /// `DrawThingsGenerationConfig` as JSON, read back tolerantly (see `RenderLedger.config(for:)`).
    var configJSON: String
    /// File name inside the ledger's `thumbs/` folder.
    var thumbnail: String?
    /// Absolute paths of what the surface saved, attached after the render.
    var outputs: [String] = []

    var duration: TimeInterval { finishedAt.timeIntervalSince(startedAt) }

    @MainActor
    var verdict: RenderVerdict {
        RenderVerdict.evaluate(asked: asked, outcome: outcome, modelListed: modelListed, onDTPlus: onDTPlus)
    }
}

/// One line of the ledger file: a finished render, or an output attached to one later.
nonisolated enum LedgerLine: Codable, Equatable, Sendable {
    case row(LedgerRow)
    case output(id: UUID, path: String)
}

// MARK: - Words

nonisolated enum RenderLedgerFormat {
    static func duration(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        if s < 60 { return "\(max(s, 0))s" }
        if s < 3600 { return "\(s / 60)m \(String(format: "%02d", s % 60))s" }
        return "\(s / 3600)h \(String(format: "%02d", (s % 3600) / 60))m"
    }

    /// `krea_2_turbo_q6p.ckpt` → `krea_2_turbo_q6p`
    static func modelName(_ filename: String) -> String {
        for ext in [".ckpt", ".safetensors"] where filename.lowercased().hasSuffix(ext) {
            return String(filename.dropLast(ext.count))
        }
        return filename.isEmpty ? "no model" : filename
    }

    static func asked(_ a: RenderAsked) -> String {
        modelName(a.model) + " · " + askedDetails(a)
    }

    /// Everything asked but the model: size, frames or count, steps. Kept whole in the
    /// table while the model name is the part that gives way.
    static func askedDetails(_ a: RenderAsked) -> String {
        var parts = ["\(a.width)×\(a.height)"]
        if a.isVideo { parts.append("\(a.numFrames) frames") }
        else if a.expectedStillCount > 1 { parts.append("×\(a.expectedStillCount)") }
        parts.append("\(a.steps) steps")
        return parts.joined(separator: " · ")
    }

    static func got(_ outcome: RenderOutcome, asked: RenderAsked) -> String {
        switch outcome {
        case .images(let count, let w, let h):
            if asked.isVideo { return "\(count) of \(asked.numFrames) frames · \(w)×\(h)" }
            return "\(count) image\(count == 1 ? "" : "s") · \(w)×\(h)"
        case .empty:     return "nothing returned"
        case .timedOut:  return "no result (timed out)"
        case .failed:    return "no result (error)"
        case .cancelled: return "cancelled"
        }
    }
}
