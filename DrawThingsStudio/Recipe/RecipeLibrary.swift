//
//  RecipeLibrary.swift
//  Tanque Studio
//
//  Saved recipes, and the loads the recipe drawer puts behind a diff.
//
//  "Your recipes" are StoryFlow's `#config` variables — the store Ned's saved configs and
//  the six built-ins already live in, and the one the Render Queue's and Story Studio's
//  "Use a saved config…" menus list. No new store, no new UserDefaults key. Where a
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

    // MARK: Loading

    /// What loading `json` would make Generate's settings. A refresh, as Choose Config…
    /// is: canvas size and (absent a replacement) the model survive, everything else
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
        let base: String
        if let stem = RecipeCatalog.stem(state.config.model) {
            base = "\(stem) recipe"
        } else {
            base = "Recipe"
        }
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
