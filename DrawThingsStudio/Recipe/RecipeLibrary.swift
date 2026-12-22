//
//  RecipeLibrary.swift
//  Tanque Studio
//
//  Saved recipes, and the loads the recipe drawer puts behind a diff.
//
//  "Your recipes" are StoryFlow's `#config` variables — the store Ned's saved configs and
//  the six built-ins already live in, and the one the Render Queue's and Story Studio's
//  "Use a recipe…" menus list. No new store, no new UserDefaults key. Where a
//  recipe came from goes in the variable's existing `notes`, as its first line.
//

import Foundation

/// A recipe the drawer can load: a saved `#config` variable, one of your Draw Things
/// configs, or a Draw Things preset. Read-only except for saved, non-built-in ones.
struct RecipeEntry: Identifiable {
    enum Kind: Equatable {
        case saved(id: UUID, isBuiltIn: Bool)
        case drawThingsCustom
        case drawThingsPreset
    }

    let id: String
    let name: String
    let kind: Kind
    let json: String
    let notes: String?

    var model: String? {
        let dict = RecipeLibrary.dictionary(fromJSON: json)
        let object = dict?["configuration"] as? [String: Any] ?? dict
        return (object?["model"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Where the recipe's model is, for the server in use now.
    var place: ModelAvailability.Place { ModelAvailability.placeOnCurrentServer(of: model) }

    /// The provenance line a load from this entry records.
    var provenance: String {
        switch kind {
        case .saved:            return "From recipe \u{201C}\(name)\u{201D}"
        case .drawThingsCustom: return "From your Draw Things config \u{201C}\(name)\u{201D}"
        case .drawThingsPreset: return "From Draw Things preset \u{201C}\(name)\u{201D}"
        }
    }

    var isDeletable: Bool {
        if case .saved(_, let isBuiltIn) = kind { return !isBuiltIn }
        return false
    }
}

enum RecipeLibrary {

    /// The three groups' names, the same on every screen that lists recipes.
    static let savedTitle = "Your recipes"
    static let customTitle = "Your Draw Things configs"
    static let presetsTitle = "Draw Things presets"

    // MARK: Listing

    /// Saved `#config` variables, built-ins included, by name.
    static func savedEntries(from variables: [WorkflowVariable]) -> [RecipeEntry] {
        variables
            .filter { $0.type == .config && $0.configJSON != nil }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .map { v in
                RecipeEntry(id: "saved-\(v.id.uuidString)", name: v.name,
                            kind: .saved(id: v.id, isBuiltIn: v.isBuiltIn),
                            json: v.configJSON ?? "{}", notes: v.notes)
            }
    }

    static func entries(from raw: [DTRawConfig], kind: RecipeEntry.Kind) -> [RecipeEntry] {
        raw.enumerated().map { index, config in
            let prefix = kind == .drawThingsPreset ? "dt-preset" : "dt-custom"
            return RecipeEntry(id: "\(prefix)-\(index)-\(config.name)", name: config.name,
                               kind: kind, json: config.json, notes: nil)
        }
    }

    /// The entries whose name or model contains `text`. All of them when it's blank.
    static func filter(_ entries: [RecipeEntry], by text: String) -> [RecipeEntry] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return entries }
        return entries.filter {
            $0.name.localizedCaseInsensitiveContains(query)
                || ($0.model?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    /// "qwen_image_2.1_q8p · UniPC Trailing · 40 steps": what a list shows under the name.
    static func summary(of entry: RecipeEntry) -> String {
        guard let dict = dictionary(fromJSON: entry.json) else { return "" }
        let config = DrawThingsGenerationConfig.projecting(dtJSON: dict, keepingCanvasFrom: .init()).config
        return [entry.model.map { RecipeCatalog.stem($0) ?? $0 },
                dict["sampler"] == nil ? nil : config.sampler,
                dict["steps"] == nil ? nil : "\(config.steps) steps"]
            .compactMap { $0 }.joined(separator: " \u{00B7} ")
    }

    /// `entries` grouped by where their model is, in a fixed order, each group keeping its
    /// own. One untitled group when nothing could be checked.
    static func groupedByPlace(_ entries: [RecipeEntry],
                               place: (RecipeEntry) -> ModelAvailability.Place = \.place)
        -> [(title: String?, entries: [RecipeEntry])] {
        let groups = Dictionary(grouping: entries, by: place)
        if groups.keys.allSatisfy({ $0 == .unknown }) { return [(nil, entries)] }
        return ModelAvailability.Place.allCases.compactMap { place in
            groups[place].map { (place.groupTitle, $0) }
        }
    }

    // MARK: Loading

    /// What loading `json` would make Generate's settings. A refresh, not a
    /// merge: canvas size and (absent a replacement) the model survive, everything else
    /// comes from the recipe or the defaults. A recipe with a seed locks it; one without
    /// turns Randomize on. Nil if `json` isn't a JSON object.
    static func proposal(fromJSON json: String, current: RecipeState) -> RecipeState? {
        guard let dict = dictionary(fromJSON: json) else { return nil }
        let projected = DrawThingsGenerationConfig.projecting(dtJSON: dict, keepingCanvasFrom: current.config)
        return RecipeState(config: projected.config, randomizeSeed: projected.needsRandomSeed)
    }

    static func dictionary(fromJSON json: String) -> [String: Any]? {
        guard let data = json.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    // MARK: Saving

    /// The recipe as Draw Things JSON — the shape the built-ins use and both Draw Things
    /// and StoryFlow read. Differs from the clipboard export where a recipe means more:
    /// - the seed is written only when it's locked: a recipe saved with Randomize on
    ///   must not pin whatever seed happened to be rolled last;
    /// - CFG Zero\* left on auto is left out rather than written as off;
    /// - XL Magic sizes travel when set (the clipboard never carried them).
    static func recipeJSON(for state: RecipeState) -> String? {
        guard let compact = DTConfigExporter.encodeDTClipboard(config: state.config),
              let data = compact.data(using: .utf8),
              var dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return nil }
        let config = state.config
        if state.randomizeSeed { dict.removeValue(forKey: "seed") }
        if config.cfgZeroStar == nil { dict.removeValue(forKey: "cfgZeroStar") }
        let xl: [(String, String, Int, Int)] = [
            ("originalImageWidth", "originalImageHeight", config.originalImageWidth, config.originalImageHeight),
            ("targetImageWidth", "targetImageHeight", config.targetImageWidth, config.targetImageHeight),
            ("negativeOriginalImageWidth", "negativeOriginalImageHeight",
             config.negativeOriginalImageWidth, config.negativeOriginalImageHeight),
        ]
        for (wKey, hKey, w, h) in xl where w > 0 && h > 0 {
            dict[wKey] = w
            dict[hKey] = h
        }
        return DTConfigImporter.prettyJSON(dict)
    }

    /// A new `#config` variable holding `state`. Pure: the caller saves it.
    static func makeVariable(name: String, state: RecipeState, provenance: String,
                             date: Date = Date()) -> WorkflowVariable? {
        guard let json = recipeJSON(for: state) else { return nil }
        var variable = WorkflowVariable(name: name, type: .config)
        variable.configJSON = json
        variable.notes = "\(provenance) \u{00B7} \(dateString(date))"
        return variable
    }

    // MARK: Pasting

    /// A Draw Things config read off the clipboard, ready to save under a name.
    struct PastedRecipe {
        /// The config's own name, when it was copied out of a `custom_configs.json`.
        let name: String?
        let configuration: [String: Any]

        var model: String? { (configuration["model"] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        /// The seed a load would lock. Nil when it would randomize.
        var seed: Int? { (configuration["seed"] as? NSNumber).flatMap { $0.intValue < 0 ? nil : $0.intValue } }

        /// "qwen_image_2.1_q8p · 40 steps · 1024×1024", with only what the config carries.
        var summary: String {
            var parts: [String] = []
            if let model { parts.append(RecipeCatalog.stem(model) ?? model) }
            if let steps = (configuration["steps"] as? NSNumber)?.intValue { parts.append("\(steps) steps") }
            if let w = (configuration["width"] as? NSNumber)?.intValue,
               let h = (configuration["height"] as? NSNumber)?.intValue { parts.append("\(w)\u{00D7}\(h)") }
            return parts.isEmpty ? "No model named" : parts.joined(separator: " \u{00B7} ")
        }
    }

    /// Draw Things copies these with every config, whatever the model, so a paste has never
    /// applied them (see `DTConfigExporter.merge`). A recipe would, so they are dropped.
    private static let xlSizeKeys = ["originalImageWidth", "originalImageHeight", "targetImageWidth",
                                     "targetImageHeight", "negativeOriginalImageWidth", "negativeOriginalImageHeight"]

    /// Reads one config from pasted text: what Draw Things copies, or a `{name,
    /// configuration}` entry from its config file, alone or in an array. Nil when the text
    /// isn't JSON or holds no Draw Things setting.
    static func pastedRecipe(from text: String) -> PastedRecipe? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) else { return nil }
        let entries = object as? [[String: Any]]
        guard let entry = object as? [String: Any] ?? (entries?.count == 1 ? entries?.first : nil) else { return nil }
        var configuration = entry["configuration"] as? [String: Any] ?? entry
        guard configuration.keys.contains(where: { DTConfigKeyCatalog.row($0) != nil }) else { return nil }
        for key in xlSizeKeys { configuration[key] = nil }
        let name = (entry["configuration"] == nil ? nil : entry["name"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return PastedRecipe(name: name?.isEmpty == false ? name : nil, configuration: configuration)
    }

    static func suggestedName(for pasted: PastedRecipe, existing: Set<String>) -> String {
        uniqueName(pasted.name ?? pasted.model.flatMap(RecipeCatalog.stem) ?? "Recipe", existing: existing)
    }

    /// The pasted config as a recipe, with every setting it carried. Pure: the caller saves it.
    static func makeVariable(name: String, pasted: PastedRecipe, date: Date = Date()) -> WorkflowVariable? {
        guard let json = DTConfigImporter.prettyJSON(pasted.configuration) else { return nil }
        var variable = WorkflowVariable(name: name, type: .config)
        variable.configJSON = json
        variable.notes = "Pasted \u{00B7} \(dateString(date))"
        return variable
    }

    /// The provenance a save records: where the settings last came from, if they still
    /// match that load, otherwise that they were set in Generate.
    static func provenance(current: RecipeState, lastLoad: RecipeSession.LoadRecord?) -> String {
        guard let lastLoad,
              RecipeDiff.changes(from: lastLoad.state, to: current).isEmpty
        else { return "Saved in Generate" }
        return lastLoad.provenance
    }

    /// A name for a new recipe that doesn't clash with `existing`: "Krea 2 Turbo recipe",
    /// then "… 2", "… 3".
    static func suggestedName(for state: RecipeState, existing: Set<String>) -> String {
        uniqueName(RecipeCatalog.stem(state.config.model).map { "\($0) recipe" } ?? "Recipe", existing: existing)
    }

    static func uniqueName(_ base: String, existing: Set<String>) -> String {
        guard existing.contains(base) else { return base }
        var n = 2
        while existing.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }

    static func dateString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = "d MMM yyyy"
        return formatter.string(from: date)
    }
}
