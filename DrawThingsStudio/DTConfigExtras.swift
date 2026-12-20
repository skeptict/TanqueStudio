//
//  DTConfigExtras.swift
//  Tanque Studio
//
//  The Draw Things settings Tanque doesn't model, carried as data.
//
//  Draw Things has 83 settable config keys (`JSGenerationConfiguration`); Generate models
//  41. The gRPC client already has a `public var` for every one of the 83, so the other
//  42 need no plumbing of their own: they ride in `DrawThingsGenerationConfig.extras`,
//  keyed by Draw Things' own JSON name, and one applier sets the matching client field
//  at the end of `convertConfig`. `controls` (ControlNet) is the one left out — an array
//  of structs needing hint images is a feature of its own.
//

import Foundation
import DrawThingsClient

/// One extra's value: whatever Draw Things' JSON holds for that key.
nonisolated enum DTConfigValue: Codable, Hashable {
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        // Bool first: JSON's true/false never decode as numbers, and the order keeps
        // integral numbers as ints, so `clipSkip: 2` reads back as 2, not 2.0.
        if let v = try? c.decode(Bool.self) { self = .bool(v); return }
        if let v = try? c.decode(Int.self) { self = .int(v); return }
        if let v = try? c.decode(Double.self) { self = .double(v); return }
        self = .string(try c.decode(String.self))
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .bool(let v):   try c.encode(v)
        case .int(let v):    try c.encode(v)
        case .double(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        }
    }

    /// From a `JSONSerialization` value, shaped by the key's kind so a DT preset's
    /// `teaCacheThreshold: 0.2` and `clipSkip: 2` land as the types the applier wants.
    /// Nil for `NSNull`, arrays and objects.
    init?(json: Any, kind: DTConfigKey.Kind) {
        switch kind {
        case .bool:
            if let n = json as? NSNumber { self = .bool(n.boolValue) } else { return nil }
        case .int:
            if let n = json as? NSNumber { self = .int(n.intValue) } else { return nil }
        case .double:
            if let n = json as? NSNumber { self = .double(n.doubleValue) } else { return nil }
        case .string, .choice:
            if let s = json as? String { self = .string(s) } else { return nil }
        case .unsupported:
            return nil
        }
    }

    /// For `JSONSerialization`: Draw Things' JSON, written back as it came.
    var jsonValue: Any {
        switch self {
        case .bool(let v):   return v
        case .int(let v):    return v
        case .double(let v): return v
        case .string(let v): return v
        }
    }

    // Lenient readers. JSON round trips can turn 1.0 into 1, so a double key reads an
    // int and vice versa; a bool key reads 0/1.
    var boolValue: Bool? {
        switch self {
        case .bool(let v):   return v
        case .int(let v):    return v != 0
        case .double(let v): return v != 0
        case .string:        return nil
        }
    }

    var intValue: Int? {
        switch self {
        case .int(let v):    return v
        case .double(let v): return Int(v.rounded())
        case .bool(let v):   return v ? 1 : 0
        case .string:        return nil
        }
    }

    var doubleValue: Double? {
        switch self {
        case .double(let v): return v
        case .int(let v):    return Double(v)
        case .bool(let v):   return v ? 1 : 0
        case .string:        return nil
        }
    }

    var stringValue: String? {
        if case .string(let v) = self { return v }
        return nil
    }
}

nonisolated enum DTConfigExtras {

    /// Sets each extra's field on the client configuration. Called once, last, by
    /// `convertConfig`, so an extra the user set wins over anything worked out before it.
    /// Keys Generate models, unknown keys and `controls` are ignored: a modelled key has
    /// its own field and section, and one source of truth.
    ///
    /// Three keys translate, as Draw Things' own script bridge translates them
    /// (`ScriptModels.swift:263–282`, `:297–316`): `causalInference` 0 means off,
    /// `compressionArtifacts` and `colorCalibration` are named.
    static func apply(_ extras: [String: DTConfigValue], to c: inout DrawThingsConfiguration) {
        for (key, value) in extras {
            switch key {
            case "aestheticScore":              if let v = value.doubleValue { c.aestheticScore = Float(v) }
            case "negativeAestheticScore":      if let v = value.doubleValue { c.negativeAestheticScore = Float(v) }
            case "causalInference":
                if let v = value.intValue {
                    c.causalInferenceEnabled = v > 0
                    c.causalInference = Int32(v)
                }
            case "causalInferencePad":          if let v = value.intValue { c.causalInferencePad = Int32(v) }
            case "cfgZeroInitSteps":            if let v = value.intValue { c.cfgZeroInitSteps = Int32(v) }
            case "clipSkip":                    if let v = value.intValue { c.clipSkip = Int32(v) }
            case "clipWeight":                  if let v = value.doubleValue { c.clipWeight = Float(v) }
            case "clipLText":                   c.clipLText = nonEmpty(value)
            case "openClipGText":               c.openClipGText = nonEmpty(value)
            case "t5Text":                      c.t5Text = nonEmpty(value)
            case "colorCalibration":
                c.colorCalibration = value.stringValue?.lowercased() == "lab" ? .lab : .disabled
            case "compressionArtifacts":
                switch value.stringValue?.lowercased() {
                case "h264": c.compressionArtifacts = .h264
                case "h265": c.compressionArtifacts = .h265
                case "jpeg": c.compressionArtifacts = .jpeg
                default:     c.compressionArtifacts = .disabled
                }
            case "compressionArtifactsQuality":
                if let v = value.doubleValue { c.compressionArtifactsQuality = Float(min(max(v, 0), 100)) }
            case "cropLeft":                    if let v = value.intValue { c.cropLeft = Int32(v) }
            case "cropTop":                     if let v = value.intValue { c.cropTop = Int32(v) }
            case "expandPromptToJson":          if let v = value.boolValue { c.expandPromptToJson = v }
            case "faceRestoration":             c.faceRestoration = nonEmpty(value)
            case "guidanceEmbed":               if let v = value.doubleValue { c.guidanceEmbed = Float(v) }
            case "speedUpWithGuidanceEmbed":    if let v = value.boolValue { c.speedUpWithGuidanceEmbed = v }
            case "guidingFrameNoise":           if let v = value.doubleValue { c.guidingFrameNoise = Float(v) }
            case "imageGuidanceScale":          if let v = value.doubleValue { c.imageGuidanceScale = Float(v) }
            case "imagePriorSteps":             if let v = value.intValue { c.imagePriorSteps = Int32(v) }
            case "negativePromptForImagePrior": if let v = value.boolValue { c.negativePromptForImagePrior = v }
            case "motionScale":                 if let v = value.intValue { c.motionScale = Int32(v) }
            case "startFrameGuidance":          if let v = value.doubleValue { c.startFrameGuidance = Float(v) }
            case "separateClipL":               if let v = value.boolValue { c.separateClipL = v }
            case "separateOpenClipG":           if let v = value.boolValue { c.separateOpenClipG = v }
            case "separateT5":                  if let v = value.boolValue { c.separateT5 = v }
            case "sharpness":                   if let v = value.doubleValue { c.sharpness = Float(v) }
            case "stage2Steps":                 if let v = value.intValue { c.stage2Steps = Int32(v) }
            case "stage2Guidance":              if let v = value.doubleValue { c.stage2Guidance = Float(v) }
            case "stage2Shift":                 if let v = value.doubleValue { c.stage2Shift = Float(v) }
            case "t5TextEncoder":               if let v = value.boolValue { c.t5TextEncoder = v }
            case "teaCache":                    if let v = value.boolValue { c.teaCache = v }
            case "teaCacheStart":               if let v = value.intValue { c.teaCacheStart = Int32(v) }
            case "teaCacheEnd":                 if let v = value.intValue { c.teaCacheEnd = Int32(v) }
            case "teaCacheThreshold":           if let v = value.doubleValue { c.teaCacheThreshold = Float(v) }
            case "teaCacheMaxSkipSteps":        if let v = value.intValue { c.teaCacheMaxSkipSteps = Int32(v) }
            case "upscaler":                    c.upscaler = nonEmpty(value)
            case "upscalerScaleFactor":         if let v = value.intValue { c.upscalerScaleFactor = Int32(v) }
            case "zeroNegativePrompt":          if let v = value.boolValue { c.zeroNegativePrompt = v }
            default:                            break
            }
        }
    }

    private static func nonEmpty(_ value: DTConfigValue) -> String? {
        guard let s = value.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty
        else { return nil }
        return s
    }

    /// Every key Generate doesn't model, picked out of a Draw Things config object — a
    /// preset, a pasted clipboard, a PNG's `v2` blob. Modelled keys, unknown keys and
    /// `controls` are left behind.
    ///
    /// `droppingDefaults` leaves out values equal to Draw Things' default. Draw Things
    /// writes all 83 keys into every clipboard, preset and `v2` blob, so without it every
    /// import would carry 41 extras that change nothing. Off for Tanque's own
    /// `tanque.extras`, where each one was put there on purpose.
    static func extras(fromDTDictionary dict: [String: Any],
                       droppingDefaults: Bool = true) -> [String: DTConfigValue] {
        var extras: [String: DTConfigValue] = [:]
        for row in DTConfigKeyCatalog.extraRows {
            guard let raw = dict[row.key], let value = DTConfigValue(json: raw, kind: row.kind) else { continue }
            if droppingDefaults && isDefault(value, for: row) { continue }
            extras[row.key] = value
        }
        return extras
    }

    /// Files a Draw Things config object's extras into `extras` the way a clipboard paste
    /// treats every field: a key the JSON carries is set, or removed when it's at Draw
    /// Things' default; a key it doesn't carry is left alone.
    static func merge(dtDictionary dict: [String: Any], into extras: inout [String: DTConfigValue]) {
        for row in DTConfigKeyCatalog.extraRows {
            guard let raw = dict[row.key] else { continue }
            if let value = DTConfigValue(json: raw, kind: row.kind), !isDefault(value, for: row) {
                extras[row.key] = value
            } else {
                extras[row.key] = nil
            }
        }
    }

    /// Extras as Draw Things JSON entries, for an export to add to its dictionary. Only
    /// catalog extras: a stray modelled key can't overwrite the real one.
    static func jsonEntries(_ extras: [String: DTConfigValue]) -> [String: Any] {
        var out: [String: Any] = [:]
        for (key, value) in extras where DTConfigKeyCatalog.row(key)?.isExtra == true {
            out[key] = value.jsonValue
        }
        return out
    }

    /// Whether two values of one key are the same setting, read as `isDefault` reads them.
    /// Nil on either side stands for Draw Things' default; numbers allow for the Float32
    /// round trip a value makes through Draw Things.
    static func same(_ a: DTConfigValue?, _ b: DTConfigValue?, for row: DTConfigKey) -> Bool {
        let a = a ?? row.defaultValue, b = b ?? row.defaultValue
        switch row.kind {
        case .bool:
            return (a?.boolValue ?? false) == (b?.boolValue ?? false)
        case .int, .double:
            guard let x = a?.doubleValue, let y = b?.doubleValue else {
                return a?.doubleValue == b?.doubleValue
            }
            return abs(x - y) < 0.0001
        case .choice:
            return a?.stringValue?.lowercased() == b?.stringValue?.lowercased()
        case .string:
            func text(_ v: DTConfigValue?) -> String {
                (v?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return text(a) == text(b)
        case .unsupported:
            return true
        }
    }

    /// Whether `value` is the key's Draw Things default, read the way the wire reads it:
    /// numbers by value (0 and 0.0 alike), names case-insensitively, empty text as unset.
    static func isDefault(_ value: DTConfigValue, for row: DTConfigKey) -> Bool {
        switch row.kind {
        case .bool:
            return value.boolValue == row.defaultValue?.boolValue
        case .int, .double:
            guard let v = value.doubleValue, let d = row.defaultValue?.doubleValue else { return false }
            return abs(v - d) < 1e-9
        case .choice:
            return value.stringValue?.lowercased() == row.defaultValue?.stringValue?.lowercased()
        case .string:
            return (value.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .unsupported:
            return true
        }
    }
}

// MARK: - What convertConfig sends

extension DrawThingsGenerationConfig {

    /// The T5 text encoder switch `convertConfig` sends: an extra if one is set, otherwise
    /// on for the FLUX, Z Image and SD3 families (LTX falls through to off, as LTX-2 needs).
    var effectiveT5TextEncoder: Bool {
        if let explicit = extras["t5TextEncoder"]?.boolValue { return explicit }
        switch LatentModelFamily.detect(from: model) {
        case .flux, .zImage, .sd3: return true
        default:                   return false
        }
    }

    /// CFG Zero\* as sent: the explicit choice, or on for a model named "turbo", whose
    /// low-guidance output needs it.
    var effectiveCfgZeroStar: Bool {
        cfgZeroStar ?? model.lowercased().contains("turbo")
    }

    /// The shift sent: computed from the size while Resolution Dpt. Shift is on (Draw
    /// Things treats an explicit shift as turning RDS off), otherwise the slider's.
    var effectiveShift: Double {
        effectiveResolutionDependentShift
            ? Self.rdsComputedShift(width: width, height: height)
            : shift
    }

    /// Whether an extra takes effect: always, unless it depends on a setting (TeaCache
    /// for its threshold, Separate T5 Prompt for the T5 prompt) that is at its default,
    /// i.e. off.
    func extraTakesEffect(_ key: String) -> Bool {
        guard let parent = DTConfigKeyCatalog.row(key)?.parent else { return true }
        if parent == "cfgZeroStar" { return effectiveCfgZeroStar }
        guard let parentRow = DTConfigKeyCatalog.row(parent) else { return true }
        guard let value = sentValue(forExtra: parent) else { return false }
        return !DTConfigExtras.isDefault(value, for: parentRow)
    }

    /// What will be sent for a key Generate doesn't model: its extra, or the client's
    /// default — which is Draw Things' own — when there is none. Nil for keys outside
    /// the catalog's extras, and for text keys left unset.
    func sentValue(forExtra key: String) -> DTConfigValue? {
        if key == "t5TextEncoder" { return .bool(effectiveT5TextEncoder) }
        if let value = extras[key] { return value }
        return DTConfigKeyCatalog.row(key)?.defaultValue
    }
}

// MARK: - Display

extension DTConfigKey {
    /// A value as the recipe shows it: "on", "2", "0.06", "h264", a file's stem. Nil reads
    /// "unset" (text keys with nothing set).
    func display(_ value: DTConfigValue?) -> String {
        guard let value else { return "unset" }
        switch (key, value.intValue) {
        case ("causalInference", 0):     return "off"
        case ("teaCacheEnd", -1):        return "last step"
        case ("upscalerScaleFactor", 0): return "auto"
        default: break
        }
        switch kind {
        case .bool:
            return value.boolValue == true ? "on" : "off"
        case .int:
            return value.intValue.map(String.init) ?? "\u{2014}"
        case .double:
            return value.doubleValue.map {
                $0.formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
            } ?? "\u{2014}"
        case .choice:
            return value.stringValue ?? "\u{2014}"
        case .string:
            let text = value.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty else { return "unset" }
            if text.hasSuffix(".ckpt") { return String(text.dropLast(5)) }
            return text.count > 24 ? String(text.prefix(23)) + "\u{2026}" : text
        case .unsupported:
            return ""
        }
    }
}
