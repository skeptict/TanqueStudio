import Foundation

// MARK: - DTCustomConfig

struct DTCustomConfig: Identifiable {
    let id = UUID()
    let name: String
    // Fields present in DT's config format that TanqueStudio uses.
    // width/height intentionally excluded — apply separately via aspect ratio controls.
    let model: String?
    let steps: Int?
    let guidanceScale: Double?
    let seed: Int?
    let seedMode: String?               // converted from Int
    let sampler: String?                // converted from Int
    let shift: Double?
    let strength: Double?
    let stochasticSamplingGamma: Double?
    let batchCount: Int?
    let numFrames: Int?
    let fps: Int?
    let loras: [DrawThingsGenerationConfig.LoRAConfig]
    let refinerModel: String?
    let refinerStart: Double?
    let resolutionDependentShift: Bool?
    let cfgZeroStar: Bool?
    let maskBlur: Double?
    let maskBlurOutset: Int?
    let preserveOriginalAfterInpaint: Bool?
    let hiresFix: Bool?
    let hiresFixWidth: Int?         // raw pixels, as DT stores them
    let hiresFixHeight: Int?
    let hiresFixStrength: Double?
    let tiledDecoding: Bool?
    let decodingTileWidth: Int?     // raw pixels, as DT stores them
    let decodingTileHeight: Int?
    let decodingTileOverlap: Int?
    let tiledDiffusion: Bool?
    let diffusionTileWidth: Int?
    let diffusionTileHeight: Int?
    let diffusionTileOverlap: Int?
    /// The settings Generate doesn't model, at values other than Draw Things' defaults —
    /// Anima's `clipSkip: 2`, a FLUX preset's TeaCache threshold.
    var extras: [String: DTConfigValue] = [:]
}

// MARK: - DTConfigImporter

enum DTConfigImporter {

    /// Load the bundled built-in presets (community_models_configs.json), pulled from
    /// drawthingsai/community-models — Draw Things' built-in model configurations.
    /// Returns empty if the resource is missing from the bundle.
    static func loadBuiltIn() -> [DTCustomConfig] {
        guard let url = Bundle.main.url(forResource: "community_models_configs", withExtension: "json")
        else { return [] }
        return load(from: url)
    }

    /// Load and parse all configs from a custom_configs.json file URL.
    /// Ignores entries that cannot be parsed. Never throws — returns empty on failure.
    static func load(from url: URL) -> [DTCustomConfig] {
        guard let data = try? Data(contentsOf: url),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else { return [] }
        return raw.compactMap { parse(entry: $0) }
    }

    // MARK: — Private

    private static func parse(entry: [String: Any]) -> DTCustomConfig? {
        guard let name = entry["name"] as? String,
              !name.isEmpty,
              let cfg = entry["configuration"] as? [String: Any]
        else { return nil }

        // Sampler: Int index into DrawThingsSampler.builtIn
        let samplerName: String? = {
            guard let idx = (cfg["sampler"] as? NSNumber)?.intValue else { return nil }
            let samplers = DrawThingsSampler.builtIn
            guard idx >= 0 && idx < samplers.count else { return nil }
            return samplers[idx].name
        }()

        // SeedMode: Int index into DrawThingsSeedMode.all, whose order is the wire value
        let seedModeName: String? = {
            guard let idx = (cfg["seedMode"] as? NSNumber)?.intValue else { return nil }
            let modes = ["Legacy", "Torch CPU Compatible", "Scale Alike", "Nvidia GPU Compatible"]
            guard idx >= 0 && idx < modes.count else { return nil }
            return modes[idx]
        }()

        // LoRAs: [{file, weight}] — mode not present in DT format, default "all"
        let loras: [DrawThingsGenerationConfig.LoRAConfig] = {
            guard let raw = cfg["loras"] as? [[String: Any]] else { return [] }
            return raw.compactMap { l in
                guard let file = l["file"] as? String else { return nil }
                let weight = (l["weight"] as? NSNumber)?.doubleValue ?? 1.0
                return DrawThingsGenerationConfig.LoRAConfig(file: file, weight: weight, mode: "all")
            }
        }()

        return DTCustomConfig(
            name: name,
            model:                   cfg["model"]                   as? String,
            steps:                   (cfg["steps"]                   as? NSNumber)?.intValue,
            guidanceScale:           (cfg["guidanceScale"]           as? NSNumber)?.doubleValue,
            seed:                    (cfg["seed"]                    as? NSNumber)?.intValue,
            seedMode:                seedModeName,
            sampler:                 samplerName,
            shift:                   (cfg["shift"]                   as? NSNumber)?.doubleValue,
            strength:                (cfg["strength"]                as? NSNumber)?.doubleValue,
            stochasticSamplingGamma: (cfg["stochasticSamplingGamma"] as? NSNumber)?.doubleValue,
            batchCount:              (cfg["batchCount"]              as? NSNumber)?.intValue,
            numFrames:               (cfg["numFrames"]               as? NSNumber)?.intValue,
            fps:                     (cfg["fps"]                     as? NSNumber)?.intValue,
            loras:                   loras,
            refinerModel:            cfg["refinerModel"]            as? String,
            refinerStart:            (cfg["refinerStart"]            as? NSNumber)?.doubleValue,
            resolutionDependentShift: cfg["resolutionDependentShift"] as? Bool,
            cfgZeroStar:             cfg["cfgZeroStar"]             as? Bool,
            maskBlur:                (cfg["maskBlur"]                as? NSNumber)?.doubleValue,
            maskBlurOutset:          (cfg["maskBlurOutset"]          as? NSNumber)?.intValue,
            preserveOriginalAfterInpaint: cfg["preserveOriginalAfterInpaint"] as? Bool,
            hiresFix:                cfg["hiresFix"]                as? Bool,
            hiresFixWidth:           (cfg["hiresFixWidth"]           as? NSNumber)?.intValue,
            hiresFixHeight:          (cfg["hiresFixHeight"]          as? NSNumber)?.intValue,
            hiresFixStrength:        (cfg["hiresFixStrength"]        as? NSNumber)?.doubleValue,
            tiledDecoding:           cfg["tiledDecoding"]           as? Bool,
            decodingTileWidth:       (cfg["decodingTileWidth"]       as? NSNumber)?.intValue,
            decodingTileHeight:      (cfg["decodingTileHeight"]      as? NSNumber)?.intValue,
            decodingTileOverlap:     (cfg["decodingTileOverlap"]     as? NSNumber)?.intValue,
            tiledDiffusion:          cfg["tiledDiffusion"]          as? Bool,
            diffusionTileWidth:      (cfg["diffusionTileWidth"]      as? NSNumber)?.intValue,
            diffusionTileHeight:     (cfg["diffusionTileHeight"]     as? NSNumber)?.intValue,
            diffusionTileOverlap:    (cfg["diffusionTileOverlap"]    as? NSNumber)?.intValue,
            extras:                  DTConfigExtras.extras(fromDTDictionary: cfg)
        )
    }
}

// MARK: - DTConfigExporter

/// Converts between DrawThingsGenerationConfig and the flat JSON that Draw Things copies
/// to the clipboard via "Save Config" (and reads back via paste).
///
/// Format: a single flat JSON object — no name/configuration wrapper — with sampler and
/// seedMode stored as Int indices, matching DT's clipboard schema exactly.
enum DTConfigExporter {

    private static let seedModes = DrawThingsSeedMode.all

    // MARK: — Copy direction (TanqueStudio → clipboard)

    /// Encodes `config` as DT's clipboard JSON string (flat object, compact).
    /// Returns nil only if JSONSerialization fails, which should never happen with these types.
    static func encodeDTClipboard(config: DrawThingsGenerationConfig) -> String? {
        let samplerIndex = DrawThingsSampler.builtIn.firstIndex { $0.name == config.sampler } ?? 0
        let seedModeIndex = seedModes.firstIndex(of: config.seedMode) ?? 0
        let lorasArray: [[String: Any]] = config.loras.map { ["file": $0.file, "weight": $0.weight] }

        var dict: [String: Any] = [
            "model":                   config.model,
            "width":                   config.width,
            "height":                  config.height,
            "steps":                   config.steps,
            "guidanceScale":           config.guidanceScale,
            "seedMode":                seedModeIndex,
            "sampler":                 samplerIndex,
            "shift":                   config.shift,
            "strength":                config.strength,
            "stochasticSamplingGamma": config.stochasticSamplingGamma,
            "batchSize":               config.batchSize,
            "batchCount":              config.batchCount,
            "numFrames":               config.numFrames,
            "fps":                     config.fps,
            "loras":                   lorasArray,
            "refinerModel":            config.refinerModel,
            "refinerStart":            config.refinerStart,
            "cfgZeroStar":             config.cfgZeroStar ?? false,
            "maskBlur":                config.maskBlur,
            "maskBlurOutset":          config.maskBlurOutset,
            "preserveOriginalAfterInpaint": config.preserveOriginalAfterInpaint,
        ]
        // Hires Fix dims travel in raw pixels, matching DT's clipboard schema.
        // Emitted only when enabled so a pasted config doesn't carry stale
        // first-pass dimensions that DT would ignore anyway.
        if config.hiresFix {
            dict["hiresFix"]         = true
            dict["hiresFixWidth"]    = config.hiresFixWidth
            dict["hiresFixHeight"]   = config.hiresFixHeight
            dict["hiresFixStrength"] = config.hiresFixStrength
        }
        // Tiling — same rule, same unit (raw pixels, as DT's clipboard schema has them).
        if config.tiledDecoding {
            dict["tiledDecoding"]       = true
            dict["decodingTileWidth"]   = config.decodingTileWidth
            dict["decodingTileHeight"]  = config.decodingTileHeight
            dict["decodingTileOverlap"] = config.decodingTileOverlap
        }
        if config.tiledDiffusion {
            dict["tiledDiffusion"]       = true
            dict["diffusionTileWidth"]   = config.diffusionTileWidth
            dict["diffusionTileHeight"]  = config.diffusionTileHeight
            dict["diffusionTileOverlap"] = config.diffusionTileOverlap
        }
        if let rds = config.resolutionDependentShift {
            dict["resolutionDependentShift"] = rds
        }
        // Serialization floor (same rule as ImageStorageManager): never emit the -1
        // randomize sentinel — DT stores seeds as unsigned 32-bit and SIGILLs on -1.
        if config.seed >= 0 {
            dict["seed"] = config.seed
        }
        // "+ Parameter" settings, under their own Draw Things keys.
        dict.merge(DTConfigExtras.jsonEntries(config.extras)) { _, extra in extra }

        guard let data = try? JSONSerialization.data(withJSONObject: dict, options: []) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // MARK: — Paste direction (clipboard → TanqueStudio)

    /// Parses a DT clipboard JSON string and merges recognised fields into `config`.
    /// Unrecognised fields are silently ignored. Returns false if the string isn't valid JSON.
    @discardableResult
    static func mergeDTClipboard(_ jsonString: String, into config: inout DrawThingsGenerationConfig) -> Bool {
        guard let data = jsonString.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return false }
        merge(dtDictionary: dict, into: &config, includingXLSizes: false)
        return true
    }

    /// Merges a Draw Things config object into `config`. Only keys present change.
    ///
    /// Shared by the clipboard paste, the recipe drawer's saved recipes and its baseline.
    /// Saved StoryFlow configs come in two shapes — Draw Things' (integer `sampler` and
    /// `seedMode`) and `DrawThingsGenerationConfig`'s own Codable JSON (their names) — so
    /// both spellings are read, as `StoryFlowEngine.mergeDict` reads them.
    ///
    /// `includingXLSizes` is off for the clipboard: Draw Things copies its SDXL
    /// conditioning sizes with every config, whatever the model, and paste has never
    /// applied them. A saved recipe carries them only when they were set.
    static func merge(dtDictionary dict: [String: Any], into config: inout DrawThingsGenerationConfig,
                      includingXLSizes: Bool = true) {
        // Sampler: Int index → String name, or the name itself
        if let idx = (dict["sampler"] as? NSNumber)?.intValue {
            let samplers = DrawThingsSampler.builtIn
            if idx >= 0 && idx < samplers.count { config.sampler = samplers[idx].name }
        } else if let name = dict["sampler"] as? String, !name.isEmpty {
            config.sampler = DrawThingsSampler.builtIn.first { $0.name == name || $0.displayName == name }?.name ?? name
        }
        // SeedMode: Int index → String name, or the name itself
        if let idx = (dict["seedMode"] as? NSNumber)?.intValue {
            if idx >= 0 && idx < seedModes.count { config.seedMode = seedModes[idx] }
        } else if let name = dict["seedMode"] as? String, !name.isEmpty {
            config.seedMode = name
        }

        if let v = dict["model"]                   as? String  { config.model = v }
        if let v = (dict["width"]                  as? NSNumber)?.intValue    { config.width = v }
        if let v = (dict["height"]                 as? NSNumber)?.intValue    { config.height = v }
        if let v = (dict["steps"]                  as? NSNumber)?.intValue    { config.steps = v }
        if let v = (dict["guidanceScale"]          as? NSNumber)?.doubleValue { config.guidanceScale = v }
        if let v = (dict["seed"]                   as? NSNumber)?.intValue    { config.seed = v }
        if let v = (dict["shift"]                  as? NSNumber)?.doubleValue { config.shift = v }
        if let v = (dict["strength"]               as? NSNumber)?.doubleValue { config.strength = v }
        if let v = (dict["stochasticSamplingGamma"]as? NSNumber)?.doubleValue { config.stochasticSamplingGamma = v }
        if let v = (dict["batchSize"]              as? NSNumber)?.intValue    { config.batchSize = v }
        if let v = (dict["batchCount"]             as? NSNumber)?.intValue    { config.batchCount = v }
        if let v = (dict["numFrames"]              as? NSNumber)?.intValue    { config.numFrames = v }
        if let v = (dict["fps"]                    as? NSNumber)?.intValue    { config.fps = v }
        if let v = dict["refinerModel"]            as? String  { config.refinerModel = v }
        if let v = (dict["refinerStart"]           as? NSNumber)?.doubleValue { config.refinerStart = v }
        if let v = (dict["cfgZeroStar"]            as? NSNumber)?.boolValue   { config.cfgZeroStar = v }
        if let v = (dict["resolutionDependentShift"] as? NSNumber)?.boolValue { config.resolutionDependentShift = v }
        if let v = (dict["maskBlur"]              as? NSNumber)?.doubleValue { config.maskBlur = v }
        if let v = (dict["maskBlurOutset"]        as? NSNumber)?.intValue    { config.maskBlurOutset = v }
        if let v = (dict["preserveOriginalAfterInpaint"] as? NSNumber)?.boolValue { config.preserveOriginalAfterInpaint = v }
        if let v = (dict["hiresFix"]              as? NSNumber)?.boolValue   { config.hiresFix = v }
        if let v = (dict["hiresFixWidth"]         as? NSNumber)?.intValue    { config.hiresFixWidth = v }
        if let v = (dict["hiresFixHeight"]        as? NSNumber)?.intValue    { config.hiresFixHeight = v }
        if let v = (dict["hiresFixStrength"]      as? NSNumber)?.doubleValue { config.hiresFixStrength = v }
        if let v = (dict["tiledDecoding"]         as? NSNumber)?.boolValue   { config.tiledDecoding = v }
        if let v = (dict["decodingTileWidth"]     as? NSNumber)?.intValue    { config.decodingTileWidth = v }
        if let v = (dict["decodingTileHeight"]    as? NSNumber)?.intValue    { config.decodingTileHeight = v }
        if let v = (dict["decodingTileOverlap"]   as? NSNumber)?.intValue    { config.decodingTileOverlap = v }
        if let v = (dict["tiledDiffusion"]        as? NSNumber)?.boolValue   { config.tiledDiffusion = v }
        if let v = (dict["diffusionTileWidth"]    as? NSNumber)?.intValue    { config.diffusionTileWidth = v }
        if let v = (dict["diffusionTileHeight"]   as? NSNumber)?.intValue    { config.diffusionTileHeight = v }
        if let v = (dict["diffusionTileOverlap"]  as? NSNumber)?.intValue    { config.diffusionTileOverlap = v }

        // The settings Generate doesn't model: set, or cleared when back at the default.
        DTConfigExtras.merge(dtDictionary: dict, into: &config.extras)

        if includingXLSizes {
            if let v = (dict["originalImageWidth"]          as? NSNumber)?.intValue { config.originalImageWidth = v }
            if let v = (dict["originalImageHeight"]         as? NSNumber)?.intValue { config.originalImageHeight = v }
            if let v = (dict["targetImageWidth"]            as? NSNumber)?.intValue { config.targetImageWidth = v }
            if let v = (dict["targetImageHeight"]           as? NSNumber)?.intValue { config.targetImageHeight = v }
            if let v = (dict["negativeOriginalImageWidth"]  as? NSNumber)?.intValue { config.negativeOriginalImageWidth = v }
            if let v = (dict["negativeOriginalImageHeight"] as? NSNumber)?.intValue { config.negativeOriginalImageHeight = v }
        }

        // LoRAs: [{file, weight}] — `mode` only in TS's own JSON; DT's has none.
        if let rawLoras = dict["loras"] as? [[String: Any]] {
            config.loras = rawLoras.compactMap { l in
                guard let file = l["file"] as? String else { return nil }
                let weight = (l["weight"] as? NSNumber)?.doubleValue ?? 1.0
                let mode = l["mode"] as? String ?? "all"
                return DrawThingsGenerationConfig.LoRAConfig(file: file, weight: weight, mode: mode)
            }
        }
    }
}

// MARK: - Loads as pure projections

/// What Generate's config would become if a load ran, without running it — so the
/// recipe drawer can show the difference first. The seed is reported, not rolled: a
/// projection that rolled a random seed would differ from itself on every call.
extension DrawThingsGenerationConfig {

    /// Choose Config…'s projection: a refresh, not a merge. Canvas size and (absent a
    /// replacement) the model survive; everything else comes from `dtConfig` or the
    /// defaults, so nothing from the previous config rides along (a leftover Krea 2 LoRA
    /// on a FLUX.2 klein request returns zero images — 2026-08-04). `DTCustomConfig`
    /// carries no size by design.
    static func projecting(dtConfig: DTCustomConfig,
                           keepingCanvasFrom current: DrawThingsGenerationConfig)
    -> (config: DrawThingsGenerationConfig, needsRandomSeed: Bool) {
        var config = DrawThingsGenerationConfig(
            width: current.width, height: current.height, model: current.model)
        var needsRandomSeed = dtConfig.seed == nil
        if let v = dtConfig.model,                  !v.isEmpty  { config.model                   = v }
        if let v = dtConfig.steps                               { config.steps                   = v }
        if let v = dtConfig.guidanceScale                       { config.guidanceScale           = v }
        if let v = dtConfig.seed {
            if v < 0 { needsRandomSeed = true } else { config.seed = v }
        }
        if let v = dtConfig.seedMode,               !v.isEmpty  { config.seedMode                = v }
        if let v = dtConfig.sampler,                !v.isEmpty  { config.sampler                 = v }
        if let v = dtConfig.shift                               { config.shift                   = v }
        if let v = dtConfig.strength                            { config.strength                = v }
        if let v = dtConfig.stochasticSamplingGamma             { config.stochasticSamplingGamma = v }
        if let v = dtConfig.batchCount                          { config.batchCount              = v }
        if let v = dtConfig.numFrames                           { config.numFrames               = v }
        if let v = dtConfig.fps                                 { config.fps                     = v }
        if let v = dtConfig.refinerModel,           !v.isEmpty  { config.refinerModel            = v }
        if let v = dtConfig.refinerStart                        { config.refinerStart            = v }
        if let v = dtConfig.resolutionDependentShift            { config.resolutionDependentShift = v }
        if let v = dtConfig.cfgZeroStar                         { config.cfgZeroStar             = v }
        if let v = dtConfig.maskBlur                            { config.maskBlur                = v }
        if let v = dtConfig.maskBlurOutset                      { config.maskBlurOutset          = v }
        if let v = dtConfig.preserveOriginalAfterInpaint        { config.preserveOriginalAfterInpaint = v }
        if let v = dtConfig.hiresFix                            { config.hiresFix                = v }
        if let v = dtConfig.hiresFixWidth                       { config.hiresFixWidth           = v }
        if let v = dtConfig.hiresFixHeight                      { config.hiresFixHeight          = v }
        if let v = dtConfig.hiresFixStrength                    { config.hiresFixStrength        = v }
        if let v = dtConfig.tiledDecoding                       { config.tiledDecoding           = v }
        if let v = dtConfig.decodingTileWidth                   { config.decodingTileWidth       = v }
        if let v = dtConfig.decodingTileHeight                  { config.decodingTileHeight      = v }
        if let v = dtConfig.decodingTileOverlap                 { config.decodingTileOverlap     = v }
        if let v = dtConfig.tiledDiffusion                      { config.tiledDiffusion          = v }
        if let v = dtConfig.diffusionTileWidth                  { config.diffusionTileWidth      = v }
        if let v = dtConfig.diffusionTileHeight                 { config.diffusionTileHeight     = v }
        if let v = dtConfig.diffusionTileOverlap                { config.diffusionTileOverlap    = v }
        if !dtConfig.loras.isEmpty                              { config.loras                   = dtConfig.loras }
        config.extras = dtConfig.extras
        return (config, needsRandomSeed)
    }

    /// A saved recipe's projection: the same refresh, from a Draw Things config object.
    /// Unlike `DTCustomConfig`, a recipe can carry width and height, and they apply.
    /// Accepts a `{name, configuration}` wrapper too, which some imported configs keep.
    static func projecting(dtJSON dict: [String: Any],
                           keepingCanvasFrom current: DrawThingsGenerationConfig)
    -> (config: DrawThingsGenerationConfig, needsRandomSeed: Bool) {
        let object = dict["configuration"] as? [String: Any] ?? dict
        var config = DrawThingsGenerationConfig(
            width: current.width, height: current.height, model: current.model)
        DTConfigExporter.merge(dtDictionary: object, into: &config)
        let seed = (object["seed"] as? NSNumber)?.intValue
        let needsRandomSeed = seed.map { $0 < 0 } ?? true
        return (config, needsRandomSeed)
    }
}

// MARK: - Whole configs, as Draw Things wrote them

/// One Draw Things config with its `configuration` object kept whole, as JSON.
///
/// For the "Use a saved config…" menu (Render Queue, Story Studio), whose
/// consumers read Draw Things' own JSON. `DTCustomConfig` is the parsed subset
/// Generate applies, and leaves out width, height and every field it doesn't
/// model, so it can't stand in here.
struct DTRawConfig: Identifiable {
    let id = UUID()
    let name: String
    let json: String
}

extension DTConfigImporter {

    /// Draw Things' bundled community presets, whole. Read once per launch.
    static let builtInRaw: [DTRawConfig] = {
        guard let url = Bundle.main.url(forResource: "community_models_configs", withExtension: "json"),
              let data = try? Data(contentsOf: url)
        else { return [] }
        return rawConfigs(fromJSONData: data)
    }()

    /// The user's own `custom_configs.json`, from the file picked in Generate's
    /// Saved Configs sheet. Empty when none has been picked or it can't be read.
    static func customRawFromBookmark() -> [DTRawConfig] {
        guard let bookmark = AppSettings.shared.dtConfigsBookmark else { return [] }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope,
                                 relativeTo: nil, bookmarkDataIsStale: &isStale)
        else { return [] }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return [] }
        return rawConfigs(fromJSONData: data)
    }

    /// Parses a `custom_configs.json`-shaped array of `{name, configuration}`.
    /// Entries without a name or a configuration object are skipped.
    static func rawConfigs(fromJSONData data: Data) -> [DTRawConfig] {
        guard let entries = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return entries.compactMap { entry in
            guard let name = entry["name"] as? String, !name.isEmpty,
                  let configuration = entry["configuration"] as? [String: Any],
                  let json = prettyJSON(configuration)
            else { return nil }
            return DTRawConfig(name: name, json: json)
        }
    }

    /// Generate's current settings, in Draw Things' JSON. Nil if Generate has
    /// never saved any. Read from where Generate stores them on every change, so
    /// it is current without Generate being open.
    static func currentGenerateJSON(store: GenerateConfigStore = .standard) -> String? {
        guard let config = store.load(),
              let compact = DTConfigExporter.encodeDTClipboard(config: config),
              let data = compact.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data)
        else { return nil }
        return prettyJSON(object)
    }

    /// Indented, keys sorted, so it reads well in a Base Config editor.
    static func prettyJSON(_ object: Any) -> String? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
