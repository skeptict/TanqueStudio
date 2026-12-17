//
//  PngSpikeDebugCommand.swift
//  TanqueStudio
//
//  SPIKE (feature/png-export-spike), DEBUG builds only: Debug ▸ Export Selected
//  Project Image as PNG. Exports the Project Browser's selected image (every frame,
//  for a clip) to a folder the user picks once per session — ~/Desktop/png-spike
//  by intent; the sandbox only lets us write there after a user pick.
//
//  Then it checks the first exported image numerically and writes the numbers to a
//  log beside the PNGs:
//    • size: PNG pixels vs the tensor's dims vs the row's recorded generation size
//    • vs Draw Things' own stored preview JPEG: the PNG scaled down to the preview's
//      size, mean/max absolute difference per channel (0–255)
//    • vs TS's older in-tree decoder (`DTTensorDecoder.decodeBlob`, unused since the
//      v2 rewrite): does it decode at all, and how far is it from the new PNG
//

#if DEBUG
import AppKit
import ImageIO
import SwiftUI

/// Weak registry of live Project Browser view models. There are two hosts (the
/// Project Browser window and the Dashboard), each with its own view model; the
/// command uses the most recently created one that has a selection. Kept out of
/// the selection code itself, which another branch is reworking.
@MainActor
enum PngSpikeRegistry {
    private final class WeakBox { weak var value: DTProjectBrowserViewModel?
        init(_ v: DTProjectBrowserViewModel) { value = v } }
    private static var boxes: [WeakBox] = []
    private static var outputFolder: URL?

    static func register(_ vm: DTProjectBrowserViewModel) {
        boxes.removeAll { $0.value == nil }
        boxes.append(WeakBox(vm))
    }

    static func exportSelected() {
        guard let vm = boxes.reversed().compactMap(\.value).first(where: { $0.selectedEntry != nil }),
              let entry = vm.selectedEntry, let project = vm.selectedProject
        else { return alert("Select an image in the Project Browser first.") }

        guard let folder = outputFolder ?? pickFolder() else { return }
        outputFolder = folder

        let rowids = vm.frameRowids(for: entry)
        let projectURL = project.url
        let base = "\(project.url.deletingPathExtension().lastPathComponent)-\(entry.id)"
        let header = "project=\(projectURL.lastPathComponent) row=\(entry.id) clip=\(entry.clipId.map(String.init) ?? "-") "
            + "frames=\(rowids.count) recorded=\(entry.width)×\(entry.height) scaleFactor=\(entry.scaleFactor)"
        let node = (entry.lineage, entry.logicalTime, entry.tensorId)
        let previewId = entry.previewId
        Task.detached(priority: .userInitiated) {
            let message = PngSpikeRun.run(projectURL: projectURL, rowids: rowids, node: node,
                                          previewId: previewId, folder: folder, base: base, header: header)
            await MainActor.run { alert(message) }
        }
    }

    private static func pickFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Export Here"
        panel.message = "PNG spike: choose the output folder (e.g. ~/Desktop/png-spike)"
        panel.directoryURL = URL(fileURLWithPath: NSHomeDirectoryForUser(NSUserName()) ?? "/")
            .appendingPathComponent("Desktop")
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        _ = url.startAccessingSecurityScopedResource()  // held for the session
        return url
    }

    private static func alert(_ text: String) {
        let a = NSAlert()
        a.messageText = "PNG spike"
        a.informativeText = text
        a.runModal()
    }
}

nonisolated enum PngSpikeRun {
    static func run(projectURL: URL, rowids: [Int64], node: (Int64, Int64, Int64), previewId: Int64,
                    folder: URL, base: String, header: String) -> String {
        let started = CFAbsoluteTimeGetCurrent()
        var lines = [header]
        do {
            // Clip rows: one node per frame. Stills: just this row. Each node → its
            // tensordata piece(s); only piece 0 is exported, extra pieces are counted.
            var nodes = [node]
            if rowids.count > 1, let db = DTProjectDatabase(fileURL: projectURL) {
                let byRow = db.fetchEntries(rowids: rowids)
                nodes = rowids.compactMap { byRow[$0].map { ($0.lineage, $0.logicalTime, $0.tensorId) } }
            }
            let lookupStart = CFAbsoluteTimeGetCurrent()
            let pieces = nodes.map {
                PngExporter.tensorIds(projectURL: projectURL, lineage: $0.0, logicalTime: $0.1, legacyTensorId: $0.2)
            }
            let tensorIds = pieces.compactMap(\.first)
            lines.append(String(format: "nodes=%d with-tensor=%d multi-piece=%d lookup=%.3fs",
                                nodes.count, tensorIds.count, pieces.filter { $0.count > 1 }.count,
                                CFAbsoluteTimeGetCurrent() - lookupStart))
            let reports = try PngExporter.export(projectURL: projectURL, tensorIds: tensorIds,
                                                 outputDirectory: folder, baseName: base)
            let wall = CFAbsoluteTimeGetCurrent() - started
            lines.append(String(format: "exported %d of %d in %.3fs wall (%.3fs/image)",
                                reports.filter { $0.output != nil }.count, tensorIds.count, wall,
                                wall / Double(max(reports.count, 1))))
            lines += reports.prefix(5).map(\.description)
            if reports.count > 5 { lines.append("… \(reports.count - 5) more") }
            if let first = reports.first(where: { $0.output != nil }), let url = first.output {
                lines += compare(png: url, info: first.info, projectURL: projectURL,
                                 previewId: rowids.count > 1 ? nil : previewId)
            }
        } catch {
            lines.append("Export failed: \(error.localizedDescription)")
        }
        let log = lines.joined(separator: "\n")
        print("[png-spike]\n" + log)
        try? (log + "\n").write(to: folder.appendingPathComponent("\(base).log.txt"),
                                atomically: true, encoding: .utf8)
        return log
    }

    // MARK: - Numeric checks (no pixels leave the process; only statistics are logged)

    private static func compare(png url: URL, info: PngExporter.TensorInfo,
                                projectURL: URL, previewId: Int64?) -> [String] {
        var out: [String] = []
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let png = CGImageSourceCreateImageAtIndex(src, 0, nil)
        else { return ["compare: could not reload PNG"] }
        let space = png.colorSpace?.name.map { $0 as String } ?? "none"
        out.append("png: \(png.width)×\(png.height) bpc=\(png.bitsPerComponent) alpha=\(png.alphaInfo.rawValue) space=\(space); "
                   + "tensor H×W = \(info.shape.count == 4 ? "\(info.shape[2])×\(info.shape[1])" : "?") (W×H)")

        // Draw Things' own stored preview for this row.
        if let previewId, let db = DTProjectDatabase(fileURL: projectURL),
           let jpeg = db.fetchThumbnailJPEGData(previewId: previewId),
           let jsrc = CGImageSourceCreateWithData(jpeg as CFData, nil),
           let preview = CGImageSourceCreateImageAtIndex(jsrc, 0, nil) {
            let w = preview.width, h = preview.height
            if let a = rgba(png, w, h), let b = rgba(preview, w, h) {
                out.append("vs DT preview \(w)×\(h) (PNG scaled down): " + diff(a, b))
            }
            // Aspect check: preview and PNG should have the same shape.
            let aspectPNG = Double(png.width) / Double(png.height), aspectPrev = Double(w) / Double(h)
            out.append(String(format: "aspect png=%.4f preview=%.4f", aspectPNG, aspectPrev))
        } else if previewId != nil {
            out.append("vs DT preview: none stored")
        }

        // The older in-tree decoder.
        if let raw = PngExporter.rawColumns(projectURL: projectURL, key: info.key) {
            let t0 = CFAbsoluteTimeGetCurrent()
            let old = DTTensorDecoder.decodeBlob(raw.data, typeCol: raw.type, datatype: raw.datatype, dim: raw.dim)
            let dt = CFAbsoluteTimeGetCurrent() - t0
            if let old, let cg = old.cgImage(forProposedRect: nil, context: nil, hints: nil),
               let a = rgba(png, png.width, png.height), let b = rgba(cg, png.width, png.height) {
                out.append(String(format: "old DTTensorDecoder: %d×%d in %.3fs; vs new PNG: ", cg.width, cg.height, dt) + diff(a, b))
            } else {
                out.append(String(format: "old DTTensorDecoder: returned nil (%.3fs)", dt))
            }
        }
        return out
    }

    /// Draws into an sRGB RGBA8 buffer of the given size (colour-managed).
    private static func rgba(_ image: CGImage, _ w: Int, _ h: Int) -> [UInt8]? {
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let ok = buf.withUnsafeMutableBytes { p -> Bool in
            guard let ctx = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? buf : nil
    }

    private static func diff(_ a: [UInt8], _ b: [UInt8]) -> String {
        var sum = [Double](repeating: 0, count: 3), mx = [Int](repeating: 0, count: 3)
        var meanA = [Double](repeating: 0, count: 3), meanB = [Double](repeating: 0, count: 3)
        let n = a.count / 4
        for i in 0..<n {
            for c in 0..<3 {
                let x = Int(a[i * 4 + c]), y = Int(b[i * 4 + c])
                let d = abs(x - y)
                sum[c] += Double(d); mx[c] = max(mx[c], d)
                meanA[c] += Double(x); meanB[c] += Double(y)
            }
        }
        let f = { (v: [Double]) in v.map { String(format: "%.1f", $0 / Double(n)) }.joined(separator: "/") }
        return "mean|Δ| R/G/B = \(f(sum)), max|Δ| = \(mx.map(String.init).joined(separator: "/")), "
            + "channel means png=\(f(meanA)) other=\(f(meanB))"
    }
}

struct PngSpikeDebugCommands: Commands {
    var body: some Commands {
        CommandMenu("Debug") {
            Button("Export Selected Project Image as PNG") {
                PngSpikeRegistry.exportSelected()
            }
            .keyboardShortcut("e", modifiers: [.command, .option, .control])
        }
    }
}
#endif
