import Foundation
import ImageIO

// Everything in this file runs during a Library scan, off the main thread, so none of it
// takes the project's default MainActor isolation. When it did, `LibraryScanner` read
// every file on the main thread and adding a large folder froze the app (2026-12-20).

// MARK: - What the index stores per image

/// One image as the Library index sees it. Everything here comes from the file's own
/// metadata (or its Google Takeout sidecar) — no AI, no tags.
nonisolated struct LibraryRecord: Equatable {
    nonisolated enum MetaSource: Int { case none = 0, png = 1, takeoutSidecar = 2 }

    var relativePath: String
    var fileSize: Int64
    var modified: Double            // file mtime, seconds since 1970
    var taken: Double               // best known creation date (sidecar's photoTakenTime, else mtime)
    var width: Int?
    var height: Int?
    var prompt: String?
    var negativePrompt: String?
    var model: String?
    var sampler: String?
    var steps: Int?
    var seed: Int?
    var guidance: Double?
    var loras: [String] = []
    var source: MetaSource = .none
    /// What two images must share, beyond prompt, seed, model and size, to count as
    /// copies of each other (see `CopySignature`). nil = never a copy.
    var copyCore: String?
    /// A Takeout sidecar's whole parameter string: two sidecars must match on all of it.
    var copyParams: String?
    /// Used ControlNet, a refiner or an upscaler: settings a DT PNG and a Takeout
    /// sidecar can't be compared on, so only an identical sidecar counts as a copy.
    var copyExtras = false
}

/// The settings that decide whether two images with the same prompt, seed, model and
/// size are really the same picture. Measured on 31k Takeout sidecars (2026-12-11):
/// 10% of same-prompt/seed/model/size groups were re-renders with a different
/// strength, ControlNet, refiner, upscaler, LoRA weight or step count.
nonisolated enum CopySignature {
    static func core(_ m: PNGMetadata) -> String? {
        guard m.seed != nil else { return nil }
        func f(_ v: Double?, _ absent: Double) -> String { String(format: "%.2f", v ?? absent) }
        let loras = m.loras.filter { !$0.file.isEmpty }.map { "\($0.file):\(f($0.weight, 1))" }.sorted()
        return [m.steps.map(String.init) ?? "", (m.sampler ?? "").lowercased(), f(m.guidanceScale, 0),
                f(m.strength, 1), f(m.shift, 1), loras.joined(separator: ";"), m.refinerModel ?? ""]
            .joined(separator: "|")
    }

    /// The parameter part of a DT copied-parameters string (from `Steps:` on).
    static func sidecarParams(_ description: String?) -> String? {
        guard let d = description, let r = d.ranges(of: #/Steps: \d+, /#).last else { return nil }
        return String(d[r.lowerBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func sidecarHasExtras(_ params: String) -> Bool {
        params.contains("Control") || params.contains("Refiner") || params.contains("Upscaler")
    }

    /// A DT PNG's raw metadata naming a ControlNet or an upscaler.
    static func pngHasExtras(_ chunks: [String: String]) -> Bool {
        chunks.values.contains { v in
            v.contains(#/"controls"\s*:\s*\[\s*\{/#) || v.contains(#/"upscaler"\s*:\s*"[^"]/#)
                || v.contains(#/&quot;controls&quot;\s*:\s*\[\s*\{/#) || v.contains(#/&quot;upscaler&quot;\s*:\s*&quot;[^&]/#)
        }
    }
}

// MARK: - Fast PNG text-chunk reader

/// Reads a PNG's text chunks without loading the image data.
///
/// Draw Things writes its iTXt XMP chunk before IDAT, so the reader stops at the first
/// IDAT and seeks past nothing it doesn't need. A 12 MB render costs a few KB of I/O,
/// which is what makes indexing 100,000 files on a USB drive practical.
nonisolated enum LibraryPNGReader {
    nonisolated struct Result {
        var chunks: [String: String] = [:]
        var width: Int?
        var height: Int?
    }

    static let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    /// Largest text chunk we'll read. Real DT XMP is a few KB; this guards against a
    /// corrupt length field asking for gigabytes.
    static let maxChunk = 4 << 20

    static func read(url: URL) -> Result? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        guard let sig = try? fh.read(upToCount: 8), Array(sig) == signature else { return nil }
        var result = Result()
        var offset: UInt64 = 8
        while true {
            guard let head = try? fh.read(upToCount: 8), head.count == 8 else { break }
            let b = [UInt8](head)
            let length = Int(b[0]) << 24 | Int(b[1]) << 16 | Int(b[2]) << 8 | Int(b[3])
            let type = String(bytes: b[4..<8], encoding: .ascii) ?? ""
            offset += 8
            if type == "IDAT" || type == "IEND" { break }
            if type == "IHDR" || type == "tEXt" || type == "iTXt" {
                guard length <= maxChunk, let body = try? fh.read(upToCount: length), body.count == length else { break }
                let bytes = [UInt8](body)
                if type == "IHDR", bytes.count >= 8 {
                    result.width = Int(bytes[0]) << 24 | Int(bytes[1]) << 16 | Int(bytes[2]) << 8 | Int(bytes[3])
                    result.height = Int(bytes[4]) << 24 | Int(bytes[5]) << 16 | Int(bytes[6]) << 8 | Int(bytes[7])
                } else if let (key, value) = decodeText(type: type, bytes) {
                    result.chunks[key] = value
                }
                offset += UInt64(length) + 4
            } else {
                offset += UInt64(length) + 4
            }
            do { try fh.seek(toOffset: offset) } catch { break }
        }
        return result
    }

    /// tEXt is `key\0latin1`; iTXt is `key\0 flag method lang\0 translated\0 utf8`.
    /// Compressed iTXt (flag 1) is skipped: Draw Things never writes it.
    static func decodeText(type: String, _ bytes: [UInt8]) -> (String, String)? {
        guard let nul = bytes.firstIndex(of: 0), nul > 0 else { return nil }
        if type == "tEXt" {
            guard let key = String(bytes: bytes[0..<nul], encoding: .isoLatin1),
                  let value = String(bytes: bytes[(nul + 1)...], encoding: .isoLatin1) else { return nil }
            return (key, value)
        }
        guard let key = String(bytes: bytes[0..<nul], encoding: .utf8), nul + 2 < bytes.count,
              bytes[nul + 1] == 0 else { return nil }
        var i = nul + 3
        guard let langEnd = bytes[i...].firstIndex(of: 0) else { return nil }
        i = langEnd + 1
        guard i <= bytes.count, let transEnd = bytes[i...].firstIndex(of: 0) else { return nil }
        i = transEnd + 1
        let value = String(decoding: bytes[i...], as: UTF8.self)
        return (key, value)
    }
}

// MARK: - Google Takeout sidecars

/// Google Takeout re-encodes the images (no DT metadata survives) but writes a `.json`
/// sidecar beside each one whose `description` is Draw Things' copied parameter string:
/// `<prompt>Steps: 4, Sampler: Euler A Trailing, Guidance Scale: 1.0, Seed: 3623645019, …`.
/// 98% of the 126,000 Takeout images on the T9 have one (measured 2026-12-10).
nonisolated enum TakeoutSidecar {
    nonisolated struct Info: Equatable {
        var meta: PNGMetadata?
        var taken: Double?
        static func == (a: Info, b: Info) -> Bool { a.taken == b.taken && a.meta?.prompt == b.meta?.prompt }
    }

    /// Splits `name(3).png` into ("name", "3"). Google truncates the image and sidecar
    /// names to different lengths (`…_shimmerin(1).json` belongs to
    /// `…_shimmering(1).png`), and the `(n)` counter is the only shared part that
    /// survives intact, so pairing compares the counter exactly and the stems by prefix.
    static func stemAndCounter(_ filename: String) -> (stem: String, counter: String?) {
        var base = (filename as NSString).deletingPathExtension
        var counter: String?
        if base.hasSuffix(")"), let open = base.lastIndex(of: "(") {
            let digits = base[base.index(after: open)..<base.index(before: base.endIndex)]
            if !digits.isEmpty, digits.allSatisfy(\.isNumber) {
                counter = String(digits)
                base = String(base[..<open])
            }
        }
        while base.hasSuffix("_") { base.removeLast() }
        return (base, counter)
    }

    /// Picks the sidecar for `imageName` from the `.json` names in the same folder.
    static func match(imageName: String, among jsonNames: [String]) -> String? {
        Index(jsonNames).match(imageName: imageName)
    }

    /// Sidecar names indexed once per folder. A Takeout album can hold thousands of
    /// images with a sidecar each (plus those in sibling parts), so comparing every
    /// image with every name made a large album quadratic: 15 files/s on the T9.
    nonisolated struct Index {
        private var direct: [String: String] = [:]          // "photo.png" → "photo.png.json"
        private var byCounter: [String: Group] = [:]         // "" when there is no (n)

        private struct Group {
            var exact: [String: String] = [:]                // stem → name
            var sorted: [(bytes: [UInt8], stem: String, name: String)] = []
        }

        init(_ jsonNames: [String]) {
            for json in jsonNames.sorted() {
                // Every dotted prefix, so `photo.png.supplemental-metadata.json` answers "photo.png".
                var i = json.startIndex
                while let dot = json[i...].firstIndex(of: ".") {
                    let key = String(json[..<dot])
                    if !key.isEmpty, direct[key] == nil { direct[key] = json }
                    i = json.index(after: dot)
                }
                let side = TakeoutSidecar.stemAndCounter(json)
                guard !side.stem.isEmpty else { continue }
                let c = side.counter ?? ""
                if byCounter[c]?.exact[side.stem] == nil { byCounter[c, default: Group()].exact[side.stem] = json }
                byCounter[c, default: Group()].sorted.append((Array(side.stem.utf8), side.stem, json))
            }
            for k in byCounter.keys { byCounter[k]!.sorted.sort { $0.bytes.lexicographicallyPrecedes($1.bytes) } }
        }

        func match(imageName: String) -> String? {
            if let d = direct[imageName] { return d }
            let image = TakeoutSidecar.stemAndCounter(imageName)
            guard !image.stem.isEmpty, let g = byCounter[image.counter ?? ""] else { return nil }
            // Best overlap is the whole image stem: an equal stem, or a longer sidecar stem.
            if let e = g.exact[image.stem] { return e }
            let key = Array(image.stem.utf8)
            var lo = 0, hi = g.sorted.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if g.sorted[mid].bytes.lexicographicallyPrecedes(key) { lo = mid + 1 } else { hi = mid }
            }
            if lo < g.sorted.count, g.sorted[lo].bytes.starts(with: key), g.sorted[lo].stem.hasPrefix(image.stem) {
                return g.sorted[lo].name
            }
            // Otherwise the longest sidecar stem that the image stem starts with.
            var end = image.stem.endIndex
            while end > image.stem.startIndex {
                end = image.stem.index(before: end)
                if end > image.stem.startIndex, let hit = g.exact[String(image.stem[..<end])] { return hit }
            }
            return nil
        }
    }

    /// Folders that may hold `dir`'s sidecars. Google splits a large export into
    /// `Takeout`, `Takeout 2` … `Takeout 11`, and an image's `.json` often lands in a
    /// different part from the image (measured on the T9: album `adorb` has its image
    /// in Takeout 10 and its sidecars in Takeouts 9 and 11). So after the image's own
    /// folder, look at the same album path inside every sibling part. Those siblings
    /// are only readable when the indexed folder is their parent (`GoogleTakeoutKS`).
    typealias Lister = (String) -> [String]
    static let liveLister: Lister = { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }

    static func candidateDirectories(for dir: URL, list: Lister = liveLister) -> [URL] {
        var out = [dir]
        let parts = dir.standardizedFileURL.pathComponents
        guard let i = parts.lastIndex(where: isPartName), i > 0 else { return out }
        let parent = NSString.path(withComponents: Array(parts[..<i]))
        let tail = Array(parts[(i + 1)...])
        let siblings = list(parent)
            .filter { isPartName($0) && $0 != parts[i] }.sorted()
        for sib in siblings {
            out.append(URL(fileURLWithPath: NSString.path(withComponents: [parent, sib] + tail), isDirectory: true))
        }
        return out
    }

    static func isPartName(_ name: String) -> Bool {
        name == "Takeout" || name.wholeMatch(of: #/Takeout \d+/#) != nil
    }

    /// Sidecar `.json` files that could belong to images in `dir`, as name → full path,
    /// the image's own folder winning over sibling parts when a name repeats.
    static func sidecarListing(for dir: URL, list: Lister = liveLister) -> [String: String] {
        var out: [String: String] = [:]
        for d in candidateDirectories(for: dir, list: list).reversed() {
            for name in list(d.path)
            where name.hasSuffix(".json") && !name.hasPrefix("._") {
                out[name] = d.appendingPathComponent(name).path
            }
        }
        return out
    }

    static func read(url: URL) -> Info? {
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var info = Info()
        if let desc = obj["description"] as? String, !desc.isEmpty { info.meta = parseDescription(desc) }
        if let taken = obj["photoTakenTime"] as? [String: Any],
           let ts = (taken["timestamp"] as? String).flatMap(Double.init) ?? (taken["timestamp"] as? Double) {
            info.taken = ts
        }
        return info
    }

    /// Parses DT's copied-parameters string. The prompt runs straight into `Steps:`
    /// with no separator, and the negative prompt (when present) is glued on with a
    /// bare `-` that can't be told apart from a hyphen in the prompt, so it stays part
    /// of the prompt text: searchable, but not split out.
    static func parseDescription(_ text: String) -> PNGMetadata {
        var meta = PNGMetadata(format: .drawThings)
        meta.rawText = text
        guard let stepsRange = text.ranges(of: #/Steps: \d+, /#).last else {
            meta.prompt = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return meta
        }
        meta.prompt = String(text[..<stepsRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        let params = String(text[stepsRange.lowerBound...])
        func field(_ name: String) -> String? {
            guard let r = params.range(of: name + ": ") else { return nil }
            let rest = params[r.upperBound...]
            let end = rest.range(of: ", ")?.lowerBound ?? rest.endIndex
            return String(rest[..<end]).trimmingCharacters(in: .whitespaces)
        }
        meta.steps = field("Steps").flatMap(Int.init)
        meta.sampler = field("Sampler")
        meta.guidanceScale = field("Guidance Scale").flatMap(Double.init)
        meta.seed = field("Seed").flatMap(Int.init)
        meta.model = field("Model")
        meta.strength = field("Strength").flatMap(Double.init)
        meta.seedMode = field("Seed Mode")
        meta.shift = field("Shift").flatMap(Double.init)
        if let size = field("Size") {
            let p = size.split(separator: "x").compactMap { Int($0) }
            if p.count == 2 { meta.width = p[0]; meta.height = p[1] }
        }
        // `LoRA Model: a.ckpt, LoRA Weight: 0.85` — possibly numbered for later slots.
        let files = params.matches(of: #/LoRA(?: \d+)? Model: ([^,]+)/#).map { String($0.1).trimmingCharacters(in: .whitespaces) }
        let weights = params.matches(of: #/LoRA(?: \d+)? Weight: ([\d.\-]+)/#).map { Double($0.1) ?? 1 }
        meta.loras = files.enumerated().map { i, f in PNGMetadataLoRA(file: f, weight: i < weights.count ? weights[i] : 1) }
        return meta
    }
}

// MARK: - Building a record

nonisolated enum LibraryRecordReader {
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "webp", "heic"]

    /// Reads one image. `sidecars` is `TakeoutSidecar.sidecarListing` for its folder
    /// (cached by the caller, so a folder of 5,000 images is listed once, not 5,000 times).
    static func read(fileURL: URL, relativePath: String, size: Int64, modified: Double,
                     sidecars: [String: String], index: TakeoutSidecar.Index? = nil) -> LibraryRecord {
        var rec = LibraryRecord(relativePath: relativePath, fileSize: size, modified: modified, taken: modified)
        var meta: PNGMetadata?
        if fileURL.pathExtension.lowercased() == "png", let png = LibraryPNGReader.read(url: fileURL) {
            rec.width = png.width; rec.height = png.height
            meta = PNGMetadataParser.parse(textChunks: png.chunks)
            if meta != nil { rec.source = .png; rec.copyExtras = CopySignature.pngHasExtras(png.chunks) }
        } else if let src = CGImageSourceCreateWithURL(fileURL as CFURL, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any] {
            rec.width = props[kCGImagePropertyPixelWidth as String] as? Int
            rec.height = props[kCGImagePropertyPixelHeight as String] as? Int
        }
        if meta == nil || !(meta?.hasPrompt ?? false),
           let side = (index ?? TakeoutSidecar.Index(Array(sidecars.keys))).match(imageName: fileURL.lastPathComponent),
           let path = sidecars[side], let info = TakeoutSidecar.read(url: URL(fileURLWithPath: path)) {
            if let m = info.meta {
                meta = m; rec.source = .takeoutSidecar
                rec.copyParams = CopySignature.sidecarParams(m.rawText)
                rec.copyExtras = rec.copyParams.map(CopySignature.sidecarHasExtras) ?? false
            }
            if let t = info.taken { rec.taken = t }
        }
        if let m = meta {
            rec.prompt = m.prompt?.nilIfEmpty
            rec.negativePrompt = m.negativePrompt?.nilIfEmpty
            rec.model = m.model?.nilIfEmpty
            rec.sampler = m.sampler?.nilIfEmpty
            rec.steps = m.steps
            rec.seed = m.seed
            rec.guidance = m.guidanceScale
            rec.loras = m.loras.map(\.file).filter { !$0.isEmpty }
            rec.copyCore = CopySignature.core(m)
            if rec.width == nil { rec.width = m.width }
            if rec.height == nil { rec.height = m.height }
        }
        return rec
    }
}

private extension String {
    nonisolated var nilIfEmpty: String? { isEmpty ? nil : self }
}
