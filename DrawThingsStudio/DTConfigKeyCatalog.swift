//
//  DTConfigKeyCatalog.swift
//  Tanque Studio
//
//  Every key in a Draw Things config, one row each: Draw Things' 83 settable keys
//  (`JSGenerationConfiguration`, draw-things-community ScriptModels.swift:100–184).
//
//  41 are modelled by Generate and edited in a drawer section; the row only says which,
//  so "+ Parameter" can take you there. 41 are extras, carried in
//  `DrawThingsGenerationConfig.extras` with the kind, range and default the editor needs.
//  `controls` is listed and marked unsupported.
//
//  Defaults are Draw Things' `GenerationConfiguration.default` where it sets one,
//  otherwise the schema default — which is what the gRPC client sends when a field is
//  left alone. **Ranges come from Draw Things where it clamps** (compression quality,
//  ScriptModels.swift:277; the UInt8/UInt32 wire types) **and are otherwise our own
//  bounds**, marked `ours`. No range has more than 150 steps (the Intel slider hang).
//

import Foundation

nonisolated struct DTConfigKey: Identifiable {
    nonisolated enum Kind: Equatable {
        case bool, int, double, string
        case choice([String])
        case unsupported
    }

    /// Draw Things' JSON name.
    let key: String
    let label: String
    let kind: Kind
    var range: ClosedRange<Double>? = nil
    var step: Double? = nil
    /// Draw Things' default, as its JSON writes it. Nil for text keys, which default to
    /// unset.
    var defaultValue: DTConfigValue? = nil
    /// Modelled keys: the drawer section that edits it. Nil for extras.
    var section: RecipeSection? = nil
    /// What it's for, in a few words. Informs, never blocks.
    var usedBy: String? = nil
    /// Search words beyond the label and key.
    var aliases: [String] = []
    /// True when `range` is Tanque's bound rather than one Draw Things enforces.
    var rangeIsOurs: Bool = false
    /// Text keys: Draw Things' own filenames, offered in a menu beside free text.
    var suggestions: [String] = []
    /// The setting it depends on (TeaCache for its threshold): it takes effect only while
    /// that one is on, i.e. away from its default.
    var parent: String? = nil

    var id: String { key }
    var isModelled: Bool { section != nil }
    var isExtra: Bool { section == nil && kind != .unsupported }
}

nonisolated enum DTConfigKeyCatalog {

    static func row(_ key: String) -> DTConfigKey? { byKey[key] }

    /// The extras: unmodelled and supported. 41 rows.
    static let extraRows: [DTConfigKey] = rows.filter(\.isExtra)

    private static let byKey: [String: DTConfigKey] =
        Dictionary(uniqueKeysWithValues: rows.map { ($0.key, $0) })

    /// Search, as "+ Parameter" does it: label, key and aliases, case- and
    /// diacritic-insensitive; labels that start with the query first, then the rest in
    /// catalog order. `controls`, the one unsupported key, never matches.
    static func search(_ query: String) -> [DTConfigKey] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let hits = rows.filter { row in
            (row.isModelled || row.isExtra) && ([row.label, row.key] + row.aliases).contains {
                $0.range(of: q, options: options) != nil
            }
        }
        let starts = hits.filter { $0.label.range(of: q, options: options.union(.anchored)) != nil }
        let startIDs = Set(starts.map(\.key))
        return starts + hits.filter { !startIDs.contains($0.key) }
    }

    /// Draw Things' upscalers (ModelZoo/UpscalerZoo.swift), as their files are named.
    static let upscalers = [
        "realesrgan_x2plus_f16.ckpt", "realesrgan_x4plus_f16.ckpt", "realesrgan_x4plus_anime_6b_f16.ckpt",
        "esrgan_4x_universal_upscaler_v2_sharp_f16.ckpt", "remacri_4x_f16.ckpt", "4x_ultrasharp_f16.ckpt",
    ]

    // MARK: Rows, in Draw Things' own order

    static let rows: [DTConfigKey] = [
        DTConfigKey(key: "width", label: "Width", kind: .int, section: .canvasSize, aliases: ["size", "resolution"]),
        DTConfigKey(key: "height", label: "Height", kind: .int, section: .canvasSize, aliases: ["size", "resolution"]),
        DTConfigKey(key: "seed", label: "Seed", kind: .int, section: .parameters, aliases: ["random", "lock"]),
        DTConfigKey(key: "steps", label: "Steps", kind: .int, section: .parameters),
        DTConfigKey(key: "guidanceScale", label: "Text Guidance", kind: .double, section: .parameters, aliases: ["cfg", "guidance scale"]),
        DTConfigKey(key: "strength", label: "Strength", kind: .double, section: .img2img, aliases: ["denoise", "img2img"]),
        DTConfigKey(key: "model", label: "Model", kind: .string, section: .model, aliases: ["checkpoint"]),
        DTConfigKey(key: "sampler", label: "Sampler", kind: .int, section: .parameters, aliases: ["scheduler"]),
        DTConfigKey(key: "hiresFix", label: "Hires Fix", kind: .bool, section: .hiresFix, aliases: ["high res", "highres"]),
        DTConfigKey(key: "hiresFixWidth", label: "Hires Fix First Pass Width", kind: .int, section: .hiresFix, aliases: ["first pass"]),
        DTConfigKey(key: "hiresFixHeight", label: "Hires Fix First Pass Height", kind: .int, section: .hiresFix, aliases: ["first pass"]),
        DTConfigKey(key: "hiresFixStrength", label: "Hires Fix Strength", kind: .double, section: .hiresFix),
        DTConfigKey(key: "tiledDecoding", label: "Tiled Decoding", kind: .bool, section: .tiling, aliases: ["tile", "vae"]),
        DTConfigKey(key: "decodingTileWidth", label: "Decoding Tile Width", kind: .int, section: .tiling, aliases: ["tile"]),
        DTConfigKey(key: "decodingTileHeight", label: "Decoding Tile Height", kind: .int, section: .tiling, aliases: ["tile"]),
        DTConfigKey(key: "decodingTileOverlap", label: "Decoding Tile Overlap", kind: .int, section: .tiling, aliases: ["tile"]),
        DTConfigKey(key: "tiledDiffusion", label: "Tiled Diffusion", kind: .bool, section: .tiling, aliases: ["tile"]),
        DTConfigKey(key: "diffusionTileWidth", label: "Diffusion Tile Width", kind: .int, section: .tiling, aliases: ["tile"]),
        DTConfigKey(key: "diffusionTileHeight", label: "Diffusion Tile Height", kind: .int, section: .tiling, aliases: ["tile"]),
        DTConfigKey(key: "diffusionTileOverlap", label: "Diffusion Tile Overlap", kind: .int, section: .tiling, aliases: ["tile"]),
        DTConfigKey(key: "upscaler", label: "Upscaler", kind: .string,
                    usedBy: "Upscales the result after the render", aliases: ["upscale", "esrgan"],
                    suggestions: upscalers),
        DTConfigKey(key: "upscalerScaleFactor", label: "Upscaler Scale Factor", kind: .int,
                    range: 0...4, step: 1, defaultValue: .int(0),
                    usedBy: "With an upscaler; 0 uses the upscaler\u{2019}s own scale", aliases: ["upscale"], parent: "upscaler"),
        DTConfigKey(key: "imageGuidanceScale", label: "Image Guidance", kind: .double,
                    range: 0...10, step: 0.1, defaultValue: .double(1.5),
                    usedBy: "Instruction-edit models", aliases: ["image cfg", "edit"], rangeIsOurs: true),
        DTConfigKey(key: "seedMode", label: "Seed Mode", kind: .int, section: .parameters),
        DTConfigKey(key: "clipSkip", label: "CLIP Skip", kind: .int,
                    range: 1...12, step: 1, defaultValue: .int(1),
                    usedBy: "CLIP text encoders: SD 1.5, SDXL and Pony models; Anima\u{2019}s preset uses 2",
                    aliases: ["clip"], rangeIsOurs: true),
        DTConfigKey(key: "controls", label: "Control (ControlNet)", kind: .unsupported,
                    usedBy: "Not supported: needs hint images", aliases: ["controlnet"]),
        DTConfigKey(key: "loras", label: "LoRAs", kind: .unsupported, section: .loras, aliases: ["lora"]),
        DTConfigKey(key: "maskBlur", label: "Mask Blur", kind: .double, section: .img2img, aliases: ["inpaint"]),
        DTConfigKey(key: "maskBlurOutset", label: "Mask Blur Outset", kind: .int, section: .img2img, aliases: ["inpaint"]),
        DTConfigKey(key: "sharpness", label: "Sharpness", kind: .double,
                    range: 0...30, step: 0.5, defaultValue: .double(0),
                    usedBy: "Any model", aliases: ["sharpen", "detail"], rangeIsOurs: true),
        DTConfigKey(key: "faceRestoration", label: "Face Restoration", kind: .string,
                    usedBy: "Restores faces after the render", aliases: ["face", "gfpgan", "restore"],
                    suggestions: ["restoreformer_v1.0_f16.ckpt"]),
        DTConfigKey(key: "clipWeight", label: "CLIP Weight", kind: .double,
                    range: 0...1, step: 0.01, defaultValue: .double(1),
                    usedBy: "SDXL\u{2019}s two CLIP encoders", aliases: ["clip"], rangeIsOurs: true),
        DTConfigKey(key: "negativePromptForImagePrior", label: "Negative Prompt for Image Prior", kind: .bool,
                    defaultValue: .bool(true), usedBy: "Kandinsky image prior", aliases: ["kandinsky", "prior"]),
        DTConfigKey(key: "imagePriorSteps", label: "Image Prior Steps", kind: .int,
                    range: 1...50, step: 1, defaultValue: .int(5),
                    usedBy: "Kandinsky image prior", aliases: ["kandinsky", "prior"], rangeIsOurs: true),
        DTConfigKey(key: "refinerModel", label: "Refiner", kind: .string, section: .model, aliases: ["refiner model"]),
        DTConfigKey(key: "originalImageHeight", label: "Original Height", kind: .int, section: .xlMagic, aliases: ["sdxl", "conditioning"]),
        DTConfigKey(key: "originalImageWidth", label: "Original Width", kind: .int, section: .xlMagic, aliases: ["sdxl", "conditioning"]),
        DTConfigKey(key: "cropTop", label: "Crop Top", kind: .int,
                    range: 0...2048, step: 64, defaultValue: .int(0),
                    usedBy: "SDXL crop conditioning", aliases: ["sdxl", "crop"], rangeIsOurs: true),
        DTConfigKey(key: "cropLeft", label: "Crop Left", kind: .int,
                    range: 0...2048, step: 64, defaultValue: .int(0),
                    usedBy: "SDXL crop conditioning", aliases: ["sdxl", "crop"], rangeIsOurs: true),
        DTConfigKey(key: "targetImageHeight", label: "Target Height", kind: .int, section: .xlMagic, aliases: ["sdxl", "conditioning"]),
        DTConfigKey(key: "targetImageWidth", label: "Target Width", kind: .int, section: .xlMagic, aliases: ["sdxl", "conditioning"]),
        DTConfigKey(key: "aestheticScore", label: "Aesthetic Score", kind: .double,
                    range: 0...10, step: 0.5, defaultValue: .double(6),
                    usedBy: "SDXL refiner conditioning", aliases: ["sdxl", "refiner"], rangeIsOurs: true),
        DTConfigKey(key: "negativeAestheticScore", label: "Negative Aesthetic Score", kind: .double,
                    range: 0...10, step: 0.5, defaultValue: .double(2.5),
                    usedBy: "SDXL refiner conditioning", aliases: ["sdxl", "refiner"], rangeIsOurs: true),
        DTConfigKey(key: "zeroNegativePrompt", label: "Zero Negative Prompt", kind: .bool,
                    defaultValue: .bool(false), usedBy: "Encodes an empty negative prompt as zeros",
                    aliases: ["negative"]),
        DTConfigKey(key: "refinerStart", label: "Refiner Start", kind: .double, section: .model, aliases: ["refiner"]),
        DTConfigKey(key: "negativeOriginalImageHeight", label: "Negative Original Height", kind: .int, section: .xlMagic, aliases: ["sdxl"]),
        DTConfigKey(key: "negativeOriginalImageWidth", label: "Negative Original Width", kind: .int, section: .xlMagic, aliases: ["sdxl"]),
        DTConfigKey(key: "batchCount", label: "Renders", kind: .int, section: .parameters, aliases: ["batch count", "count"]),
        DTConfigKey(key: "batchSize", label: "Batch Size", kind: .int, section: .parameters, aliases: ["batch"]),
        DTConfigKey(key: "numFrames", label: "Frames", kind: .int, section: .parameters, aliases: ["video", "length"]),
        DTConfigKey(key: "fps", label: "SVD FPS", kind: .int, section: .parameters, aliases: ["fps", "svd"]),
        DTConfigKey(key: "motionScale", label: "Motion Scale", kind: .int,
                    range: 1...255, step: 2, defaultValue: .int(127),
                    usedBy: "Stable Video Diffusion", aliases: ["svd", "motion bucket"], rangeIsOurs: true),
        DTConfigKey(key: "guidingFrameNoise", label: "Guiding Frame Noise", kind: .double,
                    range: 0...1, step: 0.01, defaultValue: .double(0.02),
                    usedBy: "Stable Video Diffusion", aliases: ["svd", "cond aug"], rangeIsOurs: true),
        DTConfigKey(key: "startFrameGuidance", label: "Start Frame Guidance", kind: .double,
                    range: 0...10, step: 0.1, defaultValue: .double(1),
                    usedBy: "Stable Video Diffusion", aliases: ["svd", "start frame cfg"], rangeIsOurs: true),
        DTConfigKey(key: "shift", label: "Shift", kind: .double, section: .parameters),
        DTConfigKey(key: "stage2Steps", label: "Stage 2 Steps", kind: .int,
                    range: 1...50, step: 1, defaultValue: .int(10),
                    usedBy: "Stable Cascade stage 2", aliases: ["cascade", "stage 2"], rangeIsOurs: true),
        DTConfigKey(key: "stage2Guidance", label: "Stage 2 Guidance", kind: .double,
                    range: 0...20, step: 0.5, defaultValue: .double(1),
                    usedBy: "Stable Cascade stage 2", aliases: ["cascade", "stage 2", "cfg"], rangeIsOurs: true),
        DTConfigKey(key: "stage2Shift", label: "Stage 2 Shift", kind: .double,
                    range: 0...10, step: 0.1, defaultValue: .double(1),
                    usedBy: "Stable Cascade stage 2", aliases: ["cascade", "stage 2"], rangeIsOurs: true),
        DTConfigKey(key: "stochasticSamplingGamma", label: "SSS", kind: .double, section: .parameters,
                    aliases: ["strategic stochastic sampling", "gamma", "tcd"]),
        DTConfigKey(key: "preserveOriginalAfterInpaint", label: "Preserve Original", kind: .bool, section: .img2img,
                    aliases: ["inpaint"]),
        DTConfigKey(key: "t5TextEncoder", label: "T5 Text Encoder", kind: .bool,
                    defaultValue: .bool(true),
                    usedBy: "FLUX, Z Image and SD3; Tanque turns it on for those families when unset",
                    aliases: ["t5", "text encoder"]),
        DTConfigKey(key: "separateClipL", label: "Separate CLIP-L Prompt", kind: .bool,
                    defaultValue: .bool(false), usedBy: "A prompt of its own for CLIP-L", aliases: ["clip"]),
        DTConfigKey(key: "clipLText", label: "CLIP-L Prompt", kind: .string,
                    usedBy: "With Separate CLIP-L Prompt", aliases: ["clip"], parent: "separateClipL"),
        DTConfigKey(key: "separateOpenClipG", label: "Separate OpenCLIP-G Prompt", kind: .bool,
                    defaultValue: .bool(false), usedBy: "A prompt of its own for OpenCLIP-G (SDXL)", aliases: ["clip"]),
        DTConfigKey(key: "openClipGText", label: "OpenCLIP-G Prompt", kind: .string,
                    usedBy: "With Separate OpenCLIP-G Prompt", aliases: ["clip"], parent: "separateOpenClipG"),
        DTConfigKey(key: "speedUpWithGuidanceEmbed", label: "Speed Up with Guidance Embed", kind: .bool,
                    defaultValue: .bool(true), usedBy: "FLUX.1 guidance embedding", aliases: ["flux", "guidance"]),
        DTConfigKey(key: "guidanceEmbed", label: "Guidance Embed", kind: .double,
                    range: 0...50, step: 0.5, defaultValue: .double(3.5),
                    usedBy: "FLUX.1 guidance embedding", aliases: ["flux", "guidance", "distilled cfg"], rangeIsOurs: true),
        DTConfigKey(key: "resolutionDependentShift", label: "Resolution Dpt. Shift", kind: .bool, section: .parameters,
                    aliases: ["rds", "shift"]),
        DTConfigKey(key: "teaCache", label: "TeaCache", kind: .bool,
                    defaultValue: .bool(false), usedBy: "Speed-up for FLUX and video models", aliases: ["tea cache", "speed"]),
        DTConfigKey(key: "teaCacheStart", label: "TeaCache Start", kind: .int,
                    range: 0...100, step: 1, defaultValue: .int(5),
                    usedBy: "With TeaCache", aliases: ["tea cache"], rangeIsOurs: true, parent: "teaCache"),
        DTConfigKey(key: "teaCacheEnd", label: "TeaCache End", kind: .int,
                    range: -1...100, step: 1, defaultValue: .int(-1),
                    usedBy: "With TeaCache; \u{2212}1 runs to the last step", aliases: ["tea cache"], rangeIsOurs: true, parent: "teaCache"),
        DTConfigKey(key: "teaCacheThreshold", label: "TeaCache Threshold", kind: .double,
                    range: 0...1, step: 0.01, defaultValue: .double(0.06),
                    usedBy: "With TeaCache", aliases: ["tea cache"], rangeIsOurs: true, parent: "teaCache"),
        DTConfigKey(key: "teaCacheMaxSkipSteps", label: "TeaCache Max Skip Steps", kind: .int,
                    range: 1...50, step: 1, defaultValue: .int(3),
                    usedBy: "With TeaCache", aliases: ["tea cache"], rangeIsOurs: true, parent: "teaCache"),
        DTConfigKey(key: "separateT5", label: "Separate T5 Prompt", kind: .bool,
                    defaultValue: .bool(false), usedBy: "A prompt of its own for T5", aliases: ["t5"]),
        DTConfigKey(key: "t5Text", label: "T5 Prompt", kind: .string,
                    usedBy: "With Separate T5 Prompt", aliases: ["t5"], parent: "separateT5"),
        DTConfigKey(key: "causalInference", label: "Causal Inference", kind: .int,
                    range: 0...32, step: 1, defaultValue: .int(0),
                    usedBy: "Video models that render in chunks; 0 is off", aliases: ["video", "chunk"], rangeIsOurs: true),
        DTConfigKey(key: "causalInferencePad", label: "Causal Inference Pad", kind: .int,
                    range: 0...32, step: 1, defaultValue: .int(0),
                    usedBy: "With Causal Inference", aliases: ["video", "chunk"], rangeIsOurs: true, parent: "causalInference"),
        DTConfigKey(key: "cfgZeroStar", label: "CFG Zero*", kind: .bool, section: .parameters, aliases: ["cfg zero star"]),
        DTConfigKey(key: "cfgZeroInitSteps", label: "CFG Zero* Init Steps", kind: .int,
                    range: 0...20, step: 1, defaultValue: .int(0),
                    usedBy: "With CFG Zero*", aliases: ["cfg zero star"], rangeIsOurs: true, parent: "cfgZeroStar"),
        DTConfigKey(key: "compressionArtifacts", label: "Compression Artifacts", kind: .choice(["disabled", "h264", "h265", "jpeg"]),
                    defaultValue: .string("disabled"), usedBy: "LTX-2\u{2019}s presets use h264", aliases: ["video", "codec"]),
        DTConfigKey(key: "compressionArtifactsQuality", label: "Compression Quality", kind: .double,
                    range: 0...100, step: 1, defaultValue: .double(43.1),
                    usedBy: "With Compression Artifacts", aliases: ["video", "codec"], parent: "compressionArtifacts"),
        DTConfigKey(key: "colorCalibration", label: "Color Calibration", kind: .choice(["none", "lab"]),
                    defaultValue: .string("none"), aliases: ["colour"]),
        DTConfigKey(key: "expandPromptToJson", label: "Expand Prompt to JSON", kind: .bool,
                    defaultValue: .bool(false), aliases: ["json", "prompt"]),
    ]
}
