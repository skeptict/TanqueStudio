//
//  RecipeModel.swift
//  Tanque Studio
//
//  The recipe drawer's vocabulary: which of Generate's settings it knows, which drawer
//  section edits each one, how each reads as a chip, and how two sets of settings differ.
//
//  Comparison is by the *displayed* value. Two values that print the same ("CFG 3.5")
//  are the same setting to the person reading them, and a row reading "3.5 → 3.5" would
//  be worse than no row. Each item's format is therefore as precise as its slider.
//

import Foundation
import DrawThingsClient

/// Generate's settings as the recipe compares them: the config plus Randomize, which
/// lives in `AppSettings` rather than the config but decides what "seed" means.
struct RecipeState {
    var config: DrawThingsGenerationConfig
    var randomizeSeed: Bool

    /// What Send Config would install from an image's metadata, worked out on a copy so
    /// the drawer can show the difference first: the projection `applyMetadataToConfig`
    /// runs, with the canvas kept from `current`. Randomize is left alone unless the
    /// image has no seed. Used by the drawer's Send Config / Send All and Assist's
    /// Config / Both.
    static func fromImage(_ meta: PNGMetadata, current: RecipeState) -> RecipeState {
        var (config, needsRandomSeed) = DrawThingsGenerationConfig.projecting(
            metadata: meta, keepingCanvasFrom: current.config)
        if !meta.loras.isEmpty {
            config.loras = meta.loras.map {
                DrawThingsGenerationConfig.LoRAConfig(file: $0.file, weight: $0.weight, mode: $0.mode)
            }
        }
        return RecipeState(config: config, randomizeSeed: needsRandomSeed || current.randomizeSeed)
    }
}

/// The drawer sections a chip can open. `title` is the section's own title, which the
/// drawer also uses as its scroll id.
enum RecipeSection: String, CaseIterable, Identifiable {
    case model, loras, canvasSize, parameters, hiresFix, tiling, xlMagic, img2img

    var id: String { rawValue }

    var title: String {
        switch self {
        case .model:      return "Model"
        case .loras:      return "LoRAs"
        case .canvasSize: return "Canvas Size"
        case .parameters: return "Parameters"
        case .hiresFix:   return "Hires Fix"
        case .tiling:     return "Tiling"
        case .xlMagic:    return "XL Magic"
        case .img2img:    return "img2img & Moodboard"
        }
    }
}

/// The quick editor a chip's popover offers. Settings without one (model, sampler,
/// LoRAs, size) are edited in their section; the popover only opens it.
enum RecipeEditor {
    case stepper(get: (DrawThingsGenerationConfig) -> Double,
                 set: (inout DrawThingsGenerationConfig, Double) -> Void,
                 step: Double, range: ClosedRange<Double>)
    case toggle(get: (DrawThingsGenerationConfig) -> Bool,
                set: (inout DrawThingsGenerationConfig, Bool) -> Void)
    case randomize
    /// One of a few named values (an extra such as Compression Artifacts).
    case choice(options: [String],
                get: (DrawThingsGenerationConfig) -> String,
                set: (inout DrawThingsGenerationConfig, String) -> Void)
    /// Free text, with Draw Things' own filenames offered beside it (Upscaler).
    case text(suggestions: [String],
              get: (DrawThingsGenerationConfig) -> String,
              set: (inout DrawThingsGenerationConfig, String) -> Void)
}

/// One setting as the recipe shows it. Most are one config field; a few are a group
/// that reads as one thing (size, the seed and Randomize, a tile size and its overlap).
struct RecipeItem: Identifiable {
    let id: String
    let label: String
    /// The drawer section that edits it. Nil for an extra, which only the recipe edits.
    let section: RecipeSection?
    /// The value in words, e.g. "12". Two states match on this setting when it agrees.
    let value: (RecipeState) -> String
    /// The chip's wording, e.g. "12 steps".
    let chip: (RecipeState) -> String
    /// Whether the setting takes effect at all in a state. One that doesn't — refiner
    /// start with no refiner, tile sizes with tiling off — never counts as a difference.
    var isActive: (RecipeState) -> Bool = { _ in true }
    /// "TS decides by model" (`nil` CFG Zero* and Resolution Dpt. Shift). Counts as
    /// recommended in the recipe, since nobody chose it.
    var isAuto: (RecipeState) -> Bool = { _ in false }
    /// Copies this setting from `source` into `target`. Reset uses it.
    let copy: (RecipeState, inout RecipeState) -> Void
    var editor: RecipeEditor? = nil
    /// False for the model: it anchors the recipe rather than being one of its chips,
    /// but a load that changes it still lists it.
    var inRecipe: Bool = true
    /// Counts when active on either side of a comparison, not only the current one. True
    /// for extras: a preset asking for CLIP Skip 2 against a config that sets nothing
    /// is a difference worth a chip.
    var activeOnEitherSide: Bool = false
    /// Shown even when not in effect. True for an extra the config sets, so one added
    /// while its parent is off (a TeaCache threshold with TeaCache off) can still be
    /// edited or removed.
    var isPinned: (RecipeState) -> Bool = { _ in false }
    /// Extras: the key's catalog row, for Remove and "+ Parameter".
    var extra: DTConfigKey? = nil
}

/// One line of a load diff: what a setting is now, and what it would become.
struct RecipeDiffRow: Identifiable, Equatable {
    let id: String
    let label: String
    let old: String
    let new: String
}

// MARK: - The catalog

enum RecipeCatalog {

    /// Every setting Generate models, in the drawer's own order — Model, LoRAs, Canvas
    /// Size, Parameters (in Draw Things' sidebar order), Hires Fix, Tiling, XL Magic,
    /// then img2img's strength and inpainting.
    static let items: [RecipeItem] = [
        // Model section
        RecipeItem(id: "model", label: "Model", section: .model,
                   value: { stem($0.config.model) ?? "none" },
                   chip: { stem($0.config.model) ?? "no model" },
                   copy: { $1.config.model = $0.config.model },
                   inRecipe: false),
        RecipeItem(id: "refiner", label: "Refiner", section: .model,
                   value: { stem($0.config.refinerModel) ?? "none" },
                   chip: { s in stem(s.config.refinerModel).map { "refiner \($0)" } ?? "no refiner" },
                   copy: { $1.config.refinerModel = $0.config.refinerModel }),
        RecipeItem(id: "refinerStart", label: "Refiner Start", section: .model,
                   value: { fmt($0.config.refinerStart, 2) },
                   chip: { "refiner at \(fmt($0.config.refinerStart, 2))" },
                   isActive: { !$0.config.refinerModel.isEmpty },
                   copy: { $1.config.refinerStart = $0.config.refinerStart },
                   editor: .stepper(get: { $0.refinerStart }, set: { $0.refinerStart = $1 },
                                    step: 0.05, range: 0...1)),

        // LoRAs
        RecipeItem(id: "loras", label: "LoRAs", section: .loras,
                   value: { loraList($0.config.loras) },
                   chip: { s in
                       switch s.config.loras.count {
                       case 0:  return "no LoRAs"
                       case 1:  return "1 LoRA"
                       default: return "\(s.config.loras.count) LoRAs"
                       }
                   },
                   copy: { $1.config.loras = $0.config.loras }),

        // Canvas Size
        RecipeItem(id: "size", label: "Size", section: .canvasSize,
                   value: { "\($0.config.width)\u{00D7}\($0.config.height)" },
                   chip: { "\($0.config.width)\u{00D7}\($0.config.height)" },
                   copy: { $1.config.width = $0.config.width; $1.config.height = $0.config.height }),

        // Parameters
        RecipeItem(id: "seed", label: "Seed", section: .parameters,
                   value: { $0.randomizeSeed ? "random" : "\($0.config.seed) locked" },
                   chip: { $0.randomizeSeed ? "random seed" : "seed \($0.config.seed) locked" },
                   copy: { source, target in
                       target.randomizeSeed = source.randomizeSeed
                       if !source.randomizeSeed { target.config.seed = source.config.seed }
                   },
                   editor: .randomize),
        RecipeItem(id: "seedMode", label: "Seed Mode", section: .parameters,
                   value: { $0.config.seedMode },
                   chip: { $0.config.seedMode },
                   copy: { $1.config.seedMode = $0.config.seedMode }),
        RecipeItem(id: "steps", label: "Steps", section: .parameters,
                   value: { "\($0.config.steps)" },
                   chip: { "\($0.config.steps) steps" },
                   copy: { $1.config.steps = $0.config.steps },
                   editor: .stepper(get: { Double($0.steps) }, set: { $0.steps = Int($1) },
                                    step: 1, range: 1...150)),
        RecipeItem(id: "guidanceScale", label: "Text Guidance", section: .parameters,
                   value: { fmt($0.config.guidanceScale, 1) },
                   chip: { "CFG \(fmt($0.config.guidanceScale, 1))" },
                   copy: { $1.config.guidanceScale = $0.config.guidanceScale },
                   editor: .stepper(get: { $0.guidanceScale }, set: { $0.guidanceScale = $1 },
                                    step: 0.5, range: 0.5...20)),
        RecipeItem(id: "cfgZeroStar", label: "CFG Zero*", section: .parameters,
                   value: { onOffAuto($0.config.cfgZeroStar) },
                   chip: { "CFG Zero* \(onOffAuto($0.config.cfgZeroStar))" },
                   isAuto: { $0.config.cfgZeroStar == nil },
                   copy: { $1.config.cfgZeroStar = $0.config.cfgZeroStar },
                   editor: .toggle(get: { $0.cfgZeroStar ?? false }, set: { $0.cfgZeroStar = $1 })),
        RecipeItem(id: "sampler", label: "Sampler", section: .parameters,
                   value: { samplerName($0.config.sampler) },
                   chip: { samplerName($0.config.sampler) },
                   copy: { $1.config.sampler = $0.config.sampler }),
        RecipeItem(id: "stochasticSamplingGamma", label: "SSS", section: .parameters,
                   value: { fmt($0.config.stochasticSamplingGamma, 2) },
                   chip: { "SSS \(fmt($0.config.stochasticSamplingGamma, 2))" },
                   // Draw Things' own gating: only the TCD samplers use gamma.
                   isActive: { $0.config.sampler.hasPrefix("TCD") },
                   copy: { $1.config.stochasticSamplingGamma = $0.config.stochasticSamplingGamma },
                   editor: .stepper(get: { $0.stochasticSamplingGamma },
                                    set: { $0.stochasticSamplingGamma = $1 },
                                    step: 0.01, range: 0...1)),
        RecipeItem(id: "resolutionDependentShift", label: "Resolution Dpt. Shift", section: .parameters,
                   value: { onOffAuto($0.config.resolutionDependentShift) },
                   chip: { "res. dpt. shift \(onOffAuto($0.config.resolutionDependentShift))" },
                   isAuto: { $0.config.resolutionDependentShift == nil },
                   copy: { $1.config.resolutionDependentShift = $0.config.resolutionDependentShift },
                   editor: .toggle(get: { $0.resolutionDependentShift ?? false },
                                   set: { $0.resolutionDependentShift = $1 })),
        RecipeItem(id: "shift", label: "Shift", section: .parameters,
                   value: { fmt($0.config.shift, 2) },
                   chip: { "shift \(fmt($0.config.shift, 2))" },
                   // With Resolution Dpt. Shift on, the shift sent is computed from the
                   // size and the slider is ignored (and disabled in the drawer).
                   isActive: { !$0.config.effectiveResolutionDependentShift },
                   copy: { $1.config.shift = $0.config.shift },
                   editor: .stepper(get: { $0.shift }, set: { $0.shift = $1 }, step: 0.1, range: 0...10)),
        RecipeItem(id: "batchSize", label: "Batch Size", section: .parameters,
                   value: { "\($0.config.batchSize)" },
                   chip: { "batch of \($0.config.batchSize)" },
                   copy: { $1.config.batchSize = $0.config.batchSize }),
        RecipeItem(id: "batchCount", label: "Renders", section: .parameters,
                   value: { "\($0.config.batchCount)" },
                   chip: { $0.config.batchCount == 1 ? "1 render" : "\($0.config.batchCount) renders" },
                   copy: { $1.config.batchCount = $0.config.batchCount },
                   editor: .stepper(get: { Double($0.batchCount) }, set: { $0.batchCount = Int($1) },
                                    step: 1, range: 1...10)),
        RecipeItem(id: "numFrames", label: "Frames", section: .parameters,
                   value: { "\(effectiveFrames($0.config))" },
                   chip: { "\(effectiveFrames($0.config)) frames" },
                   // Still models ignore it — unless a stray count would make one render
                   // every frame, which the Parameters section already warns about.
                   isActive: { $0.config.isVideoModel || $0.config.numFrames > 1 },
                   copy: { $1.config.numFrames = $0.config.numFrames }),
        RecipeItem(id: "fps", label: "SVD FPS", section: .parameters,
                   value: { "\(effectiveFPS($0.config))" },
                   chip: { "SVD FPS \(effectiveFPS($0.config))" },
                   isActive: { isSVD($0.config.model) },
                   copy: { $1.config.fps = $0.config.fps }),

        // Hires Fix
        RecipeItem(id: "hiresFix", label: "Hires Fix", section: .hiresFix,
                   value: { onOff($0.config.hiresFix) },
                   chip: { "hires fix \(onOff($0.config.hiresFix))" },
                   copy: { $1.config.hiresFix = $0.config.hiresFix },
                   editor: .toggle(get: { $0.hiresFix }, set: { $0.hiresFix = $1 })),
        RecipeItem(id: "hiresFixSize", label: "First Pass", section: .hiresFix,
                   value: { sizeOrAuto($0.config.hiresFixWidth, $0.config.hiresFixHeight) },
                   chip: { "first pass \(sizeOrAuto($0.config.hiresFixWidth, $0.config.hiresFixHeight))" },
                   isActive: { $0.config.hiresFix },
                   copy: {
                       $1.config.hiresFixWidth = $0.config.hiresFixWidth
                       $1.config.hiresFixHeight = $0.config.hiresFixHeight
                   }),
        RecipeItem(id: "hiresFixStrength", label: "Hires Strength", section: .hiresFix,
                   value: { fmt($0.config.hiresFixStrength, 2) },
                   chip: { "hires strength \(fmt($0.config.hiresFixStrength, 2))" },
                   isActive: { $0.config.hiresFix },
                   copy: { $1.config.hiresFixStrength = $0.config.hiresFixStrength },
                   editor: .stepper(get: { $0.hiresFixStrength }, set: { $0.hiresFixStrength = $1 },
                                    step: 0.05, range: 0...1)),

        // Tiling
        RecipeItem(id: "tiledDecoding", label: "Tiled Decoding", section: .tiling,
                   value: { onOff($0.config.tiledDecoding) },
                   chip: { "tiled decoding \(onOff($0.config.tiledDecoding))" },
                   copy: { $1.config.tiledDecoding = $0.config.tiledDecoding },
                   editor: .toggle(get: { $0.tiledDecoding }, set: { $0.tiledDecoding = $1 })),
        RecipeItem(id: "decodingTiles", label: "Decoding Tiles", section: .tiling,
                   value: { tiles($0.config.decodingTileWidth, $0.config.decodingTileHeight,
                                  $0.config.decodingTileOverlap) },
                   chip: { "decode tiles \(tiles($0.config.decodingTileWidth, $0.config.decodingTileHeight, $0.config.decodingTileOverlap))" },
                   isActive: { $0.config.tiledDecoding },
                   copy: {
                       $1.config.decodingTileWidth = $0.config.decodingTileWidth
                       $1.config.decodingTileHeight = $0.config.decodingTileHeight
                       $1.config.decodingTileOverlap = $0.config.decodingTileOverlap
                   }),
        RecipeItem(id: "tiledDiffusion", label: "Tiled Diffusion", section: .tiling,
                   value: { onOff($0.config.tiledDiffusion) },
                   chip: { "tiled diffusion \(onOff($0.config.tiledDiffusion))" },
                   copy: { $1.config.tiledDiffusion = $0.config.tiledDiffusion },
                   editor: .toggle(get: { $0.tiledDiffusion }, set: { $0.tiledDiffusion = $1 })),
        RecipeItem(id: "diffusionTiles", label: "Diffusion Tiles", section: .tiling,
                   value: { tiles($0.config.diffusionTileWidth, $0.config.diffusionTileHeight,
                                  $0.config.diffusionTileOverlap) },
                   chip: { "diffusion tiles \(tiles($0.config.diffusionTileWidth, $0.config.diffusionTileHeight, $0.config.diffusionTileOverlap))" },
                   isActive: { $0.config.tiledDiffusion },
                   copy: {
                       $1.config.diffusionTileWidth = $0.config.diffusionTileWidth
                       $1.config.diffusionTileHeight = $0.config.diffusionTileHeight
                       $1.config.diffusionTileOverlap = $0.config.diffusionTileOverlap
                   }),

        // XL Magic — zero means "the render's own size", so it reads as auto and only
        // a set size counts.
        RecipeItem(id: "originalSize", label: "Original Size", section: .xlMagic,
                   value: { sizeOrAuto($0.config.originalImageWidth, $0.config.originalImageHeight) },
                   chip: { "original \(sizeOrAuto($0.config.originalImageWidth, $0.config.originalImageHeight))" },
                   isActive: { $0.config.originalImageWidth > 0 && $0.config.originalImageHeight > 0 },
                   copy: {
                       $1.config.originalImageWidth = $0.config.originalImageWidth
                       $1.config.originalImageHeight = $0.config.originalImageHeight
                   }),
        RecipeItem(id: "targetSize", label: "Target Size", section: .xlMagic,
                   value: { sizeOrAuto($0.config.targetImageWidth, $0.config.targetImageHeight) },
                   chip: { "target \(sizeOrAuto($0.config.targetImageWidth, $0.config.targetImageHeight))" },
                   isActive: { $0.config.targetImageWidth > 0 && $0.config.targetImageHeight > 0 },
                   copy: {
                       $1.config.targetImageWidth = $0.config.targetImageWidth
                       $1.config.targetImageHeight = $0.config.targetImageHeight
                   }),
        RecipeItem(id: "negativeOriginalSize", label: "Negative Original Size", section: .xlMagic,
                   value: { sizeOrAuto($0.config.negativeOriginalImageWidth, $0.config.negativeOriginalImageHeight) },
                   chip: { "negative original \(sizeOrAuto($0.config.negativeOriginalImageWidth, $0.config.negativeOriginalImageHeight))" },
                   isActive: { $0.config.negativeOriginalImageWidth > 0 && $0.config.negativeOriginalImageHeight > 0 },
                   copy: {
                       $1.config.negativeOriginalImageWidth = $0.config.negativeOriginalImageWidth
                       $1.config.negativeOriginalImageHeight = $0.config.negativeOriginalImageHeight
                   }),

        // img2img & Moodboard: strength, then the inpainting group
        RecipeItem(id: "strength", label: "Strength", section: .img2img,
                   value: { fmt($0.config.strength, 2) },
                   chip: { "strength \(fmt($0.config.strength, 2))" },
                   copy: { $1.config.strength = $0.config.strength },
                   editor: .stepper(get: { $0.strength }, set: { $0.strength = $1 }, step: 0.01, range: 0...1)),
        RecipeItem(id: "maskBlur", label: "Mask Blur", section: .img2img,
                   value: { fmt($0.config.maskBlur, 1) },
                   chip: { "mask blur \(fmt($0.config.maskBlur, 1))" },
                   copy: { $1.config.maskBlur = $0.config.maskBlur },
                   editor: .stepper(get: { $0.maskBlur }, set: { $0.maskBlur = $1 }, step: 0.1, range: 0...10)),
        RecipeItem(id: "maskBlurOutset", label: "Mask Blur Outset", section: .img2img,
                   value: { "\($0.config.maskBlurOutset)" },
                   chip: { "mask outset \($0.config.maskBlurOutset)" },
                   copy: { $1.config.maskBlurOutset = $0.config.maskBlurOutset },
                   editor: .stepper(get: { Double($0.maskBlurOutset) }, set: { $0.maskBlurOutset = Int($1) },
                                    step: 1, range: -64...64)),
        RecipeItem(id: "preserveOriginalAfterInpaint", label: "Preserve Original", section: .img2img,
                   value: { onOff($0.config.preserveOriginalAfterInpaint) },
                   chip: { "preserve original \(onOff($0.config.preserveOriginalAfterInpaint))" },
                   copy: { $1.config.preserveOriginalAfterInpaint = $0.config.preserveOriginalAfterInpaint },
                   editor: .toggle(get: { $0.preserveOriginalAfterInpaint },
                                   set: { $0.preserveOriginalAfterInpaint = $1 })),
    ]

    // MARK: Extras

    /// The settings Generate doesn't model, one item each, in Draw Things' order. Each
    /// counts when set on either side and compares what `convertConfig` will send, which
    /// for a key left unset is Draw Things' own default.
    static let extraItems: [RecipeItem] = DTConfigKeyCatalog.extraRows.map { extraItem($0) }

    /// The modelled settings, then the extras.
    static let allItems: [RecipeItem] = items + extraItems

    static func item(id: String) -> RecipeItem? { allItems.first { $0.id == id } }

    private static func extraItem(_ row: DTConfigKey) -> RecipeItem {
        let key = row.key
        let value: (RecipeState) -> String = { row.display($0.config.sentValue(forExtra: key)) }
        return RecipeItem(
            id: "extra.\(key)", label: row.label, section: nil,
            value: value,
            chip: { "\(row.label) \(value($0))" },
            // Set, and its parent (if any) on: a preset's TeaCache threshold with TeaCache
            // off changes nothing, so it's no difference.
            isActive: { $0.config.extras[key] != nil && $0.config.extraTakesEffect(key) },
            // T5 left unset is Tanque's call by model family, like nil CFG Zero*.
            isAuto: { key == "t5TextEncoder" && $0.config.extras[key] == nil },
            copy: { $1.config.extras[key] = $0.config.extras[key] },
            editor: extraEditor(row),
            activeOnEitherSide: true,
            isPinned: { $0.config.extras[key] != nil },
            extra: row)
    }

    private static func extraEditor(_ row: DTConfigKey) -> RecipeEditor? {
        let key = row.key
        switch row.kind {
        case .bool:
            return .toggle(get: { $0.sentValue(forExtra: key)?.boolValue ?? false },
                           set: { $0.extras[key] = .bool($1) })
        case .int, .double:
            guard let range = row.range, let step = row.step else { return nil }
            let isInt = row.kind == .int
            return .stepper(get: { $0.sentValue(forExtra: key)?.doubleValue ?? range.lowerBound },
                            set: { $0.extras[key] = isInt ? .int(Int($1.rounded())) : .double($1) },
                            step: step, range: range)
        case .choice(let options):
            return .choice(options: options,
                           get: { $0.sentValue(forExtra: key)?.stringValue?.lowercased() ?? options.first ?? "" },
                           set: { $0.extras[key] = .string($1) })
        case .string:
            return .text(suggestions: row.suggestions,
                         get: { $0.extras[key]?.stringValue ?? "" },
                         set: { $0.extras[key] = .string($1) })
        case .unsupported:
            return nil
        }
    }

    // MARK: Formatting

    /// A model or LoRA filename without its extension, or nil for none.
    static func stem(_ file: String) -> String? {
        let trimmed = file.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        return (trimmed as NSString).deletingPathExtension
    }

    static func fmt(_ value: Double, _ places: Int) -> String {
        String(format: "%.\(places)f", value)
    }

    private static func onOff(_ value: Bool) -> String { value ? "on" : "off" }

    private static func onOffAuto(_ value: Bool?) -> String {
        guard let value else { return "auto" }
        return onOff(value)
    }

    private static func sizeOrAuto(_ width: Int, _ height: Int) -> String {
        width > 0 && height > 0 ? "\(width)\u{00D7}\(height)" : "auto"
    }

    private static func tiles(_ width: Int, _ height: Int, _ overlap: Int) -> String {
        "\(width)\u{00D7}\(height) / \(overlap)"
    }

    private static func samplerName(_ name: String) -> String {
        DrawThingsSampler.builtIn.first { $0.name == name }?.displayName ?? name
    }

    /// Order-insensitive, so the same LoRAs added in another order still match.
    private static func loraList(_ loras: [DrawThingsGenerationConfig.LoRAConfig]) -> String {
        guard !loras.isEmpty else { return "none" }
        return loras
            .map { "\(stem($0.file) ?? $0.file) \u{00D7}\(fmt($0.weight, 2))" }
            .sorted()
            .joined(separator: ", ")
    }

    /// The frame count `convertConfig` sends: 0 means 14 for a video model, 1 otherwise.
    private static func effectiveFrames(_ config: DrawThingsGenerationConfig) -> Int {
        config.numFrames > 0 ? config.numFrames : (config.isVideoModel ? 14 : 1)
    }

    /// The `fps_id` `convertConfig` sends: 0 means Draw Things' default of 5.
    private static func effectiveFPS(_ config: DrawThingsGenerationConfig) -> Int {
        config.fps > 0 ? config.fps : 5
    }

    /// SVD is the only architecture that reads `fps_id`. Matched like `isVideoModel`
    /// matches it: `svd_i2v` / `svd_xt`, never a bare `svd`, which SVDQuant files end in.
    private static func isSVD(_ model: String) -> Bool {
        let lower = model.lowercased()
        return lower.contains("svd_i2v") || lower.contains("svd_xt")
    }
}

// MARK: - Differences

enum RecipeDiff {

    /// The recipe: settings where `current` differs from what's recommended for its model.
    static func differences(_ current: RecipeState, from baseline: RecipeState) -> [RecipeItem] {
        RecipeCatalog.allItems.filter { item in
            counts(item, current, baseline) && !item.isAuto(current)
                && item.value(current) != item.value(baseline)
        }
    }

    /// The rest of the recipe's settings — the ones at their recommended value.
    static func matching(_ current: RecipeState, to baseline: RecipeState) -> [RecipeItem] {
        let differing = Set(differences(current, from: baseline).map(\.id))
        return RecipeCatalog.allItems.filter { item in
            counts(item, current, baseline) && !differing.contains(item.id)
        }
    }

    /// Whether a setting takes part in the recipe: active now, or for an extra, asked
    /// for by the recommendation.
    private static func counts(_ item: RecipeItem, _ current: RecipeState, _ baseline: RecipeState) -> Bool {
        item.inRecipe && (item.isActive(current) || item.isPinned(current)
                          || (item.activeOnEitherSide && item.isActive(baseline)))
    }

    /// Everything a load would change, the model included. A setting counts if it takes
    /// effect on either side; one inactive on both (tile sizes with tiling off before and
    /// after) is left out, since replacing it changes nothing anyone would see.
    static func changes(from current: RecipeState, to proposed: RecipeState) -> [RecipeDiffRow] {
        RecipeCatalog.allItems.compactMap { item in
            guard item.isActive(current) || item.isActive(proposed) else { return nil }
            let old = item.value(current), new = item.value(proposed)
            guard old != new else { return nil }
            return RecipeDiffRow(id: item.id, label: item.label, old: old, new: new)
        }
    }
}

// MARK: - Effective values

extension DrawThingsGenerationConfig {
    /// The Resolution Dpt. Shift `convertConfig` sends: the explicit choice, or on for the
    /// FLUX and SD3 families when the choice is left to TS.
    var effectiveResolutionDependentShift: Bool {
        if let explicit = resolutionDependentShift { return explicit }
        switch LatentModelFamily.detect(from: model) {
        case .flux, .sd3: return true
        default:          return false
        }
    }
}
