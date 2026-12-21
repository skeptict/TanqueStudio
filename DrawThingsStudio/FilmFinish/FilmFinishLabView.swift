import SwiftUI
import AppKit
import CoreImage
import UniformTypeIdentifiers

// MARK: - Film Finish (Labs)
//
// A test bench for the halation and .cube LUT filters: drop or open an image,
// open a LUT, move the sliders, hold Before to compare, export a PNG. Not yet
// wired to the gallery or the Focus Room; that comes after the filters are
// judged on real renders.

struct FilmFinishLabView: View {
    /// Everything worth keeping (the image, the settings, the LUT) lives here, held by
    /// DashboardRootView, so it survives switching Labs tabs or leaving Labs. Quitting
    /// clears it. The properties below forward to it so the view reads as before.
    @Bindable var session: FilmFinishSession

    private var sourceURL: URL? { get { session.sourceURL } nonmutating set { session.sourceURL = newValue } }
    private var sourceCG: CGImage? { get { session.sourceCG } nonmutating set { session.sourceCG = newValue } }
    private var previewInput: CIImage? { get { session.previewInput } nonmutating set { session.previewInput = newValue } }
    private var preview: NSImage? { get { session.preview } nonmutating set { session.preview = newValue } }
    private var halationOn: Bool { get { session.halationOn } nonmutating set { session.halationOn = newValue } }
    private var halation: HalationSettings { get { session.halation } nonmutating set { session.halation = newValue } }
    private var tintColor: Color { get { session.tintColor } nonmutating set { session.tintColor = newValue } }
    private var haloOnly: Bool { get { session.haloOnly } nonmutating set { session.haloOnly = newValue } }
    private var lut: CubeLUT? { get { session.lut } nonmutating set { session.lut = newValue } }
    private var lutName: String? { get { session.lutName } nonmutating set { session.lutName = newValue } }
    private var lutStrength: Float { get { session.lutStrength } nonmutating set { session.lutStrength = newValue } }
    private var message: String? { get { session.message } nonmutating set { session.message = newValue } }

    @State private var showBefore = false
    @State private var renderTask: Task<Void, Never>?

    private var finish: FilmFinish {
        FilmFinish(halation: halationOn ? halation : nil, lut: lut, lutStrength: lutStrength)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            canvas
            controls.frame(width: 300)
        }
        .padding(.horizontal, 40)
        .padding(.bottom, 24)
        .onChange(of: finish) { _, _ in rerender() }
        .onChange(of: haloOnly) { _, _ in rerender() }
        .onChange(of: tintColor) { _, c in halation.tint = Self.linearRGB(c) }
    }

    // MARK: Canvas

    private var canvas: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10).fill(DashboardDS.surf1)
            if let shown = showBefore ? sourceCG.map({ NSImage(cgImage: $0, size: .zero) }) : preview {
                Image(nsImage: shown).resizable().interpolation(.high).aspectRatio(contentMode: .fit).padding(12)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "photo.on.rectangle.angled").font(.system(size: 32))
                    Text("Drop an image here, or Open Image…").font(TanqueDS.Font.mono(11.5))
                }
                .foregroundStyle(DashboardDS.muted)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The only drop API that works reliably on macOS Tahoe (see Open Brain).
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            if url.pathExtension.lowercased() == "cube" { loadLUT(url) } else { loadImage(url) }
            return true
        }
    }

    // MARK: Controls

    private var controls: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Button("Open Image…") { pick([.png, .jpeg, .tiff, .heic]) { loadImage($0) } }
                    // Exports what the canvas shows: with "Show halation only" ticked,
                    // the halation layer by itself.
                    Button(exportsHalo ? "Export Halation PNG…" : "Export PNG…", action: export)
                        .disabled(sourceCG == nil)
                }

                section("Halation", isOn: $session.halationOn) {
                    slider("Threshold", $session.halation.threshold, 0.05...1.5)
                    slider("Softness", $session.halation.softness, 0...1)
                    slider("Radius", $session.halation.radius, 0.001...0.05, format: "%.3f")
                    slider("Strength", $session.halation.strength, 0...2)
                    slider("Core protection", $session.halation.coreProtection, 0...1)
                    ColorPicker("Tint", selection: $session.tintColor, supportsOpacity: false)
                    Picker("Blend", selection: $session.halation.blend) {
                        ForEach(HalationSettings.Blend.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Toggle("Show halation only", isOn: $session.haloOnly)
                    Button("Reset halation") {
                        halation = .default
                        tintColor = Color(.sRGB, red: 1.0, green: 0.55, blue: 0.3)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("LUT").font(TanqueDS.Font.monoSemiBold(12))
                    HStack {
                        Button("Open .cube…") {
                            pick([UTType(filenameExtension: "cube") ?? .data]) { loadLUT($0) }
                        }
                        if lut != nil { Button("Clear") { lut = nil; lutName = nil } }
                    }
                    Text(lutName ?? "None").font(TanqueDS.Font.mono(11)).foregroundStyle(DashboardDS.muted2)
                    if lut != nil { slider("Strength", $session.lutStrength, 0...1) }
                }

                Button {} label: { Text("Hold to see Before").frame(maxWidth: .infinity) }
                    .simultaneousGesture(DragGesture(minimumDistance: 0)
                        .onChanged { _ in showBefore = true }
                        .onEnded { _ in showBefore = false })
                    .disabled(sourceCG == nil)

                if let message {
                    Text(message).font(TanqueDS.Font.mono(11)).foregroundStyle(DashboardDS.brass)
                        .textSelection(.enabled)
                }
            }
            .font(TanqueDS.Font.mono(11))
            .foregroundStyle(DashboardDS.text)
        }
    }

    private func section<Content: View>(_ title: String, isOn: Binding<Bool>,
                                        @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: isOn) { Text(title).font(TanqueDS.Font.monoSemiBold(12)) }
            if isOn.wrappedValue { content() }
        }
    }

    private func slider(_ label: String, _ value: Binding<Float>, _ range: ClosedRange<Float>,
                        format: String = "%.2f") -> some View {
        // One arrow click moves the value by one unit in the last digit shown
        // ("%.3f" → 0.001), like the arrows beside img2img's Strength.
        let decimals = Int(format.filter(\.isNumber)) ?? 2
        let step = Float(pow(10, -Double(decimals)))
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label)
                Spacer()
                nudge(value, by: -step, in: range, symbol: "chevron.left", help: "Lower \(label.lowercased()) by \(String(format: format, step))")
                Text(String(format: format, value.wrappedValue)).monospacedDigit()
                nudge(value, by: step, in: range, symbol: "chevron.right", help: "Raise \(label.lowercased()) by \(String(format: format, step))")
            }
            Slider(value: value, in: range)
        }
    }

    /// A small arrow that moves a slider's value by one step, rounded to that step and
    /// clamped to its range. Matches `strengthNudge` in the Focus Room's img2img section.
    private func nudge(_ value: Binding<Float>, by step: Float, in range: ClosedRange<Float>,
                       symbol: String, help: String) -> some View {
        let atEnd = step < 0 ? value.wrappedValue <= range.lowerBound : value.wrappedValue >= range.upperBound
        return Button {
            let next = ((value.wrappedValue + step) / abs(step)).rounded() * abs(step)
            value.wrappedValue = min(range.upperBound, max(range.lowerBound, next))
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(DashboardDS.muted2)
        .disabled(atEnd)
        .help(help)
    }

    // MARK: Actions

    private func pick(_ types: [UTType], then: (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = types
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { then(url) }
    }

    private func loadImage(_ url: URL) {
        guard let cg = FilmFinishRenderer.loadCGImage(url) else { message = "Couldn't open \(url.lastPathComponent)."; return }
        sourceURL = url
        sourceCG = cg
        previewInput = FilmFinishRenderer.previewSource(cg)
        message = nil
        rerender()
    }

    private func loadLUT(_ url: URL) {
        do {
            let parsed = try CubeLUT(contentsOf: url)
            lut = parsed
            lutName = "\(parsed.title ?? url.deletingPathExtension().lastPathComponent) · \(parsed.size)³"
            message = nil
        } catch {
            message = "\(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    private func rerender() {
        guard let input = previewInput else { return }
        renderTask?.cancel()
        let finish = self.finish
        let haloOnly = self.haloOnly && halationOn
        nonisolated(unsafe) let source = input
        renderTask = Task {
            let cg = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                let out = haloOnly ? HalationFilter.haloLayer(finish.halation ?? .default, for: source)
                                   : finish.apply(to: source)
                return FilmFinishRenderer.context.createCGImage(out, from: out.extent, format: .RGBA8,
                                                                colorSpace: FilmFinishRenderer.sRGB)
            }.value
            guard !Task.isCancelled, let cg else { return }
            preview = NSImage(cgImage: cg, size: .zero)
        }
    }

    /// True while the canvas shows the halation layer on its own.
    private var exportsHalo: Bool { haloOnly && halationOn }

    private func export() {
        guard let sourceCG, let sourceURL else { return }
        let haloSettings = exportsHalo ? finish.halation : nil
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = sourceURL.deletingPathExtension().lastPathComponent
            + (haloSettings != nil ? "-halation.png" : "-finished.png")
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        let finish = self.finish
        nonisolated(unsafe) let cg = sourceCG
        Task {
            let ok = await Task.detached(priority: .userInitiated) { () -> Bool in
                if let haloSettings {
                    // A layer, not a picture: no Draw Things metadata, so it never
                    // opens as though it were the generation itself.
                    guard let out = FilmFinishRenderer.renderHalo(haloSettings, cgImage: cg) else { return false }
                    return FilmFinishRenderer.writePNG(out, to: dest)
                }
                guard let out = FilmFinishRenderer.render(finish, cgImage: cg) else { return false }
                return FilmFinishRenderer.writePNG(out, to: dest, metadataFrom: sourceURL)
            }.value
            message = ok ? "Saved \(dest.lastPathComponent) (\(cg.width)×\(cg.height))." : "Export failed."
        }
    }

    /// SwiftUI colour → linear-light RGB for the halation tint.
    private static func linearRGB(_ color: Color) -> SIMD3<Float> {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .white
        func lin(_ c: CGFloat) -> Float {
            let v = Float(c)
            return v <= 0.04045 ? v / 12.92 : powf((v + 0.055) / 1.055, 2.4)
        }
        return SIMD3(lin(ns.redComponent), lin(ns.greenComponent), lin(ns.blueComponent))
    }
}

/// Film Finish's working state, kept for as long as the app runs (see FilmFinishLabView).
@MainActor
@Observable
final class FilmFinishSession {
    var sourceURL: URL? = nil
    var sourceCG: CGImage? = nil
    var previewInput: CIImage? = nil
    var preview: NSImage? = nil
    var halationOn: Bool = true
    var halation: HalationSettings = HalationSettings.default
    var tintColor: Color = Color(.sRGB, red: 1.0, green: 0.55, blue: 0.3)
    var haloOnly: Bool = false
    var lut: CubeLUT? = nil
    var lutName: String? = nil
    var lutStrength: Float = 1
    var message: String? = nil
}
