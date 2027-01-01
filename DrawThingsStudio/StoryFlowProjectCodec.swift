import Foundation

// MARK: - StoryFlowProjectCodec
//
// Bidirectional codec for the StoryFlow Editor project format.
//
// Round-trip contract:
//   load(url) → StoryFlowProject → save(url)  ← lossless (Codable structural encode/decode)
//   load(url) → toWorkflow() → toProject(original:) → save(url)  ← semantically lossless;
//       formatting-only differences (dict key order, moveScale JSON spacing) are acceptable.
//
// Lossless-by-preservation rule:
//   Items TanqueStudio cannot execute are stored as .passthrough steps (not as notes),
//   and re-emitted verbatim in toProject. No item is ever silently dropped or degraded.

enum StoryFlowProjectCodec {

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()

    private static let decoder = JSONDecoder()

    // MARK: — Load / Save

    static func load(from url: URL) throws -> StoryFlowProject {
        let data: Data
        do { data = try Data(contentsOf: url) } catch {
            throw StoryFlowProjectFileError.unreadable(error.localizedDescription)
        }
        guard let top = try? JSONSerialization.jsonObject(with: data) else {
            throw StoryFlowProjectFileError.notJSON
        }
        if top is [Any] { throw StoryFlowProjectFileError.pipelineExport }
        guard let object = top as? [String: Any], object["items"] is [Any] else {
            throw StoryFlowProjectFileError.noSteps
        }
        do {
            var project = try decoder.decode(StoryFlowProject.self, from: data)
            if project.projectName.isEmpty {
                project.projectName = url.deletingPathExtension().lastPathComponent
            }
            return project
        } catch let error as DecodingError {
            guard let index = error.storyFlowItemIndex else { throw StoryFlowProjectFileError.badProject }
            throw StoryFlowProjectFileError.badStep(index + 1)
        }
    }

    static func save(_ project: StoryFlowProject, to url: URL) throws {
        let data = try encoder.encode(project)
        try data.write(to: url, options: .atomic)
    }

    // MARK: — Projection: StoryFlowProject → engine model

    /// Map an editor project to the engine's executable types.
    /// Items TanqueStudio can't execute become `.passthrough` steps that carry the
    /// original `{type, value}` verbatim and re-emit them on save.
    static func toWorkflow(
        _ project: StoryFlowProject
    ) -> (workflow: Workflow, variables: [WorkflowVariable], unsupported: [String]) {
        var variables: [WorkflowVariable] = []
        var unsupported: [String] = []

        // promptTriggers → .prompt variables
        for (key, text) in project.promptTriggers.sorted(by: { $0.key < $1.key }) {
            let name = key.hasPrefix("@") ? String(key.dropFirst()) : key
            var v = WorkflowVariable(name: name, type: .prompt)
            v.promptValue = text
            variables.append(v)
        }

        // configShortcuts → .config variables
        for (key, json) in project.configShortcuts.sorted(by: { $0.key < $1.key }) {
            let name = key.hasPrefix("#") ? String(key.dropFirst()) : key
            var v = WorkflowVariable(name: name, type: .config)
            v.configJSON = json
            variables.append(v)
        }

        // wildcardShortcuts → .wildcard variables (if any)
        for (key, piped) in project.wildcardShortcuts.sorted(by: { $0.key < $1.key }) {
            guard !piped.isEmpty else { continue }
            let name = key.hasPrefix("$") ? String(key.dropFirst()) : key
            var v = WorkflowVariable(name: name, type: .wildcard)
            v.wildcardOptions = wildcardOptions(from: piped)
            variables.append(v)
        }

        // items → WorkflowSteps
        //
        // A `prompt` item becomes TWO steps: set the text, then render.
        //
        // Draw Things' pipeline has no render instruction — its `prompt` both sets the
        // text *and* fires the render (§3.2). Tanque Studio splits those, so mapping
        // `prompt` to `promptInstruction` alone left every imported Editor project with
        // nothing that renders: it walked every step and reported "Run complete" over an
        // empty gallery. That was not a quirk of one project, it was true of every
        // project the Editor has ever written.
        //
        // Synthesising the render here round-trips to exactly nothing: `toPipelineArray`
        // drops a `generate` that immediately follows a `prompt`, precisely because DT's
        // prompt already fired (see `case "generate"` there). So exports are unchanged —
        // which the reference-export comparison against the format author's own file
        // proves rather than assumes.
        let steps = steps(from: project.items, unsupported: &unsupported)

        var workflow = Workflow()
        workflow.name  = project.projectName
        workflow.steps = steps
        var source = project
        source.items = []
        workflow.sourceProject = source
        return (workflow, variables, unsupported)
    }

    static func steps(from items: [StoryFlowItem]) -> [WorkflowStep] {
        var unsupported: [String] = []
        return steps(from: items, unsupported: &unsupported)
    }

    private static func steps(from items: [StoryFlowItem], unsupported: inout [String]) -> [WorkflowStep] {
        var steps: [WorkflowStep] = []
        for item in items {
            let step = stepFromItem(item, unsupported: &unsupported)
            steps.append(step)
            if step.type == .promptInstruction {
                var render = WorkflowStep(type: .generate)
                render.label = WorkflowStepType.generate.displayName
                steps.append(render)
            }
        }
        return steps
    }

    /// The options in a `$wildcard` shortcut: one per line in current Editor files, or
    /// separated by `|` in older ones.
    static func wildcardOptions(from text: String) -> [String] {
        text.split(separator: text.contains("\n") ? "\n" : "|", omittingEmptySubsequences: true).map(String.init)
    }

    private static func stepFromItem(
        _ item: StoryFlowItem,
        unsupported: inout [String]
    ) -> WorkflowStep {
        var step = understands(item) ? knownStep(from: item, unsupported: &unsupported)
                                     : passthroughStep(for: item)
        if step.type == .passthrough {
            if !unsupported.contains(item.type) { unsupported.append(item.type) }
        } else {
            step.label = step.type.displayName
        }
        step.sourceItem = item
        step.sourceParameters = step.parameters
        return step
    }

    /// Whether a first-class item's value is in a shape the code below reads. One that
    /// isn't stays a passthrough step: falling back to a default would quietly change it.
    static func understands(_ item: StoryFlowItem) -> Bool {
        func isNumber(_ value: Any?) -> Bool { value is NSNumber }
        switch item.type {
        case "note", "prompt", "config", "canvasSave", "canvasLoad", "moodboardAdd", "moodboardLoad":
            return item.value.stringValue != nil
        case "canvasClear", "crop", "moodboardClear", "loopEnd", "generate", "pipeline":
            return item.value.boolValue == true
        case "moodboardCanvas":
            return item.value.boolValue == true || item.value.stringValue.flatMap(Double.init) != nil
        case "moveScale":
            guard let object = item.value.objectValue else { return false }
            return ["position_X", "position_Y", "canvas_scale"].allSatisfy { isNumber(object[$0]) }
        case "loop":
            if let object = item.value.objectValue {
                let start = object["start"]
                return isNumber(object["loop"]) && (start == nil || start is NSNull || isNumber(start))
            }
            if case .int = item.value { return true }
            return item.value.stringValue.flatMap { Int($0) } != nil
        default:
            return true
        }
    }

    private static func knownStep(
        from item: StoryFlowItem,
        unsupported: inout [String]
    ) -> WorkflowStep {
        var step: WorkflowStep

        switch item.type {
        case "note":
            step = WorkflowStep(type: .note)
            step.parameters["text"] = item.value.stringValue ?? ""

        case "prompt":
            step = WorkflowStep(type: .promptInstruction)
            step.parameters["text"] = item.value.stringValue ?? ""

        case "config":
            let v = item.value.stringValue ?? ""
            if v.hasPrefix("#") {
                step = WorkflowStep(type: .configInstruction)
                step.parameters["configVars"] = String(v.dropFirst())
            } else {
                step = WorkflowStep(type: .configInline)
                step.parameters["json"] = v
            }

        case "canvasClear":
            step = WorkflowStep(type: .clearCanvas)

        case "canvasSave":
            step = WorkflowStep(type: .saveCanvas)
            step.parameters["name"] = item.value.stringValue ?? ""

        case "canvasLoad":
            step = WorkflowStep(type: .loadCanvas)
            step.parameters["name"] = item.value.stringValue ?? ""

        case "moveScale":
            step = WorkflowStep(type: .moveScale)
            if let dict = item.value.objectValue {
                let x = (dict["position_X"] as? NSNumber)?.doubleValue ?? 0
                let y = (dict["position_Y"] as? NSNumber)?.doubleValue ?? 0
                let s = (dict["canvas_scale"] as? NSNumber)?.doubleValue ?? 1
                step.parameters["positionX"] = String(x)
                step.parameters["positionY"] = String(y)
                step.parameters["scale"]     = String(s)
            }

        case "crop":
            step = WorkflowStep(type: .crop)

        case "moodboardClear":
            step = WorkflowStep(type: .clearMoodboard)

        case "moodboardCanvas":
            step = WorkflowStep(type: .canvasToMoodboard)
            step.parameters["weight"] = item.value.stringValue ?? "1.0"

        case "moodboardAdd", "moodboardLoad":
            step = WorkflowStep(type: .addToMoodboard)
            step.parameters["imageVar"] = item.value.stringValue ?? ""

        case "generate", "pipeline":
            // "generate" is the TS marker for a render step (emitted by itemsFromStep(.generate)).
            // "pipeline" is the legacy DT key that the old codec produced and may appear
            // in project files saved before this mapping was corrected.
            step = WorkflowStep(type: .generate)

        case "loop":
            // The editor stores loop as an object string {"loop": N, "start": N}
            // (ITEM_CONFIGS.loop). Older TS-authored projects store a bare count
            // string. Accept both, or a 4-repeat loop imports as count
            // "{"loop":4,...}" and exports as a single pass.
            step = WorkflowStep(type: .loop)
            if let dict = item.value.objectValue {
                step.parameters["count"] = String((dict["loop"] as? NSNumber)?.intValue ?? 1)
                step.parameters["start"] = String((dict["start"] as? NSNumber)?.intValue ?? 0)
            } else {
                step.parameters["count"] = item.value.stringValue ?? "\(item.value.foundationValue)"
            }

        case "loopEnd":
            step = WorkflowStep(type: .endLoop)

        default:
            // Unknown / not-yet-executable: passthrough preserves verbatim
            step = passthroughStep(for: item)
        }

        return step
    }

    /// Build a passthrough step that carries the original item byte-equivalently.
    private static func passthroughStep(for item: StoryFlowItem) -> WorkflowStep {
        var step = WorkflowStep(type: .passthrough)
        step.parameters["itemType"] = item.type
        // Encode value as compact JSON so it round-trips exactly:
        //   Bool true  → "true"       String "foo" → "\"foo\""
        if let data = try? encoder.encode(item.value),
           let json = String(data: data, encoding: .utf8) {
            step.parameters["rawValueJSON"] = json
        } else {
            step.parameters["rawValueJSON"] = "true"
        }
        step.label = item.type
        return step
    }

    // MARK: — Reverse projection: engine model → StoryFlowProject

    /// Rebuild an editor project from the engine model.
    /// `original`, or else the project the workflow itself was loaded from, is used to:
    ///   1. Preserve `poseJSONShortcuts` and unknown top-level fields exactly.
    ///   2. Restore any shortcut-map entries not covered by current variables
    ///      (e.g. a config var that was in the file but not imported as a variable).
    ///   3. Leave out library variables that neither the file nor a step refers to, so
    ///      one project's shortcuts don't end up in another's file.
    static func toProject(
        workflow: Workflow,
        variables: [WorkflowVariable],
        original: StoryFlowProject? = nil
    ) -> StoryFlowProject {
        let original = original ?? workflow.sourceProject
        var project = StoryFlowProject(
            projectName: workflow.name,
            items: [],
            promptTriggers: [:],
            configShortcuts: [:],
            poseJSONShortcuts: original?.poseJSONShortcuts ?? [:],
            wildcardShortcuts: [:],
            extra: original?.extra ?? [:]
        )

        // Shortcut maps from variables
        let mentioned = original == nil ? [] : mentionedShortcuts(in: workflow, variables: variables)
        for v in variables {
            guard let list = shortcutList(for: v.type), let shortcut = shortcut(for: v) else { continue }
            var key = shortcut.key
            var value = shortcut.value
            if v.type == .wildcard, original?.extra["schemaVersion"] != nil {
                value = value.replacingOccurrences(of: "|", with: "\n")
            }
            if let file = original?[keyPath: list] {
                // Older files may store the name without its prefix.
                if file[key] == nil, file[v.name] != nil { key = v.name }
                if let fileValue = file[key] {
                    let atLoad = workflow.libraryValuesAtLoad?[shortcut.key] ?? fileValue
                    let sameOptions = v.type == .wildcard && wildcardOptions(from: fileValue) == v.wildcardOptions
                    if shortcut.value == atLoad || sameOptions { value = fileValue }
                } else if !mentioned.contains(shortcut.key) {
                    continue
                }
            }
            project[keyPath: list][key] = value
        }

        // Preserve any original shortcut-map entries not covered by current variables
        if let orig = original {
            for (k, v) in orig.promptTriggers  where project.promptTriggers[k]  == nil { project.promptTriggers[k]  = v }
            for (k, v) in orig.configShortcuts where project.configShortcuts[k] == nil { project.configShortcuts[k] = v }
            for (k, v) in orig.wildcardShortcuts where project.wildcardShortcuts[k] == nil { project.wildcardShortcuts[k] = v }
        }

        // Steps → items (configInstruction may expand to multiple items)
        //
        // A `.generate` that immediately follows a `.promptInstruction` is dropped, for
        // the same reason `toPipelineArray` drops it: in the project format a `prompt`
        // item already means "set the text and render", so emitting a separate generate
        // beside it would write an item the Editor never wrote.
        //
        // This is the counterpart to the render step `toWorkflow` synthesises after every
        // `prompt` item. The pair has to cancel exactly, or importing and re-saving a
        // project would grow a spurious item each time — which is precisely what the
        // round-trip tests caught when only the synthesis half existed.
        var items: [StoryFlowItem] = []
        var previousWasPromptInstruction = false
        for step in workflow.steps {
            if step.type == .generate, previousWasPromptInstruction {
                previousWasPromptInstruction = false
                continue
            }
            items.append(contentsOf: savedItems(for: step))
            previousWasPromptInstruction = (step.type == .promptInstruction)
        }
        project.items = items
        return project
    }

    // MARK: Shortcuts

    private static func shortcutList(
        for type: WorkflowVariableType
    ) -> WritableKeyPath<StoryFlowProject, [String: String]>? {
        switch type {
        case .prompt:       return \.promptTriggers
        case .config:       return \.configShortcuts
        case .wildcard:     return \.wildcardShortcuts
        case .image, .lora: return nil
        }
    }

    /// A variable as the project format stores it, or nil for kinds it has no list for.
    static func shortcut(for v: WorkflowVariable) -> (key: String, value: String)? {
        switch v.type {
        case .prompt:       return ("@\(v.name)", v.promptValue ?? "")
        case .config:       return ("#\(v.name)", v.configJSON ?? "")
        case .wildcard:     return ("$\(v.name)", (v.wildcardOptions ?? []).joined(separator: "|"))
        case .image, .lora: return nil
        }
    }

    /// Prefixed names of the variables the workflow's steps refer to, including through
    /// another variable's text. Matches by `contains`, as token expansion does.
    private static func mentionedShortcuts(in workflow: Workflow, variables: [WorkflowVariable]) -> Set<String> {
        var texts = workflow.steps.flatMap { step in
            step.type == .configInstruction
                ? (step.parameters["configVars"] ?? "").split(separator: ",").map {
                    let name = $0.trimmingCharacters(in: .whitespaces)
                    return name.hasPrefix("#") ? name : "#\(name)"
                }
                : Array(step.parameters.values)
        }
        var found: Set<String> = []
        var remaining = variables.compactMap(shortcut(for:))
        while true {
            let hits = remaining.filter { entry in texts.contains { $0.contains(entry.key) } }
            guard !hits.isEmpty else { return found }
            found.formUnion(hits.map(\.key))
            remaining.removeAll { found.contains($0.key) }
            texts = hits.map(\.value)
        }
    }

    /// Library values that differ from the file's, for `Workflow.libraryValuesAtLoad`.
    static func libraryDifferences(from project: StoryFlowProject, variables: [WorkflowVariable]) -> [String: String] {
        var result: [String: String] = [:]
        for v in variables {
            guard let list = shortcutList(for: v.type), let shortcut = shortcut(for: v) else { continue }
            let file = project[keyPath: list]
            guard let fileValue = file[shortcut.key] ?? file[v.name], fileValue != shortcut.value,
                  !(v.type == .wildcard && wildcardOptions(from: fileValue) == v.wildcardOptions) else { continue }
            result[shortcut.key] = shortcut.value
        }
        return result
    }

    // MARK: Steps

    /// The items a step saves as. A step that came from a file and wasn't edited returns
    /// its original item untouched; an edited one keeps the original's unknown fields.
    private static func savedItems(for step: WorkflowStep) -> [StoryFlowItem] {
        var items = itemsFromStep(step)
        guard let source = step.sourceItem, let rebuilt = items.first else { return items }
        if rebuilt.type == source.type, step.parameters == step.sourceParameters { return [source] }
        items[0].extra = source.extra
        if rebuilt.type == source.type, step.type == .loop || step.type == .moveScale {
            items[0].value = overlaying(rebuilt.value, on: source.value)
        }
        return items
    }

    /// `edited`'s fields written over `source`'s, keeping any others and the way the
    /// source stored the object (directly, or as JSON text).
    private static func overlaying(_ edited: StoryFlowItemValue, on source: StoryFlowItemValue) -> StoryFlowItemValue {
        guard let old = source.objectValue, var new = edited.objectValue else { return edited }
        // The current Editor's Loop has no start; don't add one that says nothing.
        if old["start"] == nil, (new["start"] as? NSNumber)?.intValue == 0 { new["start"] = nil }
        let merged = old.merging(new) { _, edited in edited }
        guard let data = try? JSONSerialization.data(withJSONObject: merged, options: [.sortedKeys]) else { return edited }
        if case .object = source {
            return (try? decoder.decode(StoryFlowItemValue.self, from: data)) ?? edited
        }
        return .string(String(decoding: data, as: UTF8.self))
    }

    /// Convert one WorkflowStep to zero or more StoryFlowItems.
    /// `.configInstruction` with comma-sep vars expands to one item per var.
    /// `.passthrough` re-emits the original item verbatim.
    private static func itemsFromStep(_ step: WorkflowStep) -> [StoryFlowItem] {
        switch step.type {

        case .note:
            return [StoryFlowItem(type: "note", value: .string(step.parameters["text"] ?? ""))]

        case .promptInstruction:
            return [StoryFlowItem(type: "prompt", value: .string(step.parameters["text"] ?? ""))]

        case .configInstruction:
            // One editor config item per referenced variable name
            let names = (step.parameters["configVars"] ?? "")
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            return names.map { name in
                let clean = name.hasPrefix("#") ? String(name.dropFirst()) : name
                return StoryFlowItem(type: "config", value: .string("#\(clean)"))
            }

        case .configInline:
            return [StoryFlowItem(type: "config", value: .string(step.parameters["json"] ?? "{}"))]

        case .clearCanvas:
            return [StoryFlowItem(type: "canvasClear", value: .bool(true))]

        case .saveCanvas:
            return [StoryFlowItem(type: "canvasSave", value: .string(step.parameters["name"] ?? ""))]

        case .loadCanvas:
            return [StoryFlowItem(type: "canvasLoad", value: .string(step.parameters["name"] ?? ""))]

        case .moveScale:
            let x = Double(step.parameters["positionX"] ?? "0") ?? 0
            let y = Double(step.parameters["positionY"] ?? "0") ?? 0
            let s = Double(step.parameters["scale"]     ?? "1") ?? 1
            let json = "{\"position_X\": \(fmtNum(x)), \"position_Y\": \(fmtNum(y)), \"canvas_scale\": \(fmtNum(s))}"
            return [StoryFlowItem(type: "moveScale", value: .string(json))]

        case .crop:
            return [StoryFlowItem(type: "crop", value: .bool(true))]

        case .clearMoodboard:
            return [StoryFlowItem(type: "moodboardClear", value: .bool(true))]

        case .canvasToMoodboard:
            return [StoryFlowItem(type: "moodboardCanvas", value: .string(step.parameters["weight"] ?? "1.0"))]

        case .addToMoodboard:
            return [StoryFlowItem(type: "moodboardAdd", value: .string(step.parameters["imageVar"] ?? ""))]

        case .loop:
            // Emit the editor's object shape so a TS-authored loop reopens in the
            // StoryFlow Editor with its count and start intact.
            let count = Int(step.parameters["count"] ?? "1") ?? 1
            let start = Int(step.parameters["start"] ?? "0") ?? 0
            return [StoryFlowItem(type: "loop", value: .string("{\"loop\":\(count),\"start\":\(start)}"))]

        case .endLoop:
            return [StoryFlowItem(type: "loopEnd", value: .bool(true))]

        case .clearPrompt:
            // No DT pipeline equivalent; drop rather than emit a misleading note
            return []

        case .generate:
            // In DT's pipeline the "prompt" instruction IS the render trigger —
            // there is no separate "generate" key. Emit a marker so toPipelineArray
            // can re-issue the last accumulated prompt when it hits this step.
            return [StoryFlowItem(type: "generate", value: .bool(true))]

        case .passthrough:
            // Re-emit the original item verbatim
            let itemType = step.parameters["itemType"] ?? "unknown"
            // Decode through StoryFlowItemValue itself rather than re-implementing
            // its type ladder here. The hand-rolled version tried only Bool then
            // String and fell back to `true`, so numeric items (frames, frames8,
            // moodboardRemove) came back as `true` — a frame count of 1 became a
            // flag, and moodboardRemove 0 became true. Delegating keeps this in
            // step with the enum automatically.
            guard let rawJSON = step.parameters["rawValueJSON"],
                  let data = rawJSON.data(using: .utf8),
                  let value = try? decoder.decode(StoryFlowItemValue.self, from: data) else {
                return [StoryFlowItem(type: itemType, value: .bool(true))]
            }
            return [StoryFlowItem(type: itemType, value: value)]
        }
    }

    /// Collapse runs of whitespace to single spaces, matching the editor's
    /// `.replace(/\s+/g, ' ')` on pipeline export for note/interrogate/enhance.
    private static func collapsingWhitespace(_ s: String) -> String {
        s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// Format a Double as an integer string when it is a whole number, otherwise as a decimal.
    /// Keeps moveScale JSON values like `0` and `576` matching the editor's output.
    private static func fmtNum(_ d: Double) -> String {
        d.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(d)) : String(d)
    }

    // MARK: — Shared prompt token expansion

    /// Expand `@key` tokens in `text` using a promptTriggers map.
    /// Keys may be stored with or without the leading `@`; both are matched.
    /// `$wildcard` tokens are intentionally NOT expanded here — resolution is
    /// non-deterministic (random pick) and belongs only in the engine at run time.
    static func expandPromptTokens(_ text: String, promptTriggers: [String: String]) -> String {
        var result = text
        for (key, value) in promptTriggers {
            let token = key.hasPrefix("@") ? key : "@\(key)"
            if result.contains(token) {
                result = result.replacingOccurrences(of: token, with: value)
            }
        }
        return result
    }

    // MARK: — Pipeline array export

    /// Convert a StoryFlowProject to the flat pipeline instruction array consumed
    /// by DT's JavaScript pipeline runner. Transform rules:
    ///   1. Shape:        {type,value} → {type: value}
    ///   2. Config ref:   "#shortcut"  → parse configShortcuts[key] → JSON object
    ///   3. Config inline: string JSON → parsed JSON object
    ///   4. Prompt:       @tokens expanded from promptTriggers
    ///   5. MoveScale:    JSON string  → parsed JSON object
    ///   6. Append:       {"end": true}
    ///   Note: $wildcard tokens are left unexpanded (non-deterministic).
    static func toPipelineArray(_ project: StoryFlowProject) -> [[String: Any]] {
        instructions(for: project.items, in: project) + [["end": true]]
    }

    private static func instructions(for items: [StoryFlowItem], in project: StoryFlowProject) -> [[String: Any]] {
        var result: [[String: Any]] = []
        // The re-emit hack is gone (2026-07-27, Phase 3 step 1).
        //
        // It carried `lastPrompt`/`prevWasPrompt` so that a `generate` following a
        // config swap could re-send the previous prompt text — necessary while
        // Tanque Studio's accumulator survived a render and Draw Things' did not.
        // Now that `.generate` clears the accumulator here too (StoryFlowEngine),
        // the mapping is one-to-one and needs no state at all:
        //
        //   project `prompt`   → {"prompt": text}   set, render, clear — identical
        //                                            in both engines
        //   project `generate` → {"prompt": ""}     render whatever `concat` holds
        //
        // A bare generate now renders the accumulated `concat` rather than a
        // re-sent copy of an earlier prompt, which is what Draw Things does.
        for item in StoryFlowRunPlan.items(for: items) {
            switch item.type {

            case "selector" where item.selectorOptions != nil:
                var selector = item.value.objectValue ?? [:]
                selector["options"] = (item.selectorOptions ?? []).filter { !$0.isOff }.map { option -> [String: Any] in
                    let steps = instructions(for: option.items, in: project)
                    return ["name": option.name.isEmpty ? optionName(for: option.items) : option.name, "items": steps]
                }
                result.append(["selector": selector])

            case "rawInstruction" where item.value.objectValue != nil:
                // Holds a whole instruction as typed, so it's written as is.
                result.append(item.value.objectValue ?? [:])

            case "concat", "prefix":
                result.append([item.type: item.value.stringValue.map {
                    expandPromptTokens($0, promptTriggers: project.promptTriggers)
                } ?? item.value.foundationValue])

            case "enhance", "interrogate":
                result.append([item.type: item.value.stringValue.map(collapsingWhitespace) ?? item.value.foundationValue])

            case "frames" where item.value.objectValue?["frames"] is NSNumber:
                // Saved with its video model; the pipeline takes the count alone.
                result.append(["frames": item.value.objectValue?["frames"] ?? 1])

            case "poseJSON" where item.value.stringValue?.isEmpty == true,
                 "config" where item.value.stringValue?.isEmpty == true:
                // Nothing filled in. The pipeline refuses a whole export over one of these.
                continue

            case "poseJSON" where project.poseJSONShortcuts[item.value.stringValue ?? ""] != nil:
                let pose = StoryFlowItemValue.string(project.poseJSONShortcuts[item.value.stringValue ?? ""] ?? "")
                result.append(["poseJSON": pose.objectValue ?? pose.foundationValue])

            case "note":
                // The editor collapses whitespace runs to single spaces for
                // note/interrogate/enhance on pipeline export
                // (StoryflowEditor_260725.html:2283), but deliberately does NOT
                // for prompt/negPrompt/concat, which keep their newlines.
                result.append(["note": collapsingWhitespace(item.value.stringValue ?? "")])

            case "sweep":
                // Editor 260725 coerces numeric-looking sweep cards to real JSON
                // numbers on export (StoryflowEditor_260725.html:2296-2306). The
                // form stores every card as a string, so without this a numeric
                // parameter is assigned a string — the pipeline does
                // `configuration[paramName] = pickedValue` with no coercion of
                // its own. The project format keeps the strings; only the export
                // converts. Non-numeric cards (model filenames) stay strings.
                if var obj = item.value.objectValue {
                    if let cards = obj["cards"] as? [Any] {
                        obj["cards"] = cards.map { card -> Any in
                            guard let s = card as? String else { return card }
                            let trimmed = s.trimmingCharacters(in: .whitespaces)
                            guard !trimmed.isEmpty, let n = Double(trimmed) else { return card }
                            return n.truncatingRemainder(dividingBy: 1) == 0 && abs(n) < 1e15
                                ? Int(n) as Any : n as Any
                        }
                    }
                    result.append(["sweep": obj])
                } else {
                    result.append(["sweep": item.value.foundationValue])
                }

            case "canvasClear":
                result.append(["canvasClear": true])

            case "crop":
                result.append(["crop": true])

            case "canvasSave":
                result.append(["canvasSave": item.value.stringValue ?? ""])

            case "canvasLoad":
                result.append(["canvasLoad": item.value.stringValue ?? ""])

            case "generate", "pipeline":
                // "generate" is the TS marker; "pipeline" is the legacy key from
                // old project imports stored as passthrough steps.
                //
                // If this generate immediately follows a prompt, the render already
                // fired (DT's prompt IS the render). Drop it to avoid a duplicate.
                // Otherwise re-emit the last accumulated prompt so DT fires again.
                result.append(["prompt": ""])

            case "prompt":
                let raw = item.value.stringValue ?? ""
                if raw.contains("$") {
                    // $wildcard tokens intentionally unexpanded in pipeline export
                    print("[StoryFlowProjectCodec] WARNING: prompt contains $wildcard tokens — left unexpanded in pipeline export")
                }
                let expanded = expandPromptTokens(raw, promptTriggers: project.promptTriggers)
                result.append(["prompt": expanded])

            case "config":
                let v = item.value.stringValue ?? ""
                if v.hasPrefix("#") {
                    // Config shortcut: look up and expand to full JSON object
                    if let json = project.configShortcuts[v], !json.isEmpty,
                       let data = json.data(using: .utf8),
                       let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                        result.append(["config": obj])
                    } else {
                        // Shortcut not found or empty — skip and emit a note so the
                        // DT pipeline shows what's missing rather than silently failing.
                        print("[StoryFlowProjectCodec] WARNING: config shortcut '\(v)' has no JSON — skipped in pipeline export")
                        result.append(["note": "⚠️ config shortcut \(v) has no JSON — populate this variable in TS Variables panel"])
                    }
                } else if let obj = item.value.objectValue {
                    // Inline config JSON string → parsed object
                    result.append(["config": obj])
                } else {
                    result.append(["config": v])
                }

            case "moveScale":
                result.append(["moveScale": item.value.objectValue ?? item.value.foundationValue])

            case "loop":
                // DT pipeline expects loop value as an object: {loop: N, start: N}.
                // The item value is either that object already (editor-authored)
                // or a bare count string (older TS-authored projects).
                if let dict = item.value.objectValue {
                    let loopCount = (dict["loop"] as? NSNumber)?.intValue ?? 1
                    let start = (dict["start"] as? NSNumber)?.intValue ?? 0
                    result.append(["loop": ["loop": loopCount, "start": start] as [String: Any]])
                } else {
                    let count = item.value.stringValue.flatMap { Int($0) }
                        ?? (item.value.foundationValue as? Int) ?? 1
                    result.append(["loop": ["loop": count, "start": 0] as [String: Any]])
                }

            case "loopEnd":
                result.append(["loopEnd": true])

            case "moodboardCanvas", "moodboardLoad":
                // DT expects a flag (bool true). TS stores a weight string for
                // moodboardCanvas, but DT's pipeline has no per-item weight param —
                // weights are a separate moodboardWeights instruction. Emit the flag.
                result.append([item.type: true])

            case "moodboardClear":
                result.append(["moodboardClear": true])

            case "frames8":
                // Editor-only distinction: frames8 is the 25fps (LTX) slider,
                // frames the 16fps (Wan) one. Both export to the pipeline as
                // "frames" — there is no frames8 key in allowedKeys, so emitting
                // it verbatim fails preflight as an unknown instruction.
                // Kept as frames8 in the project format, which is where the
                // fps distinction lives.
                switch item.value {
                case .int(let i):    result.append(["frames": i])
                case .double(let d): result.append(["frames": d])
                case .string(let s): result.append(["frames": Int(s) ?? 1])
                case .bool:          result.append(["frames": 1])
                case .array, .object, .null:
                    result.append(["frames": item.value.foundationValue])
                }

            default:
                // Unknown / passthrough: emit {type: value}.
                //
                // Object-valued instructions (wildcard, sweep, size, inpaintTools,
                // framesDialog, xlMagic, maskBody, adaptSize, moodboardWeights, …)
                // are stored by the editor as a JSON *string*, but the pipeline's
                // allowedKeys table types them as "object" and rejects a string at
                // preflight. Parse before emitting — same treatment `config` and
                // `moveScale` already get above.
                switch item.value {
                case .bool(let b):   result.append([item.type: b])
                case .int(let i):    result.append([item.type: i])
                case .double(let d): result.append([item.type: d])
                case .string(let s):
                    if let data = s.data(using: .utf8),
                       let obj = try? JSONSerialization.jsonObject(with: data),
                       obj is [String: Any] || obj is [Any] {
                        result.append([item.type: obj])
                    } else {
                        result.append([item.type: s])
                    }
                case .array, .object, .null:
                    result.append([item.type: item.value.foundationValue])
                }
            }
        }

        return result
    }

    /// A short label for a Selector option that wasn't given a name.
    private static func optionName(for items: [StoryFlowItem]) -> String {
        guard let item = items.first else { return "" }
        guard let text = item.value.stringValue, !text.isEmpty else { return item.type }
        let label = "\(item.type): \"\(collapsingWhitespace(text))\""
        return label.count > 28 ? label.prefix(27) + "\u{2026}" : label
    }

    /// Serialize the pipeline instruction array to a JSON string.
    static func exportPipelineJSON(_ project: StoryFlowProject) throws -> String {
        let array = toPipelineArray(project)
        let data = try JSONSerialization.data(withJSONObject: array, options: [.prettyPrinted, .sortedKeys])
        guard let str = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadUnknownStringEncoding)
        }
        return str
    }
}

private extension DecodingError {
    /// The position in `items` this error came from, if it came from one.
    var storyFlowItemIndex: Int? {
        let path: [CodingKey]
        switch self {
        case .typeMismatch(_, let c), .valueNotFound(_, let c), .keyNotFound(_, let c), .dataCorrupted(let c):
            path = c.codingPath
        @unknown default:
            return nil
        }
        guard path.count > 1, path[0].stringValue == "items" else { return nil }
        return path[1].intValue
    }
}
