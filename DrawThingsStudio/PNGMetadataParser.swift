//
//  PNGMetadataParser.swift
//  DrawThingsStudio
//
//  Extracts AI generation metadata from PNG files (A1111, Draw Things, ComfyUI)
//

import Foundation
import ImageIO

// MARK: - Metadata Types

nonisolated enum PNGMetadataFormat: String {
    case a1111 = "A1111 / Forge"
    case drawThings = "Draw Things"
    case comfyUI = "ComfyUI"
    case unknown = "Unknown"
}

nonisolated struct PNGMetadataLoRA {
    var file: String
    var weight: Double
    var mode: String

    init(file: String, weight: Double = 1.0, mode: String = "all") {
        self.file = file
        self.weight = weight
        self.mode = mode
    }
}

nonisolated struct PNGMetadata {
    var prompt: String?
    var negativePrompt: String?
    var width: Int?
    var height: Int?
    var steps: Int?
    var guidanceScale: Double?
    var seed: Int?
    var sampler: String?
    var model: String?
    var strength: Double?
    var shift: Double?
    var resolutionDependentShift: Bool?
    var seedMode: String?
    var numFrames: Int?
    var fps: Int?
    var loras: [PNGMetadataLoRA] = []
    var refinerModel: String?
    var refinerStart: Double?

    // Inpainting group.
    var maskBlur: Double?
    var maskBlurOutset: Int?
    var preserveOriginalAfterInpaint: Bool?

    // Hires Fix group. Width/height in raw pixels (matches DrawThingsGenerationConfig).
    var hiresFix: Bool?
    var hiresFixWidth: Int?
    var hiresFixHeight: Int?
    var hiresFixStrength: Double?

    // Tiling groups. Raw pixels.
    var tiledDecoding: Bool?
    var decodingTileWidth: Int?
    var decodingTileHeight: Int?
    var decodingTileOverlap: Int?
    var tiledDiffusion: Bool?
    var diffusionTileWidth: Int?
    var diffusionTileHeight: Int?
    var diffusionTileOverlap: Int?

    // SDXL size-conditioning group. Raw pixels.
    var originalImageWidth: Int?
    var originalImageHeight: Int?
    var targetImageWidth: Int?
    var targetImageHeight: Int?
    var negativeOriginalImageWidth: Int?
    var negativeOriginalImageHeight: Int?

    // TCD-only sampler parameter, and the cfgZeroStar toggle — both TS extensions
    // riding in the "tanque" object when the source is a TS-written PNG.
    var stochasticSamplingGamma: Double?
    var cfgZeroStar: Bool?

    /// Draw Things settings Generate doesn't model ("+ Parameter"): from a Tanque PNG's
    /// `tanque.extras`, or picked out of a Draw Things PNG's `v2` blob.
    var extras: [String: DTConfigValue] = [:]
    /// Whether the image records those settings at all, so a key missing from `extras`
    /// means "at Draw Things' default" rather than "not recorded": true for a Draw Things
    /// PNG's `v2` blob, which lists every setting, and for Tanque PNGs since 0.9.65,
    /// which always write `tanque.extras`.
    var recordsExtras = false

    var format: PNGMetadataFormat = .unknown

    /// Raw v2 config dictionary from Draw Things JSON (camelCase keys)
    var rawV2Config: [String: Any]?
    /// Top-level fields from Draw Things JSON (mask_blur, profile.duration, etc.)
    var rawTopLevel: [String: Any]?

    /// Raw text of the metadata chunk (for display/debugging)
    var rawText: String?

    var hasPrompt: Bool { prompt != nil && !(prompt?.isEmpty ?? true) }
    var hasConfig: Bool { steps != nil || guidanceScale != nil || seed != nil || sampler != nil || model != nil }
    var hasLoRAs: Bool { !loras.isEmpty }

    /// The metadata as it arrived, for the drawer's raw viewer: pretty-printed when
    /// the chunk is JSON, verbatim otherwise (A1111 params, XMP).
    ///
    /// Deliberately rendered from `rawText`, not from the parsed fields — the viewer
    /// exists to show what the file *carried* independent of what the applier chose
    /// to read, which is the diagnostic the original import gap needed. Re-encoding
    /// the parsed struct would show exactly the lossy view this is meant to check.
    var displayJSON: String? {
        guard let raw = rawText, !raw.isEmpty else { return nil }
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data),
              let pretty = try? JSONSerialization.data(withJSONObject: obj,
                                                       options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: pretty, encoding: .utf8) else { return raw }
        return text
    }
}

// MARK: - Parser

nonisolated struct PNGMetadataParser {

    // MARK: - Public API

    static func parse(url: URL) -> PNGMetadata? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return parse(data: data, url: url)
    }

    static func parse(data: Data, url: URL? = nil) -> PNGMetadata? {
        // Extract PNG text chunks via manual binary parsing
        let chunks = extractTextChunks(from: data)

        // Debug: dump all found chunk keys to /tmp for diagnostics
        var debugInfo = "PNG chunk keys found: \(chunks.keys.sorted().joined(separator: ", "))\n"
        debugInfo += "Total chunks: \(chunks.count)\n"
        for (key, value) in chunks.sorted(by: { $0.key < $1.key }) {
            debugInfo += "[\(key)] (\(value.count) chars): \(value)\n\n"
        }

        // Also try CGImageSource properties for diagnostics
        if let url = url {
            if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
               let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] {
                debugInfo += "\nCGImageSource properties keys: \(props.keys.sorted().joined(separator: ", "))\n"
                for (key, value) in props.sorted(by: { $0.key < $1.key }) {
                    debugInfo += "CGI[\(key)]: \(String(describing: value))\n"
                }
            }
        }

        // Write to sandbox-safe location (debug builds only)
        #if DEBUG
        if let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let dir = appSupport.appendingPathComponent("TanqueStudio")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? debugInfo.write(to: dir.appendingPathComponent("png_debug.log"), atomically: true, encoding: .utf8)
        }
        #endif

        // Try A1111 format: tEXt chunk with key "parameters"
        if let parameters = chunks["parameters"] {
            var meta = parseA1111(parameters)
            meta.rawText = parameters
            return meta
        }

        // Try ComfyUI format: tEXt chunk with key "prompt" (JSON)
        if let promptJSON = chunks["prompt"] {
            var meta = parseComfyUI(promptJSON: promptJSON, workflowJSON: chunks["workflow"])
            meta.rawText = promptJSON
            return meta
        }

        // Try Draw Things format: XMP metadata via CGImageSource
        if let url = url {
            if var meta = parseDrawThingsXMP(url: url) {
                enrichFromDTSMetadata(&meta, chunks: chunks)
                return meta
            }
        }

        // Also check if XMP is in iTXt chunks we extracted
        if let xmp = chunks["XML:com.adobe.xmp"] {
            var meta = parseDrawThingsFromXMP(xmp)
            if meta.hasPrompt || meta.hasConfig {
                enrichFromDTSMetadata(&meta, chunks: chunks)
                return meta
            }
        }

        // Fallback: DTS-only images (generated by DTS — have dts_metadata but no native DT XMP)
        if let dtsStr = chunks["dts_metadata"],
           let dtsData = dtsStr.data(using: .utf8),
           let dtsJSON = try? JSONSerialization.jsonObject(with: dtsData) as? [String: Any],
           let configJSON = dtsJSON["config"] as? [String: Any] {
            var meta = PNGMetadata()
            // Top-level fields
            meta.prompt          = dtsJSON["prompt"] as? String
            meta.negativePrompt  = (dtsJSON["negativePrompt"] as? String) ?? (configJSON["negativePrompt"] as? String)
            // Config fields (camelCase keys match DrawThingsGenerationConfig Codable)
            meta.model           = configJSON["model"] as? String
            meta.width           = configJSON["width"] as? Int
            meta.height          = configJSON["height"] as? Int
            meta.steps           = configJSON["steps"] as? Int
            meta.guidanceScale   = extractDouble(configJSON, key: "guidanceScale")
            meta.seed            = configJSON["seed"] as? Int
            meta.sampler         = configJSON["sampler"] as? String
            meta.seedMode        = configJSON["seedMode"] as? String
            meta.shift           = extractDouble(configJSON, key: "shift")
            meta.strength        = extractDouble(configJSON, key: "strength")
            meta.resolutionDependentShift = configJSON["resolutionDependentShift"] as? Bool
            meta.format          = .drawThings
            if let loraArray = configJSON["loras"] as? [[String: Any]] {
                for loraDict in loraArray {
                    let file = loraDict["file"] as? String ?? ""
                    let weight = loraDict["weight"] as? Double ?? (loraDict["weight"] as? NSNumber).map(\.doubleValue) ?? 1.0
                    let mode = loraDict["mode"] as? String ?? "all"
                    if !file.isEmpty {
                        meta.loras.append(PNGMetadataLoRA(file: file, weight: weight, mode: mode))
                    }
                }
            }
            if meta.prompt != nil || meta.model != nil {
                return meta
            }
        }

        return nil
    }

    /// Extracts a Double from a JSON dict, tolerating both native Double and NSNumber (from JSONSerialization).
    private static func extractDouble(_ dict: [String: Any], key: String) -> Double? {
        (dict[key] as? Double) ?? (dict[key] as? NSNumber).map(\.doubleValue)
    }

    /// Enriches parsed metadata with fields from the DTS-embedded `dts_metadata` iTXt chunk.
    /// Only fills in fields that are nil — preserves native XMP values where they already exist.
    private static func enrichFromDTSMetadata(_ meta: inout PNGMetadata, chunks: [String: String]) {
        guard let dtsStr = chunks["dts_metadata"],
              let dtsData = dtsStr.data(using: .utf8),
              let dtsJSON = try? JSONSerialization.jsonObject(with: dtsData) as? [String: Any],
              let configJSON = dtsJSON["config"] as? [String: Any] else { return }
        // Top-level fields
        if meta.prompt == nil          { meta.prompt          = dtsJSON["prompt"] as? String }
        if meta.negativePrompt == nil  { meta.negativePrompt  = (dtsJSON["negativePrompt"] as? String) ?? (configJSON["negativePrompt"] as? String) }
        // Config fields (camelCase keys match DrawThingsGenerationConfig Codable)
        if meta.model == nil           { meta.model           = configJSON["model"] as? String }
        if meta.width == nil           { meta.width           = configJSON["width"] as? Int }
        if meta.height == nil          { meta.height          = configJSON["height"] as? Int }
        if meta.steps == nil           { meta.steps           = configJSON["steps"] as? Int }
        if meta.guidanceScale == nil   { meta.guidanceScale   = extractDouble(configJSON, key: "guidanceScale") }
        if meta.seed == nil            { meta.seed            = configJSON["seed"] as? Int }
        if meta.sampler == nil         { meta.sampler         = configJSON["sampler"] as? String }
        if meta.seedMode == nil        { meta.seedMode        = configJSON["seedMode"] as? String }
        if meta.shift == nil           { meta.shift           = extractDouble(configJSON, key: "shift") }
        if meta.strength == nil        { meta.strength        = extractDouble(configJSON, key: "strength") }
        if meta.resolutionDependentShift == nil { meta.resolutionDependentShift = configJSON["resolutionDependentShift"] as? Bool }
        if meta.loras.isEmpty, let loraArray = configJSON["loras"] as? [[String: Any]] {
            for loraDict in loraArray {
                let file = loraDict["file"] as? String ?? ""
                let weight = loraDict["weight"] as? Double ?? (loraDict["weight"] as? NSNumber).map(\.doubleValue) ?? 1.0
                let mode = loraDict["mode"] as? String ?? "all"
                if !file.isEmpty {
                    meta.loras.append(PNGMetadataLoRA(file: file, weight: weight, mode: mode))
                }
            }
        }
    }

    // MARK: - PNG Chunk Extraction

    /// Extracts tEXt and iTXt chunks from raw PNG data.
    /// PNG format: 8-byte signature, then chunks of [4-byte length (big-endian)][4-byte type][data][4-byte CRC]
    private static func extractTextChunks(from data: Data) -> [String: String] {
        let bytes = [UInt8](data)
        var results: [String: String] = [:]

        // Validate PNG signature: 137 80 78 71 13 10 26 10
        guard bytes.count > 8,
              bytes[0] == 0x89, bytes[1] == 0x50, bytes[2] == 0x4E, bytes[3] == 0x47,
              bytes[4] == 0x0D, bytes[5] == 0x0A, bytes[6] == 0x1A, bytes[7] == 0x0A else {
            return results
        }

        var offset = 8

        while offset + 8 <= bytes.count {
            // Read chunk length (big-endian)
            let length = Int(bytes[offset]) << 24 | Int(bytes[offset + 1]) << 16 |
                         Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3])
            offset += 4

            // Read chunk type
            guard offset + 4 <= bytes.count else { break }
            let typeBytes = Array(bytes[offset..<offset + 4])
            let chunkType = String(bytes: typeBytes, encoding: .ascii) ?? ""
            offset += 4

            guard length >= 0, offset + length <= bytes.count else { break }

            if chunkType == "tEXt" {
                // tEXt: keyword\0text
                let chunkData = Array(bytes[offset..<offset + length])
                if let nullIndex = chunkData.firstIndex(of: 0) {
                    let keyword = String(bytes: chunkData[0..<nullIndex], encoding: .isoLatin1) ?? ""
                    let value = String(bytes: chunkData[(nullIndex + 1)...], encoding: .isoLatin1) ?? ""
                    if !keyword.isEmpty {
                        results[keyword] = value
                    }
                }
            } else if chunkType == "iTXt" {
                // iTXt: keyword\0 compressionFlag(1) compressionMethod(1) languageTag\0 translatedKeyword\0 text
                let chunkData = Array(bytes[offset..<offset + length])
                if let nullIndex = chunkData.firstIndex(of: 0) {
                    let keyword = String(bytes: chunkData[0..<nullIndex], encoding: .utf8) ?? ""
                    // Skip compression flag (1 byte) + compression method (1 byte)
                    var textStart = nullIndex + 3
                    // Skip language tag (null-terminated)
                    if let langEnd = chunkData[textStart...].firstIndex(of: 0) {
                        textStart = langEnd + 1
                    }
                    // Skip translated keyword (null-terminated)
                    if textStart < chunkData.count, let transEnd = chunkData[textStart...].firstIndex(of: 0) {
                        textStart = transEnd + 1
                    }
                    if textStart < chunkData.count {
                        let text = String(bytes: chunkData[textStart...], encoding: .utf8) ?? ""
                        if !keyword.isEmpty {
                            results[keyword] = text
                        }
                    }
                }
            } else if chunkType == "IEND" {
                break
            }

            // Skip chunk data + 4-byte CRC
            offset += length + 4
        }

        return results
    }

    // MARK: - A1111 / Forge Parser

    /// Parses A1111/Forge "parameters" text format:
    /// ```
    /// positive prompt text
    /// Negative prompt: negative text
    /// Steps: 50, Sampler: PLMS, CFG scale: 7, Seed: 158349270, Size: 512x512, Model: name
    /// ```
    private static func parseA1111(_ text: String) -> PNGMetadata {
        var meta = PNGMetadata(format: .a1111)

        // Split into prompt section and parameters line
        let parts = text.components(separatedBy: "\nSteps: ")

        if parts.count >= 2 {
            let promptSection = parts[0]
            let paramsLine = "Steps: " + parts[1...].joined(separator: "\nSteps: ")

            // Split prompt section into positive and negative
            let promptParts = promptSection.components(separatedBy: "\nNegative prompt: ")
            meta.prompt = promptParts[0].trimmingCharacters(in: .whitespacesAndNewlines)
            if promptParts.count > 1 {
                meta.negativePrompt = promptParts[1...].joined(separator: "\nNegative prompt: ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }

            // Parse key-value parameters
            parseA1111Params(paramsLine, into: &meta)
        } else {
            // No "Steps:" line — might just be a prompt
            let promptParts = text.components(separatedBy: "\nNegative prompt: ")
            meta.prompt = promptParts[0].trimmingCharacters(in: .whitespacesAndNewlines)
            if promptParts.count > 1 {
                meta.negativePrompt = promptParts[1...].joined(separator: "\nNegative prompt: ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        return meta
    }

    private static func parseA1111Params(_ line: String, into meta: inout PNGMetadata) {
        if let match = line.firstMatch(of: /Steps:\s*(\d+)/) {
            meta.steps = Int(match.1)
        }
        if let match = line.firstMatch(of: /Sampler:\s*([^,]+)/) {
            meta.sampler = String(match.1).trimmingCharacters(in: .whitespaces)
        }
        if let match = line.firstMatch(of: /CFG scale:\s*([\d.]+)/) {
            meta.guidanceScale = Double(match.1)
        }
        if let match = line.firstMatch(of: /Seed:\s*(-?\d+)/) {
            meta.seed = Int(match.1)
        }
        if let match = line.firstMatch(of: /Size:\s*(\d+)x(\d+)/) {
            meta.width = Int(match.1)
            meta.height = Int(match.2)
        }
        if let match = line.firstMatch(of: /Model:\s*([^,]+)/) {
            meta.model = String(match.1).trimmingCharacters(in: .whitespaces)
        }
        if let match = line.firstMatch(of: /Denoising strength:\s*([\d.]+)/) {
            meta.strength = Double(match.1)
        }
    }

    // MARK: - Draw Things XMP Parser

    /// Uses CGImageSource to read Draw Things metadata.
    /// Draw Things stores JSON in Exif.UserComment with short keys like "c" (prompt), "uc" (negative).
    private static func parseDrawThingsXMP(url: URL) -> PNGMetadata? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else {
            return nil
        }

        // Primary path: {Exif}.UserComment contains JSON
        if let exifDict = properties[kCGImagePropertyExifDictionary as String] as? [String: Any],
           let userComment = exifDict[kCGImagePropertyExifUserComment as String] as? String {
            if let meta = parseDrawThingsJSON(userComment) {
                return meta
            }
        }

        // Fallback: check PNG Description
        if let pngDict = properties[kCGImagePropertyPNGDictionary as String] as? [String: Any],
           let desc = pngDict[kCGImagePropertyPNGDescription as String] as? String {
            // Description is typically the human-readable prompt, not JSON
            var meta = PNGMetadata(format: .drawThings)
            meta.prompt = desc
            meta.rawText = desc
            // Try to get dimensions from properties
            if let w = properties["PixelWidth"] as? Int { meta.width = w }
            if let h = properties["PixelHeight"] as? Int { meta.height = h }
            if meta.hasPrompt { return meta }
        }

        return nil
    }

    /// Public entry point for parsing Draw Things JSON directly (e.g. from CGImageSource Exif)
    static func parseDrawThingsJSONPublic(_ jsonString: String) -> PNGMetadata? {
        return parseDrawThingsJSON(jsonString)
    }

    /// Parse Draw Things JSON which uses short keys:
    /// "c" = prompt, "uc" = negative prompt, "model", "sampler", "scale", "size", "lora", etc.
    /// Full config is also available in "v2" with long key names.
    private static func parseDrawThingsJSON(_ jsonString: String) -> PNGMetadata? {
        guard let data = jsonString.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        var meta = PNGMetadata(format: .drawThings)
        meta.rawText = jsonString

        // Draw Things short keys
        meta.prompt = json["c"] as? String ?? json["prompt"] as? String
        meta.negativePrompt = json["uc"] as? String ?? json["negative_prompt"] as? String
        meta.model = json["model"] as? String ?? json["file"] as? String
        meta.sampler = json["sampler"] as? String

        // Size comes as "2048x1152" string
        if let sizeStr = json["size"] as? String {
            let parts = sizeStr.split(separator: "x")
            if parts.count == 2, let w = Int(parts[0]), let h = Int(parts[1]) {
                meta.width = w
                meta.height = h
            }
        }
        if meta.width == nil, let w = json["width"] as? Int { meta.width = w }
        if meta.height == nil, let h = json["height"] as? Int { meta.height = h }

        if let s = json["steps"] as? Int { meta.steps = s }
        else if let s = json["steps"] as? Double { meta.steps = Int(s) }

        // Guidance scale: "scale" in DT short format, or various long names
        if let g = json["scale"] as? Double { meta.guidanceScale = g }
        else if let g = json["scale"] as? Int { meta.guidanceScale = Double(g) }
        else if let g = json["guidance_scale"] as? Double { meta.guidanceScale = g }
        else if let g = json["guidanceScale"] as? Double { meta.guidanceScale = g }

        if let seed = json["seed"] as? Int { meta.seed = seed }
        else if let seed = json["seed"] as? UInt32 { meta.seed = Int(seed) }
        else if let seed = json["seed"] as? Double { meta.seed = Int(seed) }

        if let str = json["strength"] as? Double { meta.strength = str }
        else if let str = json["strength"] as? Int { meta.strength = Double(str) }

        if let sh = json["shift"] as? Double { meta.shift = sh }
        if let sm = json["seed_mode"] as? String { meta.seedMode = sm }

        // Video group. `PNGMetadata` and the applier have carried these since the video
        // work, but nothing ever read them out of a real Draw Things PNG — so importing
        // a DT video render silently reset frame count and fps to the model default.
        // DT's own writer emits both at top level (ImageConverter.swift).
        if let nf = json["num_frames"] as? Int { meta.numFrames = nf }
        else if let nf = json["num_frames"] as? Double { meta.numFrames = Int(nf) }
        if let f = json["fps"] as? Int { meta.fps = f }
        else if let f = json["fps"] as? Double { meta.fps = Int(f) }

        // LoRAs: top-level "lora" array with "model" and "weight" keys
        if let loraArray = json["lora"] as? [[String: Any]] {
            for loraDict in loraArray {
                let file = loraDict["model"] as? String ?? loraDict["file"] as? String ?? ""
                let weight = loraDict["weight"] as? Double ?? 1.0
                let mode = loraDict["mode"] as? String ?? "all"
                if !file.isEmpty {
                    meta.loras.append(PNGMetadataLoRA(file: file, weight: weight, mode: mode))
                }
            }
        }

        // Refiner: "refiner" is what DT's own writer emits (ImageConverter line
        // 1822); "refiner_model" is the HTTP-API spelling kept as a fallback.
        if let rm = (json["refiner"] as? String) ?? (json["refiner_model"] as? String),
           !rm.isEmpty { meta.refinerModel = rm }
        if let rs = json["refiner_start"] as? Double { meta.refinerStart = rs }
        else if let rs = json["refiner_start"] as? Float { meta.refinerStart = Double(rs) }

        // Inpainting group.
        if let mb = json["mask_blur"] as? Double { meta.maskBlur = mb }
        else if let mb = json["mask_blur"] as? Int { meta.maskBlur = Double(mb) }
        if let mbo = json["mask_blur_outset"] as? Int { meta.maskBlurOutset = mbo }

        // Hires Fix — DT's "first_stage_size" is a "WxH" string, matching "size" above.
        if let hf = json["hires_fix"] as? Bool { meta.hiresFix = hf }
        if let sizeStr = json["first_stage_size"] as? String {
            let parts = sizeStr.split(separator: "x")
            if parts.count == 2, let w = Int(parts[0]), let h = Int(parts[1]) {
                meta.hiresFixWidth = w
                meta.hiresFixHeight = h
            }
        }
        if let ss = json["second_stage_strength"] as? Double { meta.hiresFixStrength = ss }
        else if let ss = json["second_stage_strength"] as? Float { meta.hiresFixStrength = Double(ss) }

        // Tiling groups — DT stores tile dims in pixels here (already ×64'd back up).
        if let td = json["tiled_decoding"] as? Bool { meta.tiledDecoding = td }
        if let w = json["decoding_tile_width"] as? Int   { meta.decodingTileWidth = w }
        if let h = json["decoding_tile_height"] as? Int  { meta.decodingTileHeight = h }
        if let o = json["decoding_tile_overlap"] as? Int { meta.decodingTileOverlap = o }
        if let td = json["tiled_diffusion"] as? Bool { meta.tiledDiffusion = td }
        if let w = json["diffusion_tile_width"] as? Int   { meta.diffusionTileWidth = w }
        if let h = json["diffusion_tile_height"] as? Int  { meta.diffusionTileHeight = h }
        if let o = json["diffusion_tile_overlap"] as? Int { meta.diffusionTileOverlap = o }

        // SDXL size conditioning — "WxH" strings, matching "size" above.
        func parseWxH(_ key: String) -> (Int, Int)? {
            guard let str = json[key] as? String else { return nil }
            let parts = str.split(separator: "x")
            guard parts.count == 2, let w = Int(parts[0]), let h = Int(parts[1]) else { return nil }
            return (w, h)
        }
        if let (w, h) = parseWxH("target_size") { meta.targetImageWidth = w; meta.targetImageHeight = h }
        if let (w, h) = parseWxH("original_size") { meta.originalImageWidth = w; meta.originalImageHeight = h }
        if let (w, h) = parseWxH("negative_original_size") {
            meta.negativeOriginalImageWidth = w; meta.negativeOriginalImageHeight = h
        }

        // TCD-only sampling parameter.
        if let g = json["stochastic_sampling_gamma"] as? Double { meta.stochasticSamplingGamma = g }

        // "tanque" — TS's namespaced extension object for fields DT has no key for.
        if let tanque = json["tanque"] as? [String: Any] {
            if let rds = tanque["resolution_dependent_shift"] as? Bool {
                meta.resolutionDependentShift = rds
            }
            if let cz = tanque["cfg_zero_star"] as? Bool { meta.cfgZeroStar = cz }
            if let po = tanque["preserve_original_after_inpaint"] as? Bool {
                meta.preserveOriginalAfterInpaint = po
            }
            if let extras = tanque["extras"] as? [String: Any] {
                meta.extras = DTConfigExtras.extras(fromDTDictionary: extras, droppingDefaults: false)
                meta.recordsExtras = true
            }
        }

        // Store raw top-level for config export (mask_blur, profile.duration, etc.)
        meta.rawTopLevel = json

        // "v2" contains the full config with long key names — use as fallback/enrichment
        if let v2 = json["v2"] as? [String: Any] {
            meta.rawV2Config = v2
            meta.recordsExtras = true

            if meta.model == nil || meta.model?.isEmpty == true {
                meta.model = v2["model"] as? String
            }
            if meta.shift == nil {
                if let sh = v2["shift"] as? Double { meta.shift = sh }
            }
            if meta.guidanceScale == nil {
                if let g = v2["guidanceScale"] as? Double { meta.guidanceScale = g }
            }
            // v2 refiner fields
            if meta.refinerModel == nil {
                if let rm = v2["refinerModel"] as? String, !rm.isEmpty { meta.refinerModel = rm }
            }
            if meta.refinerStart == nil {
                if let rs = v2["refinerStart"] as? Double { meta.refinerStart = rs }
                else if let rs = v2["refinerStart"] as? Float { meta.refinerStart = Double(rs) }
            }

            // v2 loras with "file", "weight", "mode" keys
            if meta.loras.isEmpty, let v2Loras = v2["loras"] as? [[String: Any]] {
                for loraDict in v2Loras {
                    let file = loraDict["file"] as? String ?? ""
                    let weight = loraDict["weight"] as? Double ?? 1.0
                    let mode = loraDict["mode"] as? String ?? "all"
                    if !file.isEmpty {
                        meta.loras.append(PNGMetadataLoRA(file: file, weight: weight, mode: mode))
                    }
                }
            }

            // Fallback/enrichment for PNGs written by TS before this session's
            // schema change, when the short-key layer didn't carry these groups
            // at all and everything lived in v2's camelCase keys only.
            if meta.maskBlur == nil { meta.maskBlur = v2["maskBlur"] as? Double }
            if meta.maskBlurOutset == nil { meta.maskBlurOutset = v2["maskBlurOutset"] as? Int }
            if meta.preserveOriginalAfterInpaint == nil {
                meta.preserveOriginalAfterInpaint = v2["preserveOriginalAfterInpaint"] as? Bool
            }
            if meta.hiresFix == nil, let hf = v2["hiresFix"] as? Bool, hf {
                meta.hiresFix = true
                meta.hiresFixWidth = v2["hiresFixWidth"] as? Int
                meta.hiresFixHeight = v2["hiresFixHeight"] as? Int
                meta.hiresFixStrength = v2["hiresFixStrength"] as? Double
            }
            if meta.tiledDecoding == nil, let td = v2["tiledDecoding"] as? Bool, td {
                meta.tiledDecoding = true
                meta.decodingTileWidth = v2["decodingTileWidth"] as? Int
                meta.decodingTileHeight = v2["decodingTileHeight"] as? Int
                meta.decodingTileOverlap = v2["decodingTileOverlap"] as? Int
            }
            if meta.tiledDiffusion == nil, let td = v2["tiledDiffusion"] as? Bool, td {
                meta.tiledDiffusion = true
                meta.diffusionTileWidth = v2["diffusionTileWidth"] as? Int
                meta.diffusionTileHeight = v2["diffusionTileHeight"] as? Int
                meta.diffusionTileOverlap = v2["diffusionTileOverlap"] as? Int
            }
            if meta.originalImageWidth == nil { meta.originalImageWidth = v2["originalImageWidth"] as? Int }
            if meta.originalImageHeight == nil { meta.originalImageHeight = v2["originalImageHeight"] as? Int }
            if meta.targetImageWidth == nil { meta.targetImageWidth = v2["targetImageWidth"] as? Int }
            if meta.targetImageHeight == nil { meta.targetImageHeight = v2["targetImageHeight"] as? Int }
            if meta.negativeOriginalImageWidth == nil {
                meta.negativeOriginalImageWidth = v2["negativeOriginalImageWidth"] as? Int
            }
            if meta.negativeOriginalImageHeight == nil {
                meta.negativeOriginalImageHeight = v2["negativeOriginalImageHeight"] as? Int
            }
            if meta.negativePrompt == nil { meta.negativePrompt = v2["negativePrompt"] as? String }

            // v2 is Draw Things' own `JSGenerationConfiguration` verbatim — the same object
            // its "Copy configuration" clipboard carries — so it is the authoritative source
            // for anything the short-key layer never had a key for. `cfgZeroStar` and
            // `resolutionDependentShift` in particular were only ever read out of TanqueStudio's
            // own `tanque` extension object, which meant a genuine DT PNG dropped both.
            if meta.numFrames == nil { meta.numFrames = (v2["numFrames"] as? NSNumber)?.intValue }
            if meta.fps == nil { meta.fps = (v2["fps"] as? NSNumber)?.intValue }
            if meta.steps == nil { meta.steps = (v2["steps"] as? NSNumber)?.intValue }
            if meta.width == nil { meta.width = (v2["width"] as? NSNumber)?.intValue }
            if meta.height == nil { meta.height = (v2["height"] as? NSNumber)?.intValue }
            if meta.seed == nil { meta.seed = (v2["seed"] as? NSNumber)?.intValue }
            if meta.strength == nil { meta.strength = (v2["strength"] as? NSNumber)?.doubleValue }
            if meta.stochasticSamplingGamma == nil {
                meta.stochasticSamplingGamma = (v2["stochasticSamplingGamma"] as? NSNumber)?.doubleValue
            }
            if meta.cfgZeroStar == nil { meta.cfgZeroStar = v2["cfgZeroStar"] as? Bool }
            if meta.resolutionDependentShift == nil {
                meta.resolutionDependentShift = v2["resolutionDependentShift"] as? Bool
            }
            // …and for the settings Generate doesn't model. `tanque.extras` wins where both
            // carry a key.
            for (key, value) in DTConfigExtras.extras(fromDTDictionary: v2) where meta.extras[key] == nil {
                meta.extras[key] = value
            }
        }

        if meta.hasPrompt || meta.hasConfig {
            return meta
        }
        return nil
    }

    /// Parses XMP XML to extract Draw Things generation parameters from exif:UserComment.
    /// The JSON is nested inside: <exif:UserComment><rdf:Alt><rdf:li xml:lang="x-default">JSON</rdf:li></rdf:Alt></exif:UserComment>
    private static func parseDrawThingsFromXMP(_ xmp: String) -> PNGMetadata {
        // Find the JSON inside UserComment — it's within an rdf:li tag
        // Look for JSON starting with { after "x-default">"
        if xmp.contains("exif:UserComment") {
            // Extract content between the innermost rdf:li tags within exif:UserComment
            if let ucStart = xmp.range(of: "<exif:UserComment>"),
               let ucEnd = xmp.range(of: "</exif:UserComment>") {
                let ucContent = String(xmp[ucStart.upperBound..<ucEnd.lowerBound])
                // Find JSON within rdf:li: look for { ... }
                if let jsonStart = ucContent.firstIndex(of: "{"),
                   let jsonEnd = ucContent.lastIndex(of: "}") {
                    let jsonString = String(ucContent[jsonStart...jsonEnd])
                    if let meta = parseDrawThingsJSON(jsonString) {
                        return meta
                    }
                }
            }
        }

        // Fallback: try dc:description for A1111-style text
        var meta = PNGMetadata(format: .drawThings)
        meta.rawText = xmp
        if let descStart = xmp.range(of: "<dc:description>"),
           let descEnd = xmp.range(of: "</dc:description>") {
            let desc = String(xmp[descStart.upperBound..<descEnd.lowerBound])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let cleaned = desc.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                .replacingOccurrences(of: "&#xA;", with: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty {
                // This looks like A1111 format: prompt\nSteps: X, Sampler: Y, ...
                meta = parseA1111(cleaned)
                meta.format = .drawThings
            }
        }
        return meta
    }

    // MARK: - ComfyUI Parser

    /// Parses ComfyUI "prompt" JSON to extract generation parameters.
    /// ComfyUI stores a node graph — we look for CLIPTextEncode (prompts) and KSampler (config).
    private static func parseComfyUI(promptJSON: String, workflowJSON: String?) -> PNGMetadata {
        var meta = PNGMetadata(format: .comfyUI)

        guard let data = promptJSON.data(using: .utf8),
              let nodes = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return meta
        }

        var positivePrompts: [String] = []
        var negativePrompts: [String] = []
        var samplerNode: [String: Any]?

        for (_, nodeValue) in nodes {
            guard let node = nodeValue as? [String: Any],
                  let classType = node["class_type"] as? String,
                  let inputs = node["inputs"] as? [String: Any] else {
                continue
            }

            switch classType {
            case "CLIPTextEncode":
                if let text = inputs["text"] as? String, !text.isEmpty {
                    // Heuristic: check if this feeds into a negative conditioning input
                    positivePrompts.append(text)
                }

            case "KSampler", "KSamplerAdvanced":
                samplerNode = inputs

            default:
                break
            }
        }

        // For ComfyUI, the first CLIPTextEncode is typically positive, second is negative
        if positivePrompts.count >= 1 {
            meta.prompt = positivePrompts[0]
        }
        if positivePrompts.count >= 2 {
            meta.negativePrompt = positivePrompts[1]
        }

        // Extract sampler config
        if let sampler = samplerNode {
            if let steps = sampler["steps"] as? Int { meta.steps = steps }
            else if let steps = sampler["steps"] as? Double { meta.steps = Int(steps) }

            if let cfg = sampler["cfg"] as? Double { meta.guidanceScale = cfg }

            if let seed = sampler["seed"] as? Int { meta.seed = seed }
            else if let seed = sampler["seed"] as? Double { meta.seed = Int(seed) }

            if let name = sampler["sampler_name"] as? String { meta.sampler = name }
            if let denoise = sampler["denoise"] as? Double { meta.strength = denoise }
        }

        return meta
    }
}

// MARK: - Bulk (index) entry point

nonisolated extension PNGMetadataParser {
    /// Parses metadata from already-extracted PNG text chunks, with no file access.
    ///
    /// For the Library index, which reads tens of thousands of files and can't afford
    /// `parse(url:)`: that path loads the whole file, copies it into a byte array,
    /// asks ImageIO for every property and (in Debug) writes a diagnostics log on
    /// every call. `LibraryPNGReader` reads only the chunks before the image data.
    ///
    /// Draw Things' XMP carries its JSON XML-escaped (`{&quot;c&quot;:…`) inside
    /// `exif:UserComment`, which the iTXt fallback in `parse(data:url:)` never
    /// unescapes. That path normally isn't reached because ImageIO hands back the
    /// unescaped string first; here there is no ImageIO, so unescape it ourselves.
    static func parse(textChunks chunks: [String: String]) -> PNGMetadata? {
        if let parameters = chunks["parameters"] {
            var meta = parseA1111(parameters)
            meta.rawText = parameters
            return meta
        }
        if let promptJSON = chunks["prompt"] {
            var meta = parseComfyUI(promptJSON: promptJSON, workflowJSON: chunks["workflow"])
            meta.rawText = promptJSON
            return meta
        }
        if let xmp = chunks["XML:com.adobe.xmp"] {
            if let start = xmp.range(of: "<exif:UserComment>"),
               let end = xmp.range(of: "</exif:UserComment>", range: start.upperBound..<xmp.endIndex) {
                let inner = unescapeXML(String(xmp[start.upperBound..<end.lowerBound]))
                if let open = inner.firstIndex(of: "{"), let close = inner.lastIndex(of: "}"), open < close,
                   var meta = parseDrawThingsJSON(String(inner[open...close])) {
                    enrichFromDTSMetadata(&meta, chunks: chunks)
                    return meta
                }
            }
            var meta = parseDrawThingsFromXMP(xmp)
            if meta.hasPrompt || meta.hasConfig {
                enrichFromDTSMetadata(&meta, chunks: chunks)
                return meta
            }
        }
        if chunks["dts_metadata"] != nil {
            var meta = PNGMetadata(format: .drawThings)
            enrichFromDTSMetadata(&meta, chunks: chunks)
            if meta.prompt != nil || meta.model != nil { return meta }
        }
        return nil
    }

    static func unescapeXML(_ s: String) -> String {
        guard s.contains("&") else { return s }
        return s.replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&#xA;", with: "\n")
            .replacingOccurrences(of: "&#10;", with: "\n")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}
