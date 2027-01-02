import Foundation

// MARK: - StoryFlowRunPreflight

/// What a run is about to skip, and whether that changes the picture.
///
/// A StoryFlow project can contain instructions Tanque Studio preserves losslessly
/// but cannot yet execute — they arrive as `.passthrough` steps and the engine logs
/// `↪ … (preserved, not executed)` as it walks past them. That is the right weight
/// for a step that only touches Draw Things' own canvas. It is badly wrong for a step
/// that supplies the prompt.
///
/// The case that forced this: a real character-sheet project builds its entire subject
/// from four `concat` and four `wildcard` steps, while the one step Tanque Studio *can*
/// execute holds only the camera directions. Running it renders the camera directions
/// against nothing — a confidently wrong image, not a partial one, announced by a single
/// line in the log.
///
/// Phase 3 of the 260723 adoption executes most of these natively and shrinks the
/// problem; the warning is what keeps a run honest until then. See
/// `Docs/storyflow-260723-spec.md` §9.4.
struct StoryFlowRunPreflight {

    /// How much a skipped step changes what actually gets rendered.
    enum Severity {
        /// The step feeds the prompt or the generation config, so skipping it means the
        /// render is built from different inputs than the project describes.
        case altersRender
        /// The step manipulates Draw Things' own canvas, masks or depth/pose data.
        /// Tanque Studio has no equivalent for these at all (spec §3.4, Phase 5), so the
        /// workflow does less — but the renders it does perform still use the inputs the
        /// project describes.
        case canvasOnly
        /// Structural only; skipping it changes nothing worth reporting.
        case benign
    }

    struct SkippedGroup: Identifiable {
        var id: String { itemType }
        let itemType: String
        let count: Int
        let severity: Severity
    }

    /// Skipped instruction types, most-severe first, then most-frequent, then alphabetical.
    let groups: [SkippedGroup]

    /// True when the workflow has steps but no `.generate`, so the run walks to
    /// completion and produces nothing.
    ///
    /// This is how an imported Editor project normally arrives. Draw Things' pipeline has
    /// no render trigger of its own — its `prompt` instruction both sets the text *and*
    /// renders (spec §3.2) — so a project can render eight images without containing
    /// anything that looks like a render step. Tanque Studio splits the two, and the
    /// importer maps `prompt` to `promptInstruction`, which only sets text. The result
    /// reports "Run complete" over an empty gallery.
    ///
    /// Phase 3 adopts the 260723 `concat` model and fixes this at the source by mapping
    /// `prompt` to a real render.
    let producesNoImages: Bool

    /// How many `.generate` steps would fire with nothing accumulated.
    ///
    /// Rendering now empties the prompt accumulator, matching Draw Things
    /// (2026-07-27). That makes a second `generate` after a single prompt render
    /// a **blank** image rather than a repeat of the first — correct, and
    /// invisible until you look at the output. Workflows written before the
    /// change may rely on the old repeat-on-render behaviour, so the count is
    /// surfaced rather than left to be discovered.
    ///
    /// Counted the way the engine runs: a `promptInstruction` fills the
    /// accumulator, a `generate` empties it, and `clearPrompt` empties it too.
    let blankRenders: Int

    /// Modes that ask you to choose during a Draw Things run (`menu`, `combobox`), on
    /// steps Tanque Studio runs. It has no such prompt, so those steps loop instead.
    let choiceModes: [String]
    let choiceStepCount: Int

    /// Video Frames counts that don't suit the model picked beside them.
    let frameProblems: [String]

    /// Passthrough instruction types Tanque Studio now runs itself (Phase 3).
    /// Kept beside the preflight so the banner and the engine cannot disagree
    /// about what actually executes.
    static let nativelyExecuted: Set<String> = [
        "concat", "prefix", "wildcard", "sweep", "enhance", "interrogate",
        "size", "frames", "negPrompt", "adaptSize", "moodboardWeights",
        "framesDialog", "approve", "moodboardRemove", "inpaintTools",
        "xlMagic", "removeBkgd", "maskFG",
        // 260802 additions
        "hrf", "sizex2", "matte",
        // Multi-loop pass: these two now run. `loopAddMB` and `loopLoadMask` share their
        // directory helper but have no executor yet, so they stay in the canvas-only list
        // below and keep being reported.
        "loopSave", "loopLoad",
    ]

    /// Whether the engine runs this passthrough step: it knows the instruction, and the
    /// value is in a shape it reads.
    static func executes(_ step: WorkflowStep) -> Bool {
        nativelyExecuted.contains(step.parameters["itemType"] ?? "")
            && StoryFlowPassthroughValue.isUnderstood(step)
    }

    /// True if this step is a `framesDialog` with its `generate` flag set.
    ///
    /// Draw Things treats it as a render — its own preflight collects
    /// `key === "prompt" || (key === "framesDialog" && value?.generate)` as the
    /// generating indices. So a workflow whose only render is one of these does
    /// produce images, and the Generate it fires consumes the accumulator.
    static func isRenderingFramesDialog(_ step: WorkflowStep) -> Bool {
        guard step.type == .passthrough,
              step.parameters["itemType"] == "framesDialog",
              let obj = StoryFlowEngine.passthroughObject(step.parameters["rawValueJSON"] ?? "")
        else { return false }
        return (StoryFlowEngine.numberValue(obj["generate"]) ?? 0) != 0
    }

    // MARK: — Construction

    init(workflow: Workflow) {
        let steps = StoryFlowRunPlan.steps(for: workflow.steps)
        var counts: [String: Int] = [:]
        for step in steps where step.type == .passthrough {
            let itemType = step.parameters["itemType"] ?? "unknown"
            // Phase 3 executes these natively, so they are no longer skipped.
            // The banner has to shrink as coverage grows, or it cries wolf.
            guard !Self.executes(step) else { continue }
            counts[itemType, default: 0] += 1
        }

        let choices = steps.compactMap { step -> String? in
            guard step.type == .passthrough,
                  ["wildcard", "sweep"].contains(step.parameters["itemType"] ?? ""),
                  let mode = StoryFlowEngine.passthroughObject(step.parameters["rawValueJSON"] ?? "")?["wild"] as? String,
                  ["menu", "combobox"].contains(mode.lowercased()) else { return nil }
            return mode.lowercased()
        }
        choiceModes = Set(choices).sorted()
        choiceStepCount = choices.count

        var problems: [String] = []
        for step in steps where step.type == .passthrough && step.parameters["itemType"] == "frames" {
            guard let value = StoryFlowFramesValue(rawJSON: step.parameters["rawValueJSON"] ?? ""),
                  let problem = value.model?.problem(with: value.frames),
                  !problems.contains(problem) else { continue }
            problems.append(problem)
        }
        frameProblems = problems

        producesNoImages = !workflow.steps.isEmpty
            && !steps.contains { $0.type == .generate || Self.isRenderingFramesDialog($0) }

        var accumulatorHasText = false
        var blanks = 0
        for step in steps {
            // Fires a render and empties the accumulator, exactly like `.generate`.
            if Self.isRenderingFramesDialog(step) {
                if !accumulatorHasText { blanks += 1 }
                accumulatorHasText = false
                continue
            }
            switch step.type {
            // `concat` and `wildcard` fill the accumulator just as a prompt step
            // does, so a Generate after either is not blank. `approve` hands the
            // accumulator to a human who may type into an empty one, so it counts
            // as filling it — a warning it can't justify is worse than none here.
            case .passthrough where ["concat", "prefix", "wildcard", "approve"]
                    .contains(step.parameters["itemType"] ?? "") && Self.executes(step):
                accumulatorHasText = true
            case .promptInstruction:
                if !(step.parameters["text"] ?? "").isEmpty { accumulatorHasText = true }
            case .generate:
                if !accumulatorHasText { blanks += 1 }
                accumulatorHasText = false
            case .clearPrompt:
                accumulatorHasText = false
            default:
                break
            }
        }
        blankRenders = blanks

        groups = counts
            .map { SkippedGroup(itemType: $0.key,
                                count: $0.value,
                                severity: Self.severity(for: $0.key)) }
            .filter { $0.severity != .benign }
            .sorted {
                if ($0.severity == .altersRender) != ($1.severity == .altersRender) {
                    return $0.severity == .altersRender
                }
                if $0.count != $1.count { return $0.count > $1.count }
                return $0.itemType < $1.itemType
            }
    }

    /// Classification of the 260723 instruction universe. Anything not listed —
    /// a future instruction, or a typo in a hand-edited project — falls to
    /// `.altersRender` deliberately: an unnecessary confirmation costs a click,
    /// and staying quiet about a real one costs a render.
    private static func severity(for itemType: String) -> Severity {
        switch itemType {
        // Prompt text and its accumulator.
        case "concat", "prefix", "wildcard", "enhance", "interrogate", "approve", "negPrompt":
            return .altersRender

        // Generation config, canvas dimensions and frame counts.
        case "sweep", "size", "adaptSize", "xlMagic", "inpaintTools",
             "frames", "frames8", "framesDialog":
            return .altersRender

        // Moodboard conditioning the model actually sees.
        case "moodboardWeights", "moodboardRemove":
            return .altersRender

        // Draw Things-local canvas, mask, depth and pose operations (spec §3.4).
        // removeBkgd and maskFG moved to nativelyExecuted (Vision foreground mask), as have
        // loopLoad and loopSave — `nativelyExecuted` filters those out before this runs.
        case "faceZoom", "askZoom",
             "maskClear", "maskLoad", "maskGet", "maskBkgd", "maskBody", "maskAsk",
             "depthExtract", "depthCanvas", "depthToCanvas",
             "poseExtract", "poseJSON",
             "loopAddMB", "loopLoadMask":
            return .canvasOnly

        // Pipeline terminator — the codec emits it on export regardless.
        case "end", "note":
            return .benign

        default:
            return .altersRender
        }
    }

    // MARK: — Summary

    /// Nothing worth telling the user about before they hit Run.
    var isEmpty: Bool { groups.isEmpty && !producesNoImages && blankRenders == 0 && choiceStepCount == 0
        && frameProblems.isEmpty }

    /// Worth interrupting Run for. Canvas-only skips are not — they stay in the banner.
    var requiresConfirmation: Bool { altersRender || producesNoImages || blankRenders > 0 }

    var totalCount: Int { groups.reduce(0) { $0 + $1.count } }

    /// True when at least one skipped step feeds the prompt or the config, i.e. when
    /// the run will render something the project does not describe.
    var altersRender: Bool { groups.contains { $0.severity == .altersRender } }

    private var renderAltering: [SkippedGroup] {
        // A Selector gets a line of its own.
        groups.filter { $0.severity == .altersRender && $0.itemType != "selector" }
    }
    private var canvasOnly: [SkippedGroup] { groups.filter { $0.severity == .canvasOnly } }

    /// How many instruction types to name before collapsing the rest into a count.
    /// Three keeps the banner to a line or two; the all-item-types fixture has
    /// seventeen, which as a full sentence is unreadable and unscannable.
    private static let namedTypeLimit = 3

    /// "4 concat, 4 wildcard, 1 size" — or "5 wildcard, 4 concat, 1 negPrompt (+3 more types)".
    /// Naming the types is the whole point; "8 steps will be skipped" is not actionable.
    private static func summarize(_ groups: [SkippedGroup]) -> String {
        let named = groups.prefix(namedTypeLimit)
            .map { "\($0.count) \($0.itemType)" }
            .joined(separator: ", ")
        let overflow = max(0, groups.count - namedTypeLimit)
        return overflow > 0 ? "\(named) (+\(overflow) more type\(overflow == 1 ? "" : "s"))" : named
    }

    /// The compact type list, across every skipped step regardless of severity.
    var stepSummary: String { Self.summarize(groups) }

    /// One line per issue, most severe first. "Produces nothing" outranks "won't match",
    /// because a user staring at an empty gallery needs that answer first.
    var summaryLines: [String] {
        var lines: [String] = []

        if producesNoImages {
            lines.append("No Generate step — this run will produce no images. Draw Things "
                       + "renders on every prompt instruction; Tanque Studio needs an "
                       + "explicit Generate step.")
        }

        if blankRenders > 0 {
            lines.append("\(blankRenders) Generate step\(blankRenders == 1 ? "" : "s") "
                       + "\(blankRenders == 1 ? "has" : "have") no prompt to render — "
                       + "rendering clears the prompt, matching Draw Things, so a second "
                       + "Generate needs its own prompt step.")
        }

        if let selector = groups.first(where: { $0.itemType == "selector" }) {
            lines.append("\(selector.count) Selector\(selector.count == 1 ? "" : "s") will be skipped with all "
                       + "\(selector.count == 1 ? "its" : "their") options. Tanque Studio can't choose between them yet.")
        }

        if !renderAltering.isEmpty {
            var text = "Skipping \(Self.summarize(renderAltering)). "
                     + "The prompt or generation config this run uses won't match the project."
            let canvasStepCount = canvasOnly.reduce(0) { $0 + $1.count }
            if canvasStepCount > 0 {
                text += " Plus \(canvasStepCount) canvas step\(canvasStepCount == 1 ? "" : "s") "
                      + "Tanque Studio can't drive yet."
            }
            lines.append(text)
        } else if !canvasOnly.isEmpty {
            lines.append("Skipping \(Self.summarize(canvasOnly)) — Draw Things canvas operations "
                       + "Tanque Studio can't drive yet. The renders themselves are unaffected.")
        }

        if choiceStepCount > 0 {
            lines.append("\(choiceStepCount) step\(choiceStepCount == 1 ? "" : "s") set to "
                       + "\(choiceModes.joined(separator: " or ")) will go through the options in order. "
                       + "Draw Things asks you to choose; Tanque Studio can't yet.")
        }

        lines += frameProblems.map { "Video Frames: \($0) It will be sent as typed." }

        return lines
    }

    /// The whole preflight as one string, for the run log and the confirmation body.
    var message: String { summaryLines.joined(separator: " ") }

    /// Headline for the pre-run confirmation, named for whichever problem is worse.
    var confirmationTitle: String {
        producesNoImages ? "This run won't produce any images"
                         : "This run won't match the project"
    }
}
