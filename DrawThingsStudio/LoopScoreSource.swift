//
//  LoopScoreSource.swift
//  TanqueStudio
//
//  A TanqueLoops loop as a movie soundtrack: the "Loop" source of Score this
//  clip (Docs/yue2-score-clip-spec.md, phase 0).
//
//  Loops arrive as `<name>.tanque.json` files shared from the TanqueLoops app.
//  This file owns three things and nothing else:
//    • the loop library: import into Application Support/TanqueStudio/Loops/,
//      and listing what is there;
//    • render-and-repeat: one pass of the loop, overlap-added to any length;
//    • the record that goes in the movie's metadata, which carries the loop's
//      own JSON so a soundtrack can always be re-rendered from the movie alone.
//
//  The sheet, the Draw Things audio mix and the export are phase 1, and
//  nothing calls this yet.
//

import Foundation
import TanqueLoopsCore
import os

enum LoopScoreError: LocalizedError, Equatable {
    /// The file could not be read at all.
    case unreadable(String)
    /// The file is not JSON, so it can't be a loop.
    case notALoop(String)
    /// The file parsed, but every pattern it would play is empty. The core's
    /// lenient import turns *any* JSON object into a loop (`{}` becomes a blank
    /// "imported loop"), so without this check a stray file would quietly
    /// become a silent soundtrack.
    case silent(String)

    var errorDescription: String? {
        switch self {
        case .unreadable(let name): "Couldn't read “\(name)”."
        case .notALoop(let name):   "“\(name)” isn’t a TanqueLoops loop."
        case .silent(let name):     "“\(name)” has no notes in it, so it would play silence."
        }
    }
}

struct LoopScoreSource {

    /// Draw Things' clip audio and YuE2's FLAC are both 48 kHz, so loops are
    /// rendered there too and never need converting before a mix.
    static let sampleRate = 48_000.0
    static let fileSuffix = ".tanque.json"
    /// The renderer's own decay tail after the last note of a pass.
    static let tailSeconds = 0.6

    private static let logger = Logger(subsystem: "tanque.org.TanqueStudio", category: "LoopScore")

    // MARK: — Library

    let folder: URL

    static var defaultFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("TanqueStudio/Loops", isDirectory: true)
    }

    init(folder: URL = LoopScoreSource.defaultFolder) {
        self.folder = folder
    }

    struct Item: Identifiable, Equatable {
        let url: URL
        let document: LoopDocument
        var id: URL { url }
    }

    struct Listing: Equatable {
        var items: [Item] = []
        /// Files in the folder that would not load, by name. A loop that
        /// vanishes from the menu without a word is worse than one listed as
        /// broken, so callers should show these.
        var refused: [String] = []
    }

    /// Every loop in the library, sorted by the loop's own name.
    func list() -> Listing {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        var listing = Listing()
        for url in urls where url.lastPathComponent.hasSuffix(".json") {
            do {
                let data = try Data(contentsOf: url)
                listing.items.append(Item(url: url, document: try Self.parse(data, name: url.lastPathComponent)))
            } catch {
                Self.logger.warning("loop \(url.lastPathComponent, privacy: .public) refused: \(error.localizedDescription, privacy: .public)")
                listing.refused.append(url.lastPathComponent)
            }
        }
        listing.items.sort {
            $0.document.name.localizedStandardCompare($1.document.name) == .orderedAscending
        }
        listing.refused.sort()
        return listing
    }

    /// Validates `url` as a loop and copies it into the library.
    ///
    /// The file is copied byte for byte rather than re-encoded, so a loop from a
    /// newer TanqueLoops keeps fields this version doesn't know about. Importing
    /// the same file twice returns the copy already there; a different file with
    /// the same name gets a numbered name rather than overwriting it.
    @discardableResult
    func importLoop(from url: URL) throws -> Item {
        let name = url.lastPathComponent
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let data: Data
        do { data = try Data(contentsOf: url) } catch { throw LoopScoreError.unreadable(name) }
        let document = try Self.parse(data, name: name)

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = name.hasSuffix(Self.fileSuffix)
            ? String(name.dropLast(Self.fileSuffix.count))
            : (name as NSString).deletingPathExtension
        var destination = folder.appendingPathComponent(base + Self.fileSuffix)
        var n = 2
        while FileManager.default.fileExists(atPath: destination.path) {
            if (try? Data(contentsOf: destination)) == data {
                return Item(url: destination, document: document)
            }
            destination = folder.appendingPathComponent("\(base) \(n)" + Self.fileSuffix)
            n += 1
        }
        try data.write(to: destination, options: .atomic)
        return Item(url: destination, document: document)
    }

    /// The core's lenient import plus the silence check (see `LoopScoreError.silent`).
    static func parse(_ data: Data, name: String) throws -> LoopDocument {
        let document: LoopDocument
        do { document = try LoopDocument.importing(data) } catch { throw LoopScoreError.notALoop(name) }
        let hasNotes = document.chain.contains { id in
            document.patterns[id]?.rows.contains { $0.contains { $0 > 0 } } ?? false
        }
        guard hasNotes else { throw LoopScoreError.silent(name) }
        return document
    }

    // MARK: — Timing

    /// One bar is 16 sixteenth-note steps.
    static func barSeconds(bpm: Int) -> Double {
        16 * 60.0 / Double(bpm) / 4
    }

    /// One pass of `source`: its bars, without the renderer's decay tail.
    static func passSeconds(document: LoopDocument, source: ExportSource) -> Double {
        Double(LoopRenderer.sequence(for: source, in: document).count) * barSeconds(bpm: document.bpm)
    }

    /// How many passes a clip of `duration` plays, for labels like "×3.2".
    static func repeats(document: LoopDocument, source: ExportSource, duration: Double) -> Double {
        let pass = passSeconds(document: document, source: source)
        return pass > 0 ? duration / pass : 0
    }

    // MARK: — Render and repeat

    /// Mono samples at `sampleRate`, exactly `duration` long.
    ///
    /// One pass is rendered once, unnormalized, and added into the output at
    /// every multiple of the pass length (overlap-add), so each pass's 0.6 s tail
    /// rings on into the next instead of being cut off at the seam.
    ///
    /// - Parameters:
    ///   - startBar: where the excerpt begins, in whole bars from the loop's own
    ///     start. From bar 1 on, the previous pass's tail is already sounding,
    ///     exactly as it would in a longer piece.
    ///   - fadeOut: seconds of linear fade at the end. No fade-in: a loop starts
    ///     on its own downbeat.
    ///   - normalize: peak to the core's −1 dB, done once, *after* repeating,
    ///     because overlapping tails can push the peak above a single pass's.
    static func render(document: LoopDocument,
                       source: ExportSource,
                       duration: Double,
                       startBar: Int = 0,
                       fadeOut: Double = 0.5,
                       normalize: Bool = true,
                       sampleRate: Double = LoopScoreSource.sampleRate) -> [Float] {
        let total = max(0, Int((duration * sampleRate).rounded()))
        var out = [Float](repeating: 0, count: total)
        let passSeconds = passSeconds(document: document, source: source)
        guard total > 0, passSeconds > 0 else { return out }

        let pass = LoopRenderer.renderMono(document: document, source: source,
                                           normalize: false, sampleRate: sampleRate)
        let startSample = Int((Double(max(0, startBar)) * barSeconds(bpm: document.bpm) * sampleRate).rounded())

        // Each offset is rounded from its own exact time, so a pass length that
        // isn't a whole number of samples (112 bpm at 48 kHz is 102,857.14 a bar)
        // never accumulates drift: every seam is within one sample of true.
        var index = 0
        while true {
            let offset = Int((Double(index) * passSeconds * sampleRate).rounded()) - startSample
            if offset >= total { break }
            let lo = max(0, -offset)
            let hi = min(pass.count, total - offset)
            if lo < hi {
                for i in lo..<hi { out[offset + i] += pass[i] }
            }
            index += 1
        }

        if normalize {
            let peak = out.reduce(Float(0)) { max($0, abs($1)) }
            if peak > 1e-6 {
                let scale = LoopRenderer.normalizeTarget / peak
                for i in out.indices { out[i] *= scale }
            }
        }

        let fadeSamples = min(total, Int((max(0, fadeOut) * sampleRate).rounded()))
        if fadeSamples > 0 {
            for k in 0..<fadeSamples {
                out[total - fadeSamples + k] *= Float(fadeSamples - 1 - k) / Float(fadeSamples)
            }
        }
        return out
    }

    /// `render(…)` as a stereo track the exporter can mux: the mono mixdown on
    /// both channels, as TanqueLoops' own WAV export does.
    static func track(document: LoopDocument,
                      source: ExportSource,
                      duration: Double,
                      startBar: Int = 0,
                      fadeOut: Double = 0.5) -> VideoAssembler.Audio {
        let mono = render(document: document, source: source, duration: duration,
                          startBar: startBar, fadeOut: fadeOut)
        return VideoAssembler.Audio(wav: WavEncoder.encode(mono: mono, sampleRate: Int(sampleRate)),
                                    channels: 2,
                                    sampleRate: sampleRate)
    }

    // MARK: — Metadata record

    /// What a scored movie records about its loop. `loop` is the whole loop
    /// document, a few kilobytes, so the movie alone is enough to re-render its
    /// soundtrack exactly.
    struct Record: Codable, Equatable {
        var source = "tanqueloops"
        var name: String
        var bpm: Int
        var kit: String
        /// "chain", or "pattern A"…"pattern D".
        var part: String
        var startBar: Int
        var loop: LoopDocument

        init(document: LoopDocument, source: ExportSource, startBar: Int) {
            name = document.name
            bpm = document.bpm
            kit = document.kit
            part = Self.label(source)
            self.startBar = startBar
            loop = document
        }

        static func label(_ source: ExportSource) -> String {
            switch source {
            case .chain: "chain"
            case .pattern(let id): "pattern \(id.rawValue)"
            }
        }

        var exportSource: ExportSource? {
            if part == "chain" { return .chain }
            guard part.hasPrefix("pattern "),
                  let id = PatternID(rawValue: String(part.dropFirst("pattern ".count))) else { return nil }
            return .pattern(id)
        }

        func json() throws -> String {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            return String(decoding: try encoder.encode(self), as: UTF8.self)
        }

        static func from(json: String) -> Record? {
            try? JSONDecoder().decode(Record.self, from: Data(json.utf8))
        }
    }
}
