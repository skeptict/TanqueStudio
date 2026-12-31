//
//  TalkProposal.swift
//  Tanque Studio
//
//  "Talk to the studio": a plain-words request ("warmer", "4 seeds", "portrait") goes to
//  the user's local LLM with the settings it may touch, and the reply comes back as a
//  proposed set of settings to show as a diff before anything is applied.
//
//  Everything here is pure: the system prompt, the parser and its checks. The model is
//  never trusted. Unknown keys are dropped, numbers are clamped to the drawer's own
//  ranges, and a choice that isn't one of the app's names is refused — each with a
//  reason the diff can show.
//

import Foundation

enum StudioTalk {

    // MARK: What the model may change

    /// The settings a reply may set, by the recipe catalog's ids. Ranges are the drawer's
    /// slider bounds. No model, refiner, LoRA add/remove, batch size, frames or extras.
    enum Setting: String, CaseIterable {
        case steps, guidanceScale, shift, strength, sampler, seed, seedMode, hiresFix
        /// Not catalog items: `size` and `aspect` both set the catalog's "size".
        case size, aspect
    }

    static let stepsRange: ClosedRange<Double> = 1...150
    static let cfgRange: ClosedRange<Double> = 0.5...20
    static let shiftRange: ClosedRange<Double> = 0...10
    static let strengthRange: ClosedRange<Double> = 0...1
    static let loraWeightRange: ClosedRange<Double> = 0...1.5
    static let rendersRange: ClosedRange<Double> = 1...10
    /// Our bound, not Draw Things': a canvas side outside this is a typo or a guess.
    static let sideRange: ClosedRange<Double> = 256...2048

    // MARK: The proposal

    struct Proposal {
        let state: RecipeState
        /// Nil when the reply leaves the prompt alone (or repeats it).
        let prompt: String?
        let negativePrompt: String?
        let note: String
        /// What was dropped or clamped, in plain words.
        let adjustments: [String]
        /// The settings rows, as the drawer's load diff lists them.
        let rows: [RecipeDiffRow]

        var renders: Int { state.config.batchCount }
        /// Settings plus prompt edits: the count the toast reports.
        var changeCount: Int { rows.count + (prompt == nil ? 0 : 1) + (negativePrompt == nil ? 0 : 1) }
    }

    enum ParseError: LocalizedError, Equatable {
        case notJSON
        case nothingUsable(note: String?, adjustments: [String])

        var errorDescription: String? {
            switch self {
            case .notJSON:
                return "The model didn\u{2019}t answer with settings. Try rephrasing, or pick a larger model."
            case .nothingUsable(let note, let adjustments):
                var parts = ["Nothing in the reply could be applied."]
                if let note, !note.isEmpty { parts.append("The model said: \u{201C}\(note)\u{201D}") }
                parts.append(contentsOf: adjustments)
                return parts.joined(separator: " ")
            }
        }
    }

    // MARK: response_format

    /// Only Ollama is known to accept `json_object` on `/v1/chat/completions`. LM Studio
    /// rejects it (it wants `json_schema`), Local Code answers 400 to any `response_format`,
    /// and Jan and Splash don't document it. Everyone else gets plain text and the forgiving parser.
    static func responseFormat(for provider: LLMProvider) -> [String: Any]? {
        provider == .ollama ? ["type": "json_object"] : nil
    }

    // MARK: System prompt

    /// With `lookingAtImage`, the user's message carries the image on the canvas, and the
    /// prompt says what it is and what to do with it (Talk sees the render, 2026-12-20).
    static func systemPrompt(current: RecipeState, prompt: String, negativePrompt: String,
                             lookingAtImage: Bool = false) -> String {
        let c = current.config
        let samplers = DrawThingsSampler.builtIn.map(\.name).joined(separator: " | ")
        let seedModes = DrawThingsSeedMode.all.joined(separator: " | ")
        var lines: [String] = [
            "You adjust image-generation settings for Draw Things. The user describes a change in plain words; you answer with the settings to change.",
            "",
            "Answer with ONE JSON object and nothing else, in this shape:",
            #"{"changes":[{"key":"steps","value":30}], "prompt": null, "negativePrompt": null, "renders": null, "note": "one short line"}"#,
            "",
            "Settings you may change (key: what it is, allowed values, current value):",
            "- steps: sampling steps, integer \(int(stepsRange)), now \(c.steps)",
            "- guidanceScale: text guidance (CFG), number \(num(cfgRange)), now \(RecipeCatalog.fmt(c.guidanceScale, 1))",
        ]
        if c.effectiveResolutionDependentShift {
            lines.append("- shift: NOT available now (computed from the size because Resolution Dpt. Shift is on)")
        } else {
            lines.append("- shift: noise schedule shift, number \(num(shiftRange)), now \(RecipeCatalog.fmt(c.shift, 2))")
        }
        lines += [
            "- strength: img2img strength (1 = ignore the source image), number \(num(strengthRange)), now \(RecipeCatalog.fmt(c.strength, 2))",
            "- sampler: one of \(samplers); now \(c.sampler)",
            "- seed: an integer 0...4294967295 to lock it, or \"random\"; now \(current.randomizeSeed ? "random" : "\(c.seed) locked")",
            "- seedMode: one of \(seedModes); now \(c.seedMode)",
            "- hiresFix: true or false; now \(c.hiresFix)",
            "- size: \"WIDTHxHEIGHT\" in pixels, each \(int(sideRange)); now \(c.width)x\(c.height)",
            "- aspect: \"W:H\" (e.g. \"2:3\"), or \"portrait\", \"landscape\", \"square\"; keeps the pixel count. Prefer this over size for shape changes.",
        ]
        for lora in c.loras {
            let stem = RecipeCatalog.stem(lora.file) ?? lora.file
            lines.append("- lora:\(stem): weight of this loaded LoRA, number \(num(loraWeightRange)), now \(RecipeCatalog.fmt(lora.weight, 2))")
        }
        lines += [
            "",
            "Also:",
            "- \"renders\": how many images to render one after another, each with its own seed, integer \(int(rendersRange)); now \(c.batchCount). Leave it null unless the user asks for more or fewer images (\"4 seeds\", \"a few variations\" = renders).",
            "- \"prompt\" / \"negativePrompt\": the full new text, or null to leave it. Edit the existing text; keep its subject and wording unless the user asks otherwise. Mood, color, lighting and detail requests (\"warmer\", \"less busy\") are usually prompt edits.",
            "- \"note\": one short line saying what you changed and why.",
            "",
            "Rules: change only what the request needs. Never change the model or add LoRAs. Use only the keys above. No markdown, no commentary outside the JSON.",
            "",
            "Current prompt:",
            prompt.isEmpty ? "(empty)" : prompt,
            "",
            "Current negative prompt:",
            negativePrompt.isEmpty ? "(empty)" : negativePrompt,
        ]
        if lookingAtImage { lines += ["", imageParagraph] }
        return lines.joined(separator: "\n")
    }

    /// Added when the canvas image is attached. It keeps the model on settings: a vision
    /// model left to itself describes the picture back instead of changing anything.
    static let imageParagraph = """
        The attached image is the latest render, made with the settings and prompts above. \
        Look at it to judge what the user's words mean for this picture (what is busy, too dark, \
        or wrong), then answer with setting and prompt changes in the same JSON as always. Do not \
        describe the image back; say what you saw only in "note", briefly.
        """

    private static func int(_ r: ClosedRange<Double>) -> String { "\(Int(r.lowerBound))...\(Int(r.upperBound))" }
    private static func num(_ r: ClosedRange<Double>) -> String { "\(trim(r.lowerBound))...\(trim(r.upperBound))" }

    // MARK: Parsing

    static func parse(_ reply: String, current: RecipeState, prompt: String,
                      negativePrompt: String) -> Result<Proposal, ParseError> {
        guard let json = extractJSON(reply) else { return .failure(.notJSON) }

        var state = current
        var notes: [String] = []
        let note = (json["note"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        // Models put renders and the prompts in the list as often as beside it (qwen3-vl
        // and bonsai-2, 2026-12-20). The top-level value wins; the list fills a gap.
        var topLevel: [String: Any] = [:]
        for key in ["renders", "prompt", "negativePrompt"] { topLevel[key] = json[key] }
        let listAliases = ["renders": "renders", "batchcount": "renders",
                           "prompt": "prompt", "negativeprompt": "negativePrompt"]
        for change in changeList(json["changes"]) {
            if let field = listAliases[change.key.lowercased()] {
                if topLevel[field] == nil || topLevel[field] is NSNull { topLevel[field] = change.value }
                continue
            }
            apply(key: change.key, value: change.value, to: &state, notes: &notes)
        }
        if let raw = topLevel["renders"], !(raw is NSNull) {
            if let n = number(raw) {
                state.config.batchCount = Int(clamp(n.rounded(), rendersRange, label: "Renders", notes: &notes))
            } else {
                notes.append("Renders \u{201C}\(describe(raw))\u{201D} isn\u{2019}t a number, so it was left alone.")
            }
        }

        let newPrompt = text(topLevel["prompt"]).flatMap { $0 == prompt ? nil : $0 }
        let newNegative = text(topLevel["negativePrompt"]).flatMap { $0 == negativePrompt ? nil : $0 }
        let rows = RecipeDiff.changes(from: current, to: state)

        guard !rows.isEmpty || newPrompt != nil || newNegative != nil else {
            return .failure(.nothingUsable(note: note.isEmpty ? nil : note, adjustments: notes))
        }
        return .success(Proposal(state: state, prompt: newPrompt, negativePrompt: newNegative,
                                 note: note, adjustments: notes, rows: rows))
    }

    /// `changes` as a list of `{key, value}`, also tolerating a plain `{key: value}` object.
    private static func changeList(_ raw: Any?) -> [(key: String, value: Any)] {
        if let list = raw as? [[String: Any]] {
            return list.compactMap { entry in
                guard let key = entry["key"] as? String, let value = entry["value"] else { return nil }
                return (key, value)
            }
        }
        if let dict = raw as? [String: Any] {
            return dict.keys.sorted().map { ($0, dict[$0]!) }
        }
        return []
    }

    private static func apply(key rawKey: String, value: Any, to state: inout RecipeState, notes: inout [String]) {
        let key = rawKey.trimmingCharacters(in: .whitespaces)
        if key.lowercased().hasPrefix("lora:") {
            applyLoRA(String(key.dropFirst(5)), value, &state, &notes)
            return
        }
        guard let setting = Setting(rawValue: key) ?? alias(key) else {
            notes.append("\u{201C}\(key)\u{201D} isn\u{2019}t a setting this can change, so it was dropped.")
            return
        }
        var c = state.config
        switch setting {
        case .steps:
            guard let n = numeric(value, "Steps", &notes) else { return }
            c.steps = Int(clamp(n.rounded(), stepsRange, label: "Steps", notes: &notes))
        case .guidanceScale:
            guard let n = numeric(value, "Text Guidance", &notes) else { return }
            c.guidanceScale = clamp(n, cfgRange, label: "Text Guidance", notes: &notes)
        case .shift:
            guard let n = numeric(value, "Shift", &notes) else { return }
            if c.effectiveResolutionDependentShift {
                notes.append("Shift was dropped: Resolution Dpt. Shift is on, so the shift is worked out from the size.")
                return
            }
            c.shift = clamp(n, shiftRange, label: "Shift", notes: &notes)
        case .strength:
            guard let n = numeric(value, "Strength", &notes) else { return }
            c.strength = clamp(n, strengthRange, label: "Strength", notes: &notes)
        case .sampler:
            let name = describe(value)
            guard let sampler = DrawThingsSampler.builtIn.first(where: {
                $0.name.caseInsensitiveCompare(name) == .orderedSame
                    || $0.displayName.caseInsensitiveCompare(name) == .orderedSame
            }) else {
                notes.append("Sampler \u{201C}\(name)\u{201D} isn\u{2019}t one Draw Things has, so it was dropped.")
                return
            }
            c.sampler = sampler.name
        case .seed:
            if let s = value as? String, s.lowercased() == "random" {
                state.randomizeSeed = true
            } else if let n = number(value), n >= 0, n <= Double(UInt32.max) {
                state.randomizeSeed = false
                c.seed = Int(n.rounded())
            } else {
                notes.append("Seed \u{201C}\(describe(value))\u{201D} isn\u{2019}t a seed, so it was dropped.")
                return
            }
        case .seedMode:
            let name = describe(value)
            guard let mode = DrawThingsSeedMode.all.first(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else {
                notes.append("Seed mode \u{201C}\(name)\u{201D} isn\u{2019}t one Draw Things has, so it was dropped.")
                return
            }
            c.seedMode = mode
        case .hiresFix:
            guard let b = bool(value) else {
                notes.append("Hires Fix \u{201C}\(describe(value))\u{201D} isn\u{2019}t on or off, so it was dropped.")
                return
            }
            c.hiresFix = b
        case .size:
            guard let (w, h) = parseSize(describe(value)) else {
                notes.append("Size \u{201C}\(describe(value))\u{201D} isn\u{2019}t WIDTHxHEIGHT, so it was dropped.")
                return
            }
            let clampedW = clamp(Double(w), sideRange, label: "Width", notes: &notes)
            let clampedH = clamp(Double(h), sideRange, label: "Height", notes: &notes)
            let cw = snap(clampedW), ch = snap(clampedH)
            if Double(cw) != clampedW || Double(ch) != clampedH {
                notes.append("Size \(Int(clampedW))\u{00D7}\(Int(clampedH)) was rounded to \(cw)\u{00D7}\(ch), Draw Things\u{2019} 64-pixel grid.")
            }
            c.width = cw; c.height = ch
        case .aspect:
            guard let ratio = parseAspect(describe(value), width: c.width, height: c.height) else {
                notes.append("Aspect \u{201C}\(describe(value))\u{201D} isn\u{2019}t a ratio, so it was dropped.")
                return
            }
            let size = CanvasSizing.dimensions(ratio: ratio, area: Double(c.width) * Double(c.height))
            c.width = size.w; c.height = size.h
        }
        state.config = c
    }

    private static func applyLoRA(_ name: String, _ value: Any, _ state: inout RecipeState, _ notes: inout [String]) {
        let wanted = name.trimmingCharacters(in: .whitespaces)
        guard let i = state.config.loras.firstIndex(where: {
            (RecipeCatalog.stem($0.file) ?? $0.file).caseInsensitiveCompare(wanted) == .orderedSame
                || $0.file.caseInsensitiveCompare(wanted) == .orderedSame
        }) else {
            notes.append("LoRA \u{201C}\(wanted)\u{201D} isn\u{2019}t loaded, so it was dropped (this can\u{2019}t add LoRAs).")
            return
        }
        guard let n = numeric(value, "LoRA \(wanted)", &notes) else { return }
        state.config.loras[i].weight = clamp(n, loraWeightRange, label: "LoRA \(wanted)", notes: &notes)
    }

    /// Names a model is likely to use for a key instead of the catalog's id.
    private static func alias(_ key: String) -> Setting? {
        switch key.lowercased().replacingOccurrences(of: "_", with: "") {
        case "cfg", "guidance", "guidancescale", "textguidance", "cfgscale": return .guidanceScale
        case "steps", "numsteps":                                         return .steps
        case "denoise", "denoisingstrength", "strength":                  return .strength
        case "sampler", "scheduler":                                      return .sampler
        case "seed":                                                      return .seed
        case "seedmode":                                                  return .seedMode
        case "hiresfix", "highresfix", "hires":                           return .hiresFix
        case "size", "resolution", "dimensions":                          return .size
        case "aspect", "aspectratio", "orientation":                      return .aspect
        case "shift":                                                     return .shift
        default:                                                          return nil
        }
    }

    // MARK: Values

    private static func clamp(_ value: Double, _ range: ClosedRange<Double>, label: String,
                              notes: inout [String]) -> Double {
        let clamped = min(max(value, range.lowerBound), range.upperBound)
        if clamped != value {
            notes.append("\(label) \(trim(value)) is outside \(trim(range.lowerBound))\u{2013}\(trim(range.upperBound)), so it was set to \(trim(clamped)).")
        }
        return clamped
    }

    private static func numeric(_ value: Any, _ label: String, _ notes: inout [String]) -> Double? {
        guard let n = number(value) else {
            notes.append("\(label) \u{201C}\(describe(value))\u{201D} isn\u{2019}t a number, so it was dropped.")
            return nil
        }
        return n
    }

    private static func number(_ value: Any) -> Double? {
        if let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return n.doubleValue }
        if let s = value as? String { return Double(s.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    private static func bool(_ value: Any) -> Bool? {
        if let n = value as? NSNumber { return n.boolValue }
        switch (value as? String)?.lowercased() {
        case "true", "on", "yes": return true
        case "false", "off", "no": return false
        default: return nil
        }
    }

    private static func text(_ value: Any?) -> String? {
        guard let s = value as? String else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    private static func describe(_ value: Any) -> String {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return "\(value)"
    }

    private static func trim(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%g", value)
    }

    private static func snap(_ value: Double) -> Int {
        max(64, Int((value / 64).rounded()) * 64)
    }

    private static func parseSize(_ s: String) -> (Int, Int)? {
        let parts = s.lowercased().replacingOccurrences(of: "\u{00D7}", with: "x")
            .split(separator: "x").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, let w = Int(parts[0]), let h = Int(parts[1]), w > 0, h > 0 else { return nil }
        return (w, h)
    }

    /// Width ÷ height. "portrait" flips a landscape canvas and makes a square one 3:4
    /// (the drawer's own chip); "landscape" the reverse.
    static func parseAspect(_ s: String, width: Int, height: Int) -> Double? {
        let w = Double(max(width, 1)), h = Double(max(height, 1))
        switch s.lowercased().trimmingCharacters(in: .whitespaces) {
        case "portrait", "vertical", "tall":
            return w > h ? h / w : (w == h ? 3.0 / 4.0 : w / h)
        case "landscape", "horizontal", "wide":
            return h > w ? h / w : (w == h ? 4.0 / 3.0 : w / h)
        case "square":
            return 1
        default:
            let parts = s.replacingOccurrences(of: "/", with: ":").split(separator: ":")
                .map { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard parts.count == 2, let a = parts[0], let b = parts[1], a > 0, b > 0 else { return nil }
            return a / b
        }
    }

    // MARK: JSON extraction

    /// The first JSON object in a reply, wherever it sits: bare, in a ``` fence, after
    /// some prose, or after a reasoning model's <think> block.
    static func extractJSON(_ reply: String) -> [String: Any]? {
        var text = reply
        if let end = text.range(of: "</think>", options: .backwards) {
            text = String(text[end.upperBound...])
        }
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            guard chars[i] == "{" else { i += 1; continue }
            if let end = matchingBrace(chars, from: i) {
                let candidate = String(chars[i...end])
                if let data = candidate.data(using: .utf8),
                   let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    return object
                }
            }
            i += 1
        }
        return nil
    }

    private static func matchingBrace(_ chars: [Character], from start: Int) -> Int? {
        var depth = 0, inString = false, escaped = false
        for j in start..<chars.count {
            let ch = chars[j]
            if inString {
                if escaped { escaped = false } else if ch == "\\" { escaped = true } else if ch == "\"" { inString = false }
                continue
            }
            switch ch {
            case "\"": inString = true
            case "{": depth += 1
            case "}":
                depth -= 1
                if depth == 0 { return j }
            default: break
            }
        }
        return nil
    }
}

// MARK: - What lands

extension StudioTalk {

    /// A proposal laid onto Generate as it is now, which may have moved on while the model
    /// thought. Only the settings the proposal changes are copied across, each by the
    /// catalog's own `copy`, so edits made meanwhile to anything else survive, and the
    /// card's rows are exactly what Apply writes.
    struct Landing {
        let state: RecipeState
        /// The settings rows against Generate's current settings.
        let rows: [RecipeDiffRow]
        /// Nil when the prompt would stay as it is.
        let prompt: String?
        let negativePrompt: String?
        /// The prompt rows, for the toast's count and Undo: Replace counts its rows.
        let promptRows: [RecipeDiffRow]

        var renders: Int { state.config.batchCount }
        var isEmpty: Bool { rows.isEmpty && promptRows.isEmpty }
        var allRows: [RecipeDiffRow] { rows + promptRows }
    }

    static func landing(_ proposal: Proposal, onto current: RecipeState,
                        prompt: String, negativePrompt: String) -> Landing {
        var state = current
        for row in proposal.rows {
            RecipeCatalog.item(id: row.id)?.copy(proposal.state, &state)
        }
        let newPrompt = proposal.prompt.flatMap { $0 == prompt ? nil : $0 }
        let newNegative = proposal.negativePrompt.flatMap { $0 == negativePrompt ? nil : $0 }
        var promptRows: [RecipeDiffRow] = []
        if let newPrompt {
            promptRows.append(RecipeDiffRow(id: TalkMarks.promptID, label: "Prompt", old: prompt, new: newPrompt))
        }
        if let newNegative {
            promptRows.append(RecipeDiffRow(id: TalkMarks.negativePromptID, label: "Negative Prompt",
                                            old: negativePrompt, new: newNegative))
        }
        return Landing(state: state, rows: RecipeDiff.changes(from: current, to: state),
                       prompt: newPrompt, negativePrompt: newNegative, promptRows: promptRows)
    }
}
