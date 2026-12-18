//
//  DTFullSizeImageExport.swift
//  TanqueStudio
//
//  Full-size PNG export from a Draw Things project.
//
//  The Project Browser's JPEG exports write the preview Draw Things stores for its
//  own browser, byte for byte. That preview is often smaller than the image — a
//  4096×2304 render keeps a 1024×576 JPEG — so the PNG option reads the image's own
//  tensor instead (`DTProjectDatabase.fetchFullSizeImageTensor`) and decodes it with
//  the DT gRPC client's `ImageHelpers.dtTensorToImage` (MIT): decompression, then
//  Draw Things' -1…1 range to sRGB 0…255. Measured against DT's preview, the result
//  is the same picture to within ~1/255 on average.
//
//  The project is only read, never written.
//

import AppKit
import DrawThingsClient

/// How the Project Browser writes images. Persisted; the export panels show it.
nonisolated enum DTImageExportFormat: String, CaseIterable, Identifiable, Sendable {
    /// Draw Things' stored preview, copied byte for byte. Fast, sometimes downscaled.
    case jpeg
    /// The full-resolution image decoded from the project, with generation metadata.
    case png

    static let storageKey = "dtBrowserExportImageFormat"

    var id: String { rawValue }

    var fileExtension: String { self == .png ? "png" : "jpg" }

    var title: String {
        switch self {
        case .jpeg: return "JPEG — stored preview"
        case .png:  return "PNG — full size"
        }
    }

    var detail: String {
        switch self {
        case .jpeg: return "The preview Draw Things keeps for its browser. Fast, but often smaller than the image."
        case .png:  return "The full-resolution image, read from the project, with its generation settings embedded."
        }
    }

    /// The saved choice, read outside SwiftUI (the export runs off the main actor).
    nonisolated static var saved: DTImageExportFormat {
        UserDefaults.standard.string(forKey: storageKey).flatMap(Self.init(rawValue:)) ?? .jpeg
    }
}

nonisolated enum DTFullSizeImage {

    /// What ended up in the file.
    enum Outcome: Sendable, Equatable {
        /// The image itself, at full resolution.
        case fullSize
        /// No usable tensor; Draw Things' stored preview was written instead.
        case preview
        /// Nothing could be read or written.
        case failed
    }

    /// The full-resolution image behind `entry`, or nil when the project holds none.
    static func image(for entry: DTGenerationEntry, in db: DTProjectDatabase) -> NSImage? {
        guard let tensor = db.fetchFullSizeImageTensor(lineage: entry.lineage,
                                                       logicalTime: entry.logicalTime,
                                                       legacyTensorId: entry.tensorId) else { return nil }
        return try? ImageHelpers.dtTensorToImage(tensor)
    }

    /// Writes `entry` as a PNG at `url`, with Draw Things-compatible metadata.
    ///
    /// Falls back to the stored preview when the project has no usable tensor for
    /// this generation, and says so in the outcome so the caller can report it —
    /// a smaller image is better than a missing one, but it should not pass silently
    /// as "full size".
    static func writePNG(_ entry: DTGenerationEntry, from db: DTProjectDatabase, to url: URL) -> Outcome {
        let outcome: Outcome
        let image: NSImage
        if let full = Self.image(for: entry, in: db) {
            image = full
            outcome = .fullSize
        } else if let data = db.fetchThumbnailJPEGData(previewId: entry.previewId),
                  let preview = NSImage(data: data) {
            image = preview
            outcome = .preview
        } else {
            return .failed
        }
        do {
            try ImageStorageManager.writePNG(image, to: url,
                                             config: generationConfig(for: entry),
                                             prompt: entry.prompt)
            return outcome
        } catch {
            return .failed
        }
    }

    /// The generation settings as a config, for the PNG's embedded metadata.
    ///
    /// The same fields "Send to Generate" carries across. Defaults fill whatever the
    /// project does not record, exactly as they would for a fresh Generate config.
    static func generationConfig(for entry: DTGenerationEntry) -> DrawThingsGenerationConfig {
        var config = DrawThingsGenerationConfig()
        if entry.width > 0  { config.width = entry.width }
        if entry.height > 0 { config.height = entry.height }
        if entry.steps > 0  { config.steps = entry.steps }
        config.guidanceScale = Double(entry.guidanceScale)
        config.seed = Int(entry.seed)
        if !entry.sampler.isEmpty  { config.sampler = entry.sampler }
        if !entry.seedMode.isEmpty { config.seedMode = entry.seedMode }
        config.model = entry.model
        config.negativePrompt = entry.negativePrompt
        config.strength = Double(entry.strength)
        config.shift = Double(entry.shift)
        config.resolutionDependentShift = entry.resolutionDependentShift
        config.stochasticSamplingGamma = Double(entry.stochasticSamplingGamma)
        config.loras = entry.loras.map {
            DrawThingsGenerationConfig.LoRAConfig(file: $0.file, weight: Double($0.weight), mode: "all")
        }
        return config
    }
}
