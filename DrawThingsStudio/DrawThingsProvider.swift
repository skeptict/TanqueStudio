//
//  DrawThingsProvider.swift
//  DrawThingsStudio
//
//  Protocol and types for Draw Things image generation backends
//

import Foundation
import AppKit

// MARK: - Transport Type

enum DrawThingsTransport: String, CaseIterable, Identifiable {
    case http
    case grpc

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .http: return "HTTP"
        case .grpc: return "gRPC"
        }
    }

    var defaultPort: Int {
        switch self {
        case .http: return 7860
        case .grpc: return 7859
        }
    }
}

// MARK: - Generated Image

struct GeneratedImage: Identifiable, @unchecked Sendable {
    let id: UUID
    let image: NSImage
    let prompt: String
    let negativePrompt: String
    let config: DrawThingsGenerationConfig
    let generatedAt: Date
    let inferenceTimeMs: Int?
    let filePath: URL?

    init(
        id: UUID = UUID(),
        image: NSImage,
        prompt: String,
        negativePrompt: String = "",
        config: DrawThingsGenerationConfig,
        generatedAt: Date = Date(),
        inferenceTimeMs: Int? = nil,
        filePath: URL? = nil
    ) {
        self.id = id
        self.image = image
        self.prompt = prompt
        self.negativePrompt = negativePrompt
        self.config = config
        self.generatedAt = generatedAt
        self.inferenceTimeMs = inferenceTimeMs
        self.filePath = filePath
    }

    var isVideo: Bool { filePath?.pathExtension.lowercased() == "mov" }
}

// MARK: - Generation Config

struct DrawThingsGenerationConfig: Codable {
    var width: Int
    var height: Int
    var steps: Int
    var guidanceScale: Double
    var seed: Int
    var seedMode: String
    var sampler: String
    var model: String
    var shift: Double
    var strength: Double
    var stochasticSamplingGamma: Double
    var batchSize: Int
    var batchCount: Int
    var numFrames: Int          // video models: number of frames to generate (0 = use model default)
    /// Draw Things' `fps_id` — a **Stable Video Diffusion conditioning input**, not a
    /// playback rate. DT embeds it next to `motion_bucket_id` and `cond_aug` for SVD
    /// only (`UNetFixedEncoder`, `case .svdI2v`); every other architecture ignores it.
    /// DT's default is 5. Playback speed comes from `playbackFPS`, which never reads this.
    var fps: Int
    var negativePrompt: String
    var loras: [LoRAConfig]
    var resolutionDependentShift: Bool?
    var cfgZeroStar: Bool?
    var refinerModel: String
    var refinerStart: Double

    // Inpainting group. Defaults mirror the client wrapper's own init defaults —
    // TanqueStudio previously didn't pass these at all, so the client silently
    // applied exactly these values. Keeping them identical means surfacing the
    // fields changes no existing render.
    var maskBlur: Double
    var maskBlurOutset: Int
    var preserveOriginalAfterInpaint: Bool

    // Hires Fix group. Width/height are RAW PIXELS, not the schema's ÷64 units —
    // the client wrapper takes pixels and does the ÷64 itself at encode (and
    // rounds down to a multiple of 64). DT's own config JSON uses pixels here
    // too, so pixels are the consistent unit across the whole chain.
    var hiresFix: Bool
    var hiresFixWidth: Int
    var hiresFixHeight: Int
    var hiresFixStrength: Double

    // Tiling group. Stored in RAW PIXELS, like Hires Fix above — but note the
    // conversion happens on OUR side here, not the client's. The client wrapper
    // takes hires-fix dimensions in pixels and divides by 64 itself, while it
    // takes tile dimensions already in ÷64 units and passes them straight through
    // (Configuration.swift: `configT.decodingTileWidth = UInt16(decodingTileWidth)`,
    // defaults 10/10/2 and 16/16/2 = 640/640/128 and 1024/1024/128 px). So
    // `convertConfig` divides these by 64 at the boundary.
    //
    // Pixels is the right storage unit regardless: Draw Things' own config JSON
    // uses pixels (`json["decoding_tile_width"] = decodingTileWidth * 64`,
    // ImageConverter.swift:1192), its scripting parameters are pixels, and so are
    // the tile values in real StoryFlow projects.
    //
    // Draw Things only actually tiles when the canvas exceeds the tile in at least
    // one dimension (ImageConverter.swift:1187) — surfaced as an inline hint rather
    // than enforced, since it's DT's rule to apply.
    var tiledDecoding: Bool
    var decodingTileWidth: Int
    var decodingTileHeight: Int
    var decodingTileOverlap: Int
    var tiledDiffusion: Bool
    var diffusionTileWidth: Int
    var diffusionTileHeight: Int
    var diffusionTileOverlap: Int

    // SDXL size-conditioning group. Raw pixels, all defaulting to 0.
    //
    // ⚠️ 0 does NOT mean "not sent". The client wrapper substitutes the render's
    // own dimensions for any of these left at zero:
    //
    //     configT.originalImageWidth = UInt32(originalImageWidth > 0 ? originalImageWidth : width)
    //     (Configuration.swift:414–419)
    //
    // Two consequences. Surfacing these changes no existing render, because zero
    // reproduces exactly what Draw Things already received. And a wire-level test
    // must use values DIFFERENT from width/height — against a 1024×1024 render, a
    // conditioning value of 1024 proves nothing, since the substitution produces
    // the same number.
    //
    // These are not image dimensions. SDXL uses them to re-scale latent data
    // across overlapping render steps — composition, then objects, then fine
    // detail — which is why the useful values are 4:3 regardless of the render's
    // own aspect ratio. `XLMagicTable` holds the harmonic presets that make the
    // combination tractable.
    var originalImageWidth: Int
    var originalImageHeight: Int
    var targetImageWidth: Int
    var targetImageHeight: Int
    var negativeOriginalImageWidth: Int
    var negativeOriginalImageHeight: Int

    /// Draw Things settings Generate doesn't model, keyed by Draw Things' JSON name
    /// (`clipSkip`, `sharpness`, `teaCache`…). `convertConfig` sets each on the wire last,
    /// through `DTConfigExtras.apply`. Modelled keys never go here: each has one source
    /// of truth. See `DTConfigKeyCatalog` for the keys, kinds and defaults.
    var extras: [String: DTConfigValue] = [:]

    struct LoRAConfig: Codable {
        var file: String
        var weight: Double
        var mode: String

        init(file: String, weight: Double = 1.0, mode: String = "all") {
            self.file = file
            self.weight = weight
            self.mode = mode
        }

        /// Tolerant decoder: `mode` was added later; default to "all" if absent.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            file   = try c.decode(String.self, forKey: .file)
            weight = try c.decode(Double.self, forKey: .weight)
            mode   = try c.decodeIfPresent(String.self, forKey: .mode) ?? "all"
        }
    }

    /// Tolerant decoder: fields added after v0.7.0 use `decodeIfPresent` so that
    /// metadata chunks written by older builds can still be read.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        width                   = try c.decode(Int.self,    forKey: .width)
        height                  = try c.decode(Int.self,    forKey: .height)
        steps                   = try c.decode(Int.self,    forKey: .steps)
        guidanceScale           = try c.decode(Double.self, forKey: .guidanceScale)
        seed                    = try c.decode(Int.self,    forKey: .seed)
        seedMode                = try c.decode(String.self, forKey: .seedMode)
        sampler                 = try c.decode(String.self, forKey: .sampler)
        model                   = try c.decode(String.self, forKey: .model)
        shift                   = try c.decode(Double.self, forKey: .shift)
        strength                = try c.decode(Double.self, forKey: .strength)
        stochasticSamplingGamma = try c.decodeIfPresent(Double.self, forKey: .stochasticSamplingGamma) ?? 0.3
        batchSize               = try c.decodeIfPresent(Int.self,    forKey: .batchSize)    ?? 1
        batchCount              = try c.decodeIfPresent(Int.self,    forKey: .batchCount)   ?? 1
        numFrames               = try c.decodeIfPresent(Int.self,    forKey: .numFrames)    ?? 0
        fps                     = try c.decodeIfPresent(Int.self,    forKey: .fps)          ?? 0
        negativePrompt          = try c.decodeIfPresent(String.self, forKey: .negativePrompt) ?? ""
        loras                   = try c.decodeIfPresent([LoRAConfig].self, forKey: .loras) ?? []
        resolutionDependentShift = try c.decodeIfPresent(Bool.self,   forKey: .resolutionDependentShift)
        cfgZeroStar             = try c.decodeIfPresent(Bool.self,   forKey: .cfgZeroStar)
        refinerModel            = try c.decodeIfPresent(String.self, forKey: .refinerModel) ?? ""
        refinerStart            = try c.decodeIfPresent(Double.self, forKey: .refinerStart) ?? 0.7
        maskBlur                = try c.decodeIfPresent(Double.self, forKey: .maskBlur)     ?? 1.5
        maskBlurOutset          = try c.decodeIfPresent(Int.self,    forKey: .maskBlurOutset) ?? 0
        preserveOriginalAfterInpaint = try c.decodeIfPresent(Bool.self, forKey: .preserveOriginalAfterInpaint) ?? true
        hiresFix                = try c.decodeIfPresent(Bool.self,   forKey: .hiresFix)     ?? false
        hiresFixWidth           = try c.decodeIfPresent(Int.self,    forKey: .hiresFixWidth) ?? 0
        hiresFixHeight          = try c.decodeIfPresent(Int.self,    forKey: .hiresFixHeight) ?? 0
        hiresFixStrength        = try c.decodeIfPresent(Double.self, forKey: .hiresFixStrength) ?? 0.7
        // Defaults are the client's own, expressed in pixels (its 10/10/2 and 16/16/2
        // are ÷64 units), so surfacing these changes no existing render.
        tiledDecoding           = try c.decodeIfPresent(Bool.self,   forKey: .tiledDecoding)  ?? false
        decodingTileWidth       = try c.decodeIfPresent(Int.self,    forKey: .decodingTileWidth)   ?? 640
        decodingTileHeight      = try c.decodeIfPresent(Int.self,    forKey: .decodingTileHeight)  ?? 640
        decodingTileOverlap     = try c.decodeIfPresent(Int.self,    forKey: .decodingTileOverlap) ?? 128
        tiledDiffusion          = try c.decodeIfPresent(Bool.self,   forKey: .tiledDiffusion) ?? false
        diffusionTileWidth      = try c.decodeIfPresent(Int.self,    forKey: .diffusionTileWidth)   ?? 1024
        diffusionTileHeight     = try c.decodeIfPresent(Int.self,    forKey: .diffusionTileHeight)  ?? 1024
        diffusionTileOverlap    = try c.decodeIfPresent(Int.self,    forKey: .diffusionTileOverlap) ?? 128
        // Zero means "let the client substitute width/height" — see the group's note.
        originalImageWidth          = try c.decodeIfPresent(Int.self, forKey: .originalImageWidth)          ?? 0
        originalImageHeight         = try c.decodeIfPresent(Int.self, forKey: .originalImageHeight)         ?? 0
        targetImageWidth            = try c.decodeIfPresent(Int.self, forKey: .targetImageWidth)            ?? 0
        targetImageHeight           = try c.decodeIfPresent(Int.self, forKey: .targetImageHeight)           ?? 0
        negativeOriginalImageWidth  = try c.decodeIfPresent(Int.self, forKey: .negativeOriginalImageWidth)  ?? 0
        negativeOriginalImageHeight = try c.decodeIfPresent(Int.self, forKey: .negativeOriginalImageHeight) ?? 0
        // Added with "+ Parameter". `try?` rather than `try`: an extras value this build
        // can't read must cost the extras, never the whole config — a saved Generate
        // session, a StoryFlow project or a render-ledger row.
        extras = (try? c.decodeIfPresent([String: DTConfigValue].self, forKey: .extras)) ?? [:]
    }

    init(
        width: Int = 1024,
        height: Int = 1024,
        steps: Int = 8,
        guidanceScale: Double = 1.0,
        seed: Int = -1,
        seedMode: String = "Scale Alike",
        sampler: String = "UniPC Trailing",
        model: String = "",
        shift: Double = 3.0,
        strength: Double = 1.0,
        stochasticSamplingGamma: Double = 0.3,
        batchSize: Int = 1,
        batchCount: Int = 1,
        numFrames: Int = 0,
        fps: Int = 0,
        negativePrompt: String = "",
        loras: [LoRAConfig] = [],
        resolutionDependentShift: Bool? = nil,
        cfgZeroStar: Bool? = nil,
        refinerModel: String = "",
        refinerStart: Double = 0.7,
        maskBlur: Double = 1.5,
        maskBlurOutset: Int = 0,
        preserveOriginalAfterInpaint: Bool = true,
        hiresFix: Bool = false,
        hiresFixWidth: Int = 0,
        hiresFixHeight: Int = 0,
        hiresFixStrength: Double = 0.7,
        tiledDecoding: Bool = false,
        decodingTileWidth: Int = 640,
        decodingTileHeight: Int = 640,
        decodingTileOverlap: Int = 128,
        tiledDiffusion: Bool = false,
        diffusionTileWidth: Int = 1024,
        diffusionTileHeight: Int = 1024,
        diffusionTileOverlap: Int = 128,
        originalImageWidth: Int = 0,
        originalImageHeight: Int = 0,
        targetImageWidth: Int = 0,
        targetImageHeight: Int = 0,
        negativeOriginalImageWidth: Int = 0,
        negativeOriginalImageHeight: Int = 0
    ) {
        self.width = width
        self.height = height
        self.steps = steps
        self.guidanceScale = guidanceScale
        self.seed = seed
        self.seedMode = seedMode
        self.sampler = sampler
        self.model = model
        self.shift = shift
        self.strength = strength
        self.stochasticSamplingGamma = stochasticSamplingGamma
        self.batchSize = batchSize
        self.batchCount = batchCount
        self.numFrames = numFrames
        self.fps = fps
        self.negativePrompt = negativePrompt
        self.loras = loras
        self.resolutionDependentShift = resolutionDependentShift
        self.cfgZeroStar = cfgZeroStar
        self.refinerModel = refinerModel
        self.refinerStart = refinerStart
        self.maskBlur = maskBlur
        self.maskBlurOutset = maskBlurOutset
        self.preserveOriginalAfterInpaint = preserveOriginalAfterInpaint
        self.hiresFix = hiresFix
        self.hiresFixWidth = hiresFixWidth
        self.hiresFixHeight = hiresFixHeight
        self.hiresFixStrength = hiresFixStrength
        self.tiledDecoding = tiledDecoding
        self.decodingTileWidth = decodingTileWidth
        self.decodingTileHeight = decodingTileHeight
        self.decodingTileOverlap = decodingTileOverlap
        self.tiledDiffusion = tiledDiffusion
        self.diffusionTileWidth = diffusionTileWidth
        self.diffusionTileHeight = diffusionTileHeight
        self.diffusionTileOverlap = diffusionTileOverlap
        self.originalImageWidth = originalImageWidth
        self.originalImageHeight = originalImageHeight
        self.targetImageWidth = targetImageWidth
        self.targetImageHeight = targetImageHeight
        self.negativeOriginalImageWidth = negativeOriginalImageWidth
        self.negativeOriginalImageHeight = negativeOriginalImageHeight
    }

    /// Returns true if the model name identifies a video-generation model
    /// (LTX, Wan, AnimateDiff, HunyuanVideo, Seedance, CogVideo, Mochi, etc.)
    ///
    /// `PlaybackFPSTests.testMatchesDrawThingsForEveryOfficialVideoModel` checks this
    /// against every official video model Draw Things ships. Until 0.9.51 it missed 24 of
    /// those 82, plus MiniMax and LongCat, and the Style Browser — which refuses video by
    /// this check — sent a 328-frame MiniMax H3 request that crashed Draw Things.
    ///
    /// Stable Video Diffusion is matched as `svd_i2v`/`svd_xt`, never a bare `svd`:
    /// SVDQuant files (`…_q6p_svd.ckpt`) end in `svd` whatever they are, images included.
    var isVideoModel: Bool {
        let lower = model.lowercased()
        return lower.contains("ltx") ||
               lower.contains("wan") ||
               lower.contains("animatediff") || lower.contains("animate_diff") ||
               (lower.contains("hunyuan") && lower.contains("video")) ||
               lower.contains("seedance") ||
               lower.contains("cogvideo") || lower.contains("cog_video") ||
               lower.contains("mochi") ||
               lower.contains("minimax") || lower.contains("mini_max") ||
               lower.contains("longcat") ||
               lower.contains("skyreels") ||
               lower.contains("chronoedit") ||
               lower.contains("svd_i2v") || lower.contains("svd_xt")
    }

    /// A frame count an image model would act on. Most image models ignore numFrames,
    /// but Krea 2 and Qwen Image decode through Wan's 3D VAE, so they render every frame:
    /// a 328 left over from MiniMax H3 sampled for six and a half minutes. (That render then
    /// crashed Draw Things, but the crash was its 256 px decoding tile, not the frames.)
    var hasStrayFrameCount: Bool { !isVideoModel && numFrames > 1 }

    /// Picks a model from Generate's list. Moving to an image model drops a frame count
    /// left over from a video model; 0 means "the model's default", one frame for a still.
    /// Pasted and loaded configs set the model directly and keep what they say.
    mutating func selectModel(_ filename: String) {
        model = filename
        if hasStrayFrameCount { numFrames = 0 }
    }

    /// Tiled decoding Draw Things would really apply to a Krea 2 still, which it can't
    /// survive. Krea 2 decodes through Wan's 3D VAE; with tiling engaged, Tanque Studio's
    /// request log shows 0 of 11 decodes at DT's default 640 px tile and 0 of 4 at 256 px,
    /// with crashes in `NHWCWanDecoderCausal3D` (DT 26.1020.0, 2026-11-03), against 546
    /// of 703 untiled. Only full-width tiles mostly worked. A warning, not a refusal.
    ///
    /// DT tiles only when the canvas exceeds the tile in a dimension, comparing in units
    /// of 64 (FirstStage.swift), and a tile smaller than one unit is sent as one.
    var tiledDecodingCrashesDrawThings: Bool {
        guard tiledDecoding, model.lowercased().contains("krea_2") else { return false }
        return width / 64 > max(1, decodingTileWidth / 64)
            || height / 64 > max(1, decodingTileHeight / 64)
    }

    static let tiledDecodingCrashWarning =
        "Tiled Decoding crashes Draw Things on Krea 2 more often than not. A still doesn't need it: turn it off."

    /// The same warning for StoryFlow and the Render Queue, where the setting lives in config JSON.
    static let tiledDecodingCrashWarningForConfigs =
        "Krea 2 with Tiled Decoding on crashes Draw Things more often than not. A still doesn't need it: set \"tiledDecoding\": false in the config."

    // MARK: - Model Family Detection & Defaults

    enum ModelFamily: String {
        case sd15        = "SD 1.5"
        case sdxl        = "SDXL"
        case flux        = "FLUX"
        case zImage      = "Z Image"
        case sd3         = "SD 3"
        case ltx         = "LTX Video"
        case wan         = "WAN Video"
        case hunyuan     = "HunyuanVideo"
        case animateDiff = "AnimateDiff"
        case cogVideo    = "CogVideo"
        case mochi       = "Mochi"
        case miniMax     = "MiniMax"
        case unknown     = "Unknown"
    }

    /// Frame rate for **playing back** a rendered frame series. It matches the frame
    /// rate Draw Things uses for each model (its `ModelZoo.framesPerSecondForModel`
    /// in draw-things-community), using our own filename matching. Draw Things takes
    /// the model's own `frames_per_second` when its spec carries one, otherwise a rate
    /// by architecture, otherwise 30.
    ///
    /// One rule, every caller: `GenerateViewModel.seriesFPS` (the gallery's "Export
    /// Movie…"), `RenderQueueController.saveClip`, and `StoryFlowEngine.clipFPS`. The
    /// same frames must play at the same speed whichever button exported them.
    ///
    /// ⚠️ **Never reads `config.fps`.** That field is DT's `fps_id`, an SVD
    /// conditioning input defaulting to 5 — and DT itself never uses it for playback.
    /// Until 2026-09-24 this honoured it whenever it was non-zero, so a config pasted
    /// from DT, read from a DT PNG, or taken from Story Studio's default (all of which
    /// carry 5) could export a 5 fps movie.
    ///
    /// ⚠️ **Match DT's rates; don't reason from family names.** This was a hand-kept
    /// table where only LTX (measured 2026-09-07) and MiniMax (measured 2026-09-22)
    /// were right. HunyuanVideo was 16 against DT's 30, Wan 2.2 5B was 16 against
    /// DT's 24, and the fallback was 16 against DT's 30. The client library's own
    /// table is wrong on the same two families, so it is not the reference either.
    ///
    /// The per-model rules come first because a family can't express them:
    ///   - **SkyReels is 24 whatever it's built on** — v1 is HunyuanVideo, v2 is
    ///     Wan 2.1, and DT overrides both. Neither name matches its base family here.
    ///   - **ChronoEdit is Wan 2.1 14B** (16), but its filename never says "wan".
    ///   - **Wan 2.2 5B is 24**; every other Wan is 16.
    ///   - CogVideo, Mochi and AnimateDiff are not Draw Things architectures at
    ///     all. DT answers 30 for a model it has no spec for, and so does this.
    ///
    /// `PlaybackFPSTests.testMatchesDrawThingsForEveryOfficialVideoModel` checks
    /// every official video model DT ships — its `ModelZoo.swift` and
    /// `MediaGenerationKit/Resources/models.json` at upstream `d4009bc6`,
    /// 2026-09-23. A model DT adds later is only covered once that list is
    /// re-extracted; the test says how.
    ///
    /// Two copies of this switch is how MiniMax once had to be fixed in two places.
    var playbackFPS: Int32 {
        let lower = model.lowercased()
        if lower.contains("skyreels")   { return 24 }
        if lower.contains("chronoedit") { return 16 }
        if lower.contains("longcat")    { return 25 }
        switch modelFamily {
        case .ltx:     return 25
        case .miniMax: return 24
        case .hunyuan: return 30
        case .wan:     return lower.contains("_5b_") ? 24 : 16
        default:       return 30
        }
    }

    var modelFamily: ModelFamily {
        let lower = model.lowercased()
        if lower.contains("ltx")                                        { return .ltx }
        if lower.contains("wan")                                        { return .wan }
        if lower.contains("animatediff") || lower.contains("animate_diff") { return .animateDiff }
        if lower.contains("hunyuan") && lower.contains("video")         { return .hunyuan }
        if lower.contains("cogvideo") || lower.contains("cog_video")    { return .cogVideo }
        if lower.contains("mochi")                                      { return .mochi }
        if lower.contains("minimax") || lower.contains("mini_max")      { return .miniMax }
        if lower.contains("flux")                                       { return .flux }
        if lower.contains("zimage") || lower.contains("z_image") || lower.contains("z-image") { return .zImage }
        if lower.contains("sd3") || lower.contains("sd_3") || lower.contains("stable-diffusion-3") { return .sd3 }
        if lower.contains("xl") || lower.contains("sdxl")              { return .sdxl }
        if lower.contains("v1") || lower.contains("v2") || lower.contains("sd1") ||
           lower.contains("sd_1") || lower.contains("dreamshaper") ||
           lower.contains("realistic") || lower.contains("deliberate") { return .sd15 }
        return .unknown
    }

    /// Returns a config pre-filled with known-good defaults for the detected model family.
    /// The caller's model name is preserved; only generation parameters are changed.
    func withModelFamilyDefaults() -> DrawThingsGenerationConfig {
        var c = self
        switch modelFamily {
        case .flux:
            c.width = 1024; c.height = 1024
            c.steps = 20; c.guidanceScale = 3.5
            c.sampler = "Euler A Trailing"
            c.shift = 3.0
            c.resolutionDependentShift = true
            c.cfgZeroStar = nil
        case .zImage:
            c.width = 1024; c.height = 1024
            c.steps = 8; c.guidanceScale = 1.0
            c.sampler = "UniPC Trailing"
            c.shift = 3.0
            c.resolutionDependentShift = false
            c.cfgZeroStar = true
        case .sd3:
            c.width = 1024; c.height = 1024
            c.steps = 28; c.guidanceScale = 4.5
            c.sampler = "UniPC Trailing"
            c.shift = 3.0
            c.resolutionDependentShift = false
            c.cfgZeroStar = nil
        case .sdxl:
            c.width = 1024; c.height = 1024
            c.steps = 20; c.guidanceScale = 7.0
            c.sampler = "DPM++ 2M Karras"
            c.shift = 1.0
            c.resolutionDependentShift = nil
            c.cfgZeroStar = nil
        case .sd15:
            c.width = 512; c.height = 512
            c.steps = 20; c.guidanceScale = 7.0
            c.sampler = "DPM++ 2M Karras"
            c.shift = 1.0
            c.resolutionDependentShift = nil
            c.cfgZeroStar = nil
        case .ltx:
            c.width = 768; c.height = 512
            c.steps = 25; c.guidanceScale = 3.5
            c.sampler = "UniPC Trailing"
            c.shift = 1.0
            c.numFrames = 25
            c.resolutionDependentShift = nil
            c.cfgZeroStar = nil
        case .wan:
            c.width = 832; c.height = 480
            c.steps = 30; c.guidanceScale = 5.0
            c.sampler = "UniPC Trailing"
            c.shift = 5.0
            c.numFrames = 16
            c.resolutionDependentShift = nil
            c.cfgZeroStar = nil
        case .hunyuan:
            c.width = 848; c.height = 480
            c.steps = 30; c.guidanceScale = 6.0
            c.sampler = "UniPC Trailing"
            c.shift = 7.0
            c.numFrames = 25
            c.resolutionDependentShift = nil
            c.cfgZeroStar = nil
        case .animateDiff:
            c.width = 512; c.height = 512
            c.steps = 20; c.guidanceScale = 7.0
            c.sampler = "DPM++ SDE Karras"
            c.shift = 1.0
            c.numFrames = 16
            c.resolutionDependentShift = nil
            c.cfgZeroStar = nil
        case .cogVideo:
            c.width = 720; c.height = 480
            c.steps = 50; c.guidanceScale = 6.0
            c.sampler = "UniPC Trailing"
            c.shift = 1.0
            c.numFrames = 49
            c.resolutionDependentShift = nil
            c.cfgZeroStar = nil
        case .mochi:
            c.width = 848; c.height = 480
            c.steps = 64; c.guidanceScale = 4.5
            c.sampler = "UniPC Trailing"
            c.shift = 1.0
            c.numFrames = 25
            c.resolutionDependentShift = nil
            c.cfgZeroStar = nil
        case .miniMax:
            // Deliberately empty. The 24 fps playback rate is measured (see
            // `playbackFPS`), but nothing else about this family is — inventing
            // width/steps/sampler numbers here would plant exactly the kind of
            // unmeasured default that made the non-LTX rates untrustworthy.
            break
        case .unknown:
            break
        }
        return c
    }

    // MARK: - Resolution-Dependent Shift

    /// Computes the resolution-dependent shift value using the Draw Things community formula.
    ///
    /// Formula source: Draw Things community (verified against known DT values)
    ///   - 1024 × 1024 → 3.16
    ///   - 1280 × 1280 → 4.66
    ///
    /// Background: DT's UI says "manual Shift changes disable resolution-dependent shift", which
    /// suggests sending an explicit shift value may cause DT to ignore the resolutionDependentShift
    /// flag. DTS therefore computes the shift locally and sends the pre-calculated value directly,
    /// rather than relying on DT to apply the formula.
    static func rdsComputedShift(width: Int, height: Int) -> Double {
        let exponent = (Double(height * width) / 256.0 - 256.0) * 0.00016927 + 0.5
        return (exp(exponent) * 100).rounded() / 100
    }

    /// Applies resolution-dependent shift to `self.shift` when `resolutionDependentShift == true`.
    /// Call this before passing the config to storage so saved metadata reflects the actual shift used.
    mutating func applyRDSShiftIfNeeded() {
        guard resolutionDependentShift == true else { return }
        shift = DrawThingsGenerationConfig.rdsComputedShift(width: width, height: height)
    }

    /// Floors a render dimension to a multiple of 64, the way Draw Things does.
    ///
    /// **Floor, never round.** 700 becomes 640, not 704 — verified against a live
    /// server over gRPC (a 700×500 request returned a 640×448 image) and matching
    /// `fixDimensionIfNecessary` in Draw Things' own scripting bridge.
    ///
    /// One deliberate difference: DT's version is a bare `dimension -= dimension % 64`,
    /// so a dimension under 64 becomes **zero**. We clamp to 64 instead — a zero-sized
    /// render helps nobody, and matching that particular behaviour has no upside.
    static func snapDimensionTo64(_ dimension: Int) -> Int {
        max(64, dimension - (dimension % 64))
    }

    /// Snaps `width` and `height` to what Draw Things will actually render.
    ///
    /// Call this **before** `applyRDSShiftIfNeeded()`, which derives the shift from
    /// the dimensions — computing it from a size DT is about to change would bake in
    /// a shift for a render that never happens.
    ///
    /// Without this the config lies about its own image: Draw Things silently floors
    /// the dimensions, so a 700×500 request comes back 640×448 while the metadata
    /// saved beside it still claims 700×500. That metadata exists to make a render
    /// reproducible, so a mismatch there defeats its whole purpose.
    ///
    /// - Returns: `true` if either dimension moved, so a caller can say so.
    @discardableResult
    mutating func snapDimensionsTo64() -> Bool {
        let (w, h) = (width, height)
        width = Self.snapDimensionTo64(w)
        height = Self.snapDimensionTo64(h)
        return width != w || height != h
    }

    /// Convert to HTTP API request body dictionary
    func toRequestBody(prompt: String) -> [String: Any] {
        var body: [String: Any] = [
            "prompt": prompt,
            "negative_prompt": negativePrompt,
            "width": width,
            "height": height,
            "steps": steps,
            "guidance_scale": guidanceScale,
            "seed": seed,
            "seed_mode": seedMode,
            "sampler": sampler,
            "shift": shift,
            "strength": strength,
            "stochastic_sampling_gamma": stochasticSamplingGamma,
            "batch_size": batchSize,
            "batch_count": batchCount
        ]

        if !model.isEmpty {
            body["model"] = model
        }

        if !loras.isEmpty {
            body["loras"] = loras.map { lora in
                ["file": lora.file, "weight": lora.weight, "mode": lora.mode] as [String: Any]
            }
        }

        if numFrames > 0 {
            body["num_frames"] = numFrames
        }

        if fps > 0 {
            body["fps"] = fps
        }

        if !refinerModel.isEmpty {
            body["refiner_model"] = refinerModel
            body["refiner_start"] = refinerStart
        }

        return body
    }
}

// MARK: - Generation Progress

enum GenerationProgress {
    case starting
    case sampling(step: Int, totalSteps: Int)
    case decoding
    case complete
    case failed(String)

    var description: String {
        switch self {
        case .starting: return "Starting..."
        case .sampling(let step, let total): return "Sampling \(step)/\(total)"
        case .decoding: return "Decoding image..."
        case .complete: return "Complete"
        case .failed(let msg): return "Failed: \(msg)"
        }
    }

    var fraction: Double {
        switch self {
        case .starting: return 0.0
        case .sampling(let step, let total): return Double(step) / Double(max(total, 1))
        case .decoding: return 0.95
        case .complete: return 1.0
        case .failed: return 0.0
        }
    }
}

// MARK: - Connection Status

enum DrawThingsConnectionStatus: Equatable {
    case disconnected
    case connecting
    case connected
    case error(String)

    var displayText: String {
        switch self {
        case .disconnected: return "Disconnected"
        case .connecting: return "Connecting..."
        case .connected: return "Connected"
        case .error(let msg): return "Error: \(msg)"
        }
    }

    var color: String {
        switch self {
        case .disconnected: return "secondary"
        case .connecting: return "orange"
        case .connected: return "green"
        case .error: return "red"
        }
    }
}

// MARK: - Available Assets

/// Model information from Draw Things
struct DrawThingsModel: Identifiable, Hashable {
    let id: String
    let name: String
    let filename: String

    init(name: String, filename: String) {
        self.id = filename
        self.name = name
        self.filename = filename
    }

    init(filename: String) {
        self.id = filename
        self.filename = filename
        // Extract display name from filename
        self.name = filename
            .replacingOccurrences(of: ".ckpt", with: "")
            .replacingOccurrences(of: ".safetensors", with: "")
            .replacingOccurrences(of: "_", with: " ")
    }
}

/// Sampler information
/// Draw Things' seed modes, in **DT's own order** — the index is the wire
/// value, exactly as with `DrawThingsSampler.builtIn`.
///
/// Canonical home. Three copies of this list used to exist: the picker in the
/// (now deleted) `GenerateLeftPanel`, a private duplicate in `DTConfigImporter`
/// whose comment said it had to match, and the Focus Room reading the first one
/// across a file boundary. A list whose *order* is a wire protocol should not be
/// written down more than once.
enum DrawThingsSeedMode {
    static let all = [
        "Legacy",
        "Torch CPU Compatible",
        "Scale Alike",
        "Nvidia GPU Compatible",
    ]
}

struct DrawThingsSampler: Identifiable, Hashable {
    let id: String
    let name: String
    let displayName: String

    init(name: String, displayName: String? = nil) {
        self.id = name
        self.name = name
        self.displayName = displayName ?? name
    }

    /// Built-in samplers available in Draw Things.
    ///
    /// ⚠️ ORDER INVARIANT: array index MUST equal Draw Things' SamplerType enum
    /// ordinal (DT-gRPC-Swift-Client config_generated.swift). DTConfigImporter and
    /// StoryFlowEngine map integer sampler values from DT configs through this array.
    /// New samplers are APPENDED by DT (e.g. tcdtrailing = 19) — never insert mid-list.
    static let builtIn: [DrawThingsSampler] = [
        DrawThingsSampler(name: "DPM++ 2M Karras", displayName: "DPM++ 2M Karras"),          // 0
        DrawThingsSampler(name: "Euler a", displayName: "Euler Ancestral"),                  // 1
        DrawThingsSampler(name: "DDIM", displayName: "DDIM"),                                // 2
        DrawThingsSampler(name: "PLMS", displayName: "PLMS"),                                // 3
        DrawThingsSampler(name: "DPM++ SDE Karras", displayName: "DPM++ SDE Karras"),        // 4
        DrawThingsSampler(name: "UniPC", displayName: "UniPC"),                              // 5
        DrawThingsSampler(name: "LCM", displayName: "LCM"),                                  // 6
        DrawThingsSampler(name: "Euler a Substep", displayName: "Euler Ancestral Substep"),  // 7
        DrawThingsSampler(name: "DPM++ SDE Substep", displayName: "DPM++ SDE Substep"),      // 8
        DrawThingsSampler(name: "TCD", displayName: "TCD"),                                  // 9
        DrawThingsSampler(name: "Euler A Trailing", displayName: "Euler Ancestral Trailing"),// 10
        DrawThingsSampler(name: "DPM++ SDE Trailing", displayName: "DPM++ SDE Trailing"),    // 11
        DrawThingsSampler(name: "DPM++ 2M AYS", displayName: "DPM++ 2M AYS"),                // 12
        DrawThingsSampler(name: "Euler A AYS", displayName: "Euler Ancestral AYS"),          // 13
        DrawThingsSampler(name: "DPM++ SDE AYS", displayName: "DPM++ SDE AYS"),              // 14
        DrawThingsSampler(name: "DPM++ 2M Trailing", displayName: "DPM++ 2M Trailing"),      // 15
        DrawThingsSampler(name: "DDIM Trailing", displayName: "DDIM Trailing"),              // 16
        DrawThingsSampler(name: "UniPC Trailing", displayName: "UniPC Trailing"),            // 17
        DrawThingsSampler(name: "UniPC AYS", displayName: "UniPC AYS"),                      // 18
        DrawThingsSampler(name: "TCD Trailing", displayName: "TCD Trailing"),                // 19
    ]
}

/// LoRA information from Draw Things
struct DrawThingsLoRA: Identifiable, Hashable {
    let id: String
    var name: String
    let filename: String
    /// Trigger word / prompt prefix from DT's custom_lora.json
    var prefix: String = ""
    /// Model family compatibility (e.g. "flux1", "z_image", "wan_v2.1_14b")
    var version: String = ""
    /// Default weight from DT's custom_lora.json (falls back to 0.6)
    var defaultWeight: Double = 0.6

    init(filename: String) {
        self.id = filename
        self.filename = filename
        self.name = filename
            .replacingOccurrences(of: ".safetensors", with: "")
            .replacingOccurrences(of: ".ckpt", with: "")
            .replacingOccurrences(of: "_", with: " ")
    }

    init(name: String, filename: String) {
        self.id = filename
        self.name = name
        self.filename = filename
    }
}

// MARK: - Errors

enum DrawThingsError: LocalizedError {
    case invalidConfiguration(String)
    case connectionFailed(String)
    case requestFailed(Int, String)
    case invalidResponse
    case imageDecodingFailed
    case timeout
    /// The render RPC was accepted but produced nothing within its watchdog budget.
    /// Kept distinct from `.timeout` (which means echo/connection) because the cause
    /// and the advice differ: here the server is reachable and simply never answered,
    /// and the render may well still be running on it.
    case generationTimedOut(seconds: Int)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let msg): return "Invalid configuration: \(msg)"
        case .connectionFailed(let msg): return "Connection failed: \(msg)"
        case .requestFailed(let code, let msg): return "Request failed (\(code)): \(msg)"
        case .invalidResponse: return "Invalid response from Draw Things"
        case .imageDecodingFailed: return "Failed to decode generated image"
        case .timeout: return "Request timed out"
        case .generationTimedOut(let seconds):
            return "Draw Things didn't return an image within \(Self.durationText(seconds)). "
                 + "It accepted the request but never answered — the render may still be "
                 + "running on the server. Check Draw Things, then try again."
        case .cancelled: return "Generation cancelled"
        }
    }

    /// Rough, human-readable elapsed time for the timeout message. Not a precise
    /// format — the reader only needs to know whether they waited seconds or hours.
    static func durationText(_ seconds: Int) -> String {
        if seconds < 90 { return "\(seconds)s" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes) min" }
        return String(format: "%.1f hours", Double(seconds) / 3600)
    }
}

// MARK: - Provider Protocol

protocol DrawThingsProvider: AnyObject {
    var transport: DrawThingsTransport { get }
    func checkConnection() async -> Bool

    /// Generate image(s) with optional source image for img2img
    /// - Parameters:
    ///   - prompt: The generation prompt
    ///   - sourceImage: Optional source image for img2img (nil = txt2img)
    ///   - mask: Optional mask for inpainting
    ///   - config: Generation configuration
    ///   - onProgress: Progress callback
    /// - Returns: Array of generated images
    func generateImage(
        prompt: String,
        sourceImage: NSImage?,
        mask: NSImage?,
        config: DrawThingsGenerationConfig,
        onProgress: ((GenerationProgress) -> Void)?
    ) async throws -> [NSImage]

    /// As above, but also handing back the raw ccv audio tensors Draw Things emits
    /// for models that generate sound (LTX-2).
    ///
    /// A separate entry point rather than a parameter on the one above, so the
    /// silent path stays exactly as it was and a provider that cannot capture audio
    /// needs no changes — the default implementation below forwards and reports
    /// none. `RenderAudio.track(fromTensors:frameCount:fps:)` turns what arrives
    /// here into something `VideoAssembler` can mux.
    func generateImage(
        prompt: String,
        sourceImage: NSImage?,
        mask: NSImage?,
        config: DrawThingsGenerationConfig,
        onProgress: ((GenerationProgress) -> Void)?,
        onAudio: ((Data) -> Void)?
    ) async throws -> [NSImage]

    /// Fetch available models from Draw Things
    func fetchModels() async throws -> [DrawThingsModel]

    /// Fetch available LoRAs from Draw Things
    func fetchLoRAs() async throws -> [DrawThingsLoRA]
}

// MARK: - Protocol Extension for Convenience

extension DrawThingsProvider {

    /// Providers that cannot capture audio get the silent behaviour for free.
    func generateImage(
        prompt: String,
        sourceImage: NSImage?,
        mask: NSImage?,
        config: DrawThingsGenerationConfig,
        onProgress: ((GenerationProgress) -> Void)?,
        onAudio: ((Data) -> Void)?
    ) async throws -> [NSImage] {
        try await generateImage(prompt: prompt, sourceImage: sourceImage, mask: mask,
                                config: config, onProgress: onProgress)
    }

    /// Convenience method for txt2img (no source image)
    func generateImage(
        prompt: String,
        config: DrawThingsGenerationConfig,
        onProgress: ((GenerationProgress) -> Void)?
    ) async throws -> [NSImage] {
        try await generateImage(
            prompt: prompt,
            sourceImage: nil,
            mask: nil,
            config: config,
            onProgress: onProgress
        )
    }
}
