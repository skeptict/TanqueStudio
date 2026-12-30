//
//  RecipeBaseline.swift
//  Tanque Studio
//
//  What the recipe compares against: Draw Things' own "recommended settings" for the
//  model, written to match the results of Draw Things' CLI.
//
//  The baseline is Draw Things' default settings with the best-matching preset laid over
//  them. A preset matches on the exact model file, then the same *prefix* (the filename
//  with trailing quantization tokens stripped), then a prefix that starts the model's own.
//  A preset whose LoRAs include the ones in use is preferred, but an exact or same-prefix match without them beats a looser one with them.
//
//  Draw Things' CLI also tries the model version last. The app doesn't keep versions
//  (`DrawThingsModel` holds a name and a filename), and guessing one from a filename is
//  how wrong-model bugs start.
//

import Foundation

/// A config the baseline can come from: one of Draw Things' own presets,
/// or one of Tanque's own built-ins (`StoryFlowStorage.builtInConfigSpecs`), which cover
/// models Draw Things has no preset for.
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

    /// Draw Things' presets, then Tanque's built-ins. Draw Things' come first: when both
    /// match, theirs is the authority. Its list can change while the app runs.
    static var presets: [RecipePreset] { DrawThingsPresets.shared.recipePresets + tanque }

    private static let tanque: [RecipePreset] = tanquePresets()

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

    // MARK: Matching

    /// How closely a preset's model relates to the requested one.
    private enum Fit {
        case exact, family, parent
    }

    private static let precisionTags: Set<String> = ["f16", "svd", "q5p", "q6p", "q8p", "i8x"]

    /// The model file's family name: no extension and no trailing precision tags.
    /// Empty when the name consists only of tags.
    static func prefix(for file: String) -> String {
        let name = (file as NSString).deletingPathExtension
        var parts = name.components(separatedBy: "_")
        while let last = parts.last, precisionTags.contains(last) {
            parts.removeLast()
        }
        return parts.joined(separator: "_")
    }

    /// The recommended preset for a model file, or nil when none is related to it.
    /// A preset that includes all of `loras` is preferred, but an exact or family fit
    /// without them still beats a parent fit. Earlier presets win ties.
    static func match(model: String, loras: Set<String>, in presets: [RecipePreset]) -> RecipePreset? {
        guard !model.isEmpty else { return nil }

        let family = prefix(for: model)
        let candidates = presets.compactMap { preset in
            fit(of: preset, model: model, family: family).map { (preset: preset, fit: $0) }
        }

        // With no LoRAs requested every preset carries them, so this order covers both cases.
        let priorities: [(fit: Fit, needsLoras: Bool)] = [
            (.exact, true), (.family, true),
            (.exact, false), (.family, false),
            (.parent, true), (.parent, false)
        ]
        for priority in priorities {
            let winner = candidates.first {
                $0.fit == priority.fit
                    && (!priority.needsLoras || loras.isSubset(of: $0.preset.loraFiles))
            }
            if let winner { return winner.preset }
        }
        return nil
    }

    /// The closest fit between a preset and the requested model, or nil if they are unrelated.
    private static func fit(of preset: RecipePreset, model: String, family: String) -> Fit? {
        guard let presetModel = preset.model else { return nil }
        if presetModel == model { return .exact }

        let presetFamily = prefix(for: presetModel)
        if presetFamily.isEmpty { return nil }
        if presetFamily == family { return .family }
        return family.hasPrefix(presetFamily + "_") ? .parent : nil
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
