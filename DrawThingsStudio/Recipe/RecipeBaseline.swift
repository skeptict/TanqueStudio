//
//  RecipeBaseline.swift
//  Tanque Studio
//
//  What the recipe compares against: Draw Things' own "recommended settings" for the
//  model, worked out the way Draw Things' CLI works them out.
//
//  DT's `RecommendedSettingsResolver` (draw-things-community,
//  Apps/DrawThingsCLI/DrawThingsCLI.swift:1025–1190) starts from
//  `GenerationConfiguration.default` (Libraries/DataModels/Sources/Defaults.swift) and
//  overlays the best-matching community config. It matches on the exact model file, then
//  the same *prefix* (the filename with trailing quantization tokens stripped), then a
//  prefix that starts the model's own, then the model version — at each step preferring a
//  config whose LoRAs include the ones in use.
//
//  Ported as written except the last step: the app doesn't keep model versions
//  (`DrawThingsModel` holds a name and a filename), and guessing one from a filename is
//  how wrong-model bugs start.
//

import Foundation

/// A config the baseline can come from: one of Draw Things' bundled community presets,
/// or one of Tanque's own built-ins (`StoryFlowStorage.builtInConfigSpecs`), which cover
/// models the bundled snapshot predates — Krea 2 among them.
struct RecipePreset {
    enum Origin: Equatable { case drawThings, tanque }

    let name: String
    let origin: Origin
    /// The preset's `configuration` object, in Draw Things' JSON shape.
    let configuration: [String: Any]

    var model: String? { configuration["model"] as? String }

    var loraFiles: Set<String> {
        guard let loras = configuration["loras"] as? [[String: Any]] else { return [] }
        return Set(loras.compactMap { $0["file"] as? String })
    }
}

struct RecipeBaseline {
    let state: RecipeState
    /// Nil when no preset matched and the baseline is Draw Things' plain defaults.
    let preset: RecipePreset?

    /// "vs Krea 2 Turbo q6p" — what the recipe's header says it compared against.
    var label: String {
        preset.map { "vs \($0.name)" } ?? "vs Draw Things defaults"
    }

    /// The longer version, for the header's tooltip and VoiceOver.
    var explanation: String {
        guard let preset else {
            return "No Draw Things preset matches this model, so the recipe shows what differs from Draw Things\u{2019} own defaults."
        }
        let whose = preset.origin == .drawThings ? "Draw Things preset" : "Tanque preset"
        return "Draw Things\u{2019} recommended settings for this model: its defaults plus the \(whose) \u{201C}\(preset.name)\u{201D}. The recipe shows what differs."
    }
}

enum RecipeBaselineResolver {

    // MARK: Presets

    /// Draw Things' bundled presets, then Tanque's built-ins. Draw Things' come first: when
    /// both match, theirs is the authority. Parsed once.
    static let presets: [RecipePreset] = drawThingsPresets() + tanquePresets()

    private static func drawThingsPresets() -> [RecipePreset] {
        guard let url = Bundle.main.url(forResource: "community_models_configs", withExtension: "json"),
              let data = try? Data(contentsOf: url)
        else { return [] }
        return presets(fromCustomConfigsJSON: data, origin: .drawThings)
    }

    private static func tanquePresets() -> [RecipePreset] {
        StoryFlowStorage.builtInConfigSpecs.compactMap { spec in
            guard let data = spec.json.data(using: .utf8),
                  let configuration = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { return nil }
            return RecipePreset(name: spec.name, origin: .tanque, configuration: configuration)
        }
    }

    /// Parses a `custom_configs.json`-shaped array of `{name, configuration}`.
    static func presets(fromCustomConfigsJSON data: Data, origin: RecipePreset.Origin) -> [RecipePreset] {
        guard let entries = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return entries.compactMap { entry in
            guard let name = entry["name"] as? String, !name.isEmpty,
                  let configuration = entry["configuration"] as? [String: Any]
            else { return nil }
            return RecipePreset(name: name, origin: origin, configuration: configuration)
        }
    }

    // MARK: Matching (DT's CLI, ported)

    /// The tokens DT strips from the end of a model's stem: precision and quantization.
    private static let quantizationTokens: Set<String> = ["f16", "svd", "q5p", "q6p", "q8p", "i8x"]

    /// `krea_2_turbo_i8x.ckpt` → `krea_2_turbo`. Port of DT's `prefix(for:)`.
    static func prefix(for file: String) -> String {
        let stem = (file as NSString).deletingPathExtension
        guard !stem.isEmpty else { return "" }
        var components = stem.components(separatedBy: "_")
        while let last = components.last, quantizationTokens.contains(last) {
            components.removeLast()
        }
        return components.joined(separator: "_")
    }

    /// The preset Draw Things would treat as this model's recommendation, or nil.
    static func match(model: String, loras: Set<String>, in presets: [RecipePreset]) -> RecipePreset? {
        guard !model.isEmpty else { return nil }
        let modelPrefix = prefix(for: model)
        if let best = pick(presets, loras,
                           first: { $0.model == model },
                           second: {
                               guard !modelPrefix.isEmpty, let m = $0.model else { return false }
                               return prefix(for: m) == modelPrefix
                           }) {
            return best
        }
        return pick(presets, loras, first: {
            guard !modelPrefix.isEmpty, let m = $0.model else { return false }
            let presetPrefix = prefix(for: m)
            return !presetPrefix.isEmpty && modelPrefix.hasPrefix("\(presetPrefix)_")
        }, second: nil)
    }

    /// Port of DT's `matchWithLoRAs`: with LoRAs in use, a preset carrying all of them
    /// beats one that doesn't, at each rung; without, the first match wins.
    private static func pick(_ presets: [RecipePreset], _ loras: Set<String>,
                             first: (RecipePreset) -> Bool,
                             second: ((RecipePreset) -> Bool)?) -> RecipePreset? {
        guard !loras.isEmpty else {
            if let hit = presets.first(where: first) { return hit }
            return second.flatMap { presets.first(where: $0) }
        }
        let carriesLoRAs: (RecipePreset) -> Bool = { loras.isSubset(of: $0.loraFiles) }
        guard let second else {
            return presets.first { first($0) && carriesLoRAs($0) } ?? presets.first(where: first)
        }
        return presets.first { first($0) && carriesLoRAs($0) }
            ?? presets.first { second($0) && carriesLoRAs($0) }
            ?? presets.first(where: first)
            ?? presets.first(where: second)
    }

    // MARK: Resolving

    /// Draw Things' `GenerationConfiguration.default`, in this app's terms. The model,
    /// size and negative prompt are kept from `current`: DT sizes its default from the
    /// model's `default_scale`, which the app doesn't have.
    ///
    /// Three fields use the app's spelling of the same default rather than DT's number:
    /// - `numFrames` 0 and `fps` 0 are what `convertConfig` turns into DT's 14 and 5;
    /// - the Hires Fix first pass is 0×0 ("let Draw Things derive it from the model"),
    ///   which is what DT's own presets ship, not DT's hard-coded 448×448 default.
    static func drawThingsDefaults(keeping current: DrawThingsGenerationConfig) -> DrawThingsGenerationConfig {
        DrawThingsGenerationConfig(
            width: current.width, height: current.height,
            steps: 20, guidanceScale: 4.5, seed: -1, seedMode: "Scale Alike", sampler: "UniPC AYS",
            model: current.model, shift: 1.0, strength: 1.0, stochasticSamplingGamma: 0.3,
            batchSize: 1, batchCount: 1, numFrames: 0, fps: 0,
            negativePrompt: current.negativePrompt, loras: [],
            resolutionDependentShift: true, cfgZeroStar: false,
            refinerModel: "", refinerStart: 0.85,
            maskBlur: 1.5, maskBlurOutset: 0, preserveOriginalAfterInpaint: true,
            hiresFix: false, hiresFixWidth: 0, hiresFixHeight: 0, hiresFixStrength: 0.7)
    }

    /// The recommended settings for `current`'s model and LoRAs.
    static func resolve(for current: RecipeState, presets: [RecipePreset] = presets) -> RecipeBaseline {
        let defaults = drawThingsDefaults(keeping: current.config)
        let loras = Set(current.config.loras.map(\.file))
        guard let preset = match(model: current.config.model, loras: loras, in: presets) else {
            return RecipeBaseline(state: RecipeState(config: defaults, randomizeSeed: true), preset: nil)
        }
        var config = defaults
        DTConfigExporter.merge(dtDictionary: preset.configuration, into: &config)
        // The CLI forces the requested file: a prefix match recommends settings, not a model.
        config.model = current.config.model
        let randomize = !((preset.configuration["seed"] as? NSNumber).map { $0.intValue >= 0 } ?? false)
        return RecipeBaseline(state: RecipeState(config: config, randomizeSeed: randomize), preset: preset)
    }
}
