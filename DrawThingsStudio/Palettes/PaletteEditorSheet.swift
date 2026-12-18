import SwiftUI

/// What the editor opens on: a new palette (optionally seeded, e.g. from a Wada
/// palette or an image), or one of yours to change.
enum PaletteEditorTarget: Identifiable {
    case new(name: String, colors: [PaletteColor], note: String?)
    case edit(MyPalette)

    var id: String {
        switch self {
        case .new(let name, let colors, _): return "new-\(name)-\(colors.map(\.hex).joined())"
        case .edit(let p): return "edit-\(p.id)"
        }
    }

    static var blank: PaletteEditorTarget {
        .new(name: "", colors: [PaletteColor(r: 217, g: 102, b: 41), PaletteColor(r: 64, g: 145, b: 166),
                                PaletteColor(r: 242, g: 228, b: 177)], note: nil)
    }
}

/// Make or change a palette: 2–6 colours, each set with sliders in RGB, HSB or
/// LAB, or a hex code.
struct PaletteEditorSheet: View {
    let target: PaletteEditorTarget
    let controller: PaletteBrowserController
    /// Called with the saved palette's grid id, to select it.
    var onSaved: (String) -> Void = { _ in }

    enum Mode: String, CaseIterable { case rgb = "RGB", hsb = "HSB", lab = "LAB" }

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var colors: [PaletteColor] = []
    @State private var selected = 0
    @AppStorage("paletteEditorMode") private var mode: Mode = .hsb
    /// The selected colour in the current mode. Kept here rather than derived on
    /// every redraw so a hue survives dragging saturation to 0 and back.
    @State private var channels: [Double] = [0, 0, 0]
    @State private var hexText = ""
    @State private var error: String?
    @FocusState private var nameFocused: Bool

    private var editing: MyPalette? { if case .edit(let p) = target { return p } else { return nil } }
    private var note: String? { if case .new(_, _, let n) = target { return n } else { return nil } }
    private var canSave: Bool { !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && MyPalette.colorRange.contains(colors.count) }

    var body: some View {
        VStack(alignment: .leading, spacing: TanqueDS.Spacing.md) {
            Text(editing == nil ? "New Palette" : "Edit Palette")
                .font(TanqueDS.Font.monoSemiBold(15)).foregroundStyle(DashboardDS.text)
            if let note {
                Text(note).font(TanqueDS.Font.bodySmall).foregroundStyle(DashboardDS.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            label("NAME")
            TextField("", text: $name, prompt: Text("e.g. Harbour at dusk").foregroundStyle(DashboardDS.muted))
                .textFieldStyle(.plain)
                .font(TanqueDS.Font.body)
                .foregroundStyle(DashboardDS.text)
                .focused($nameFocused)
                .padding(.horizontal, 8).padding(.vertical, 6)
                .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(DashboardDS.border, lineWidth: 1))

            label("COLOURS (\(colors.count) of \(MyPalette.colorRange.upperBound))")
            strip

            if colors.indices.contains(selected) {
                editorRows
            }

            if let error {
                Text(error).font(TanqueDS.Font.bodySmall).foregroundStyle(DashboardDS.red)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(DashboardGhostButtonStyle())
                    .fixedSize()
                    .keyboardShortcut(.cancelAction)
                Button(editing == nil ? "Save Palette" : "Save") { save() }
                    .buttonStyle(DashboardPrimaryButtonStyle())
                    .fixedSize()
                    .disabled(!canSave)
                    .opacity(canSave ? 1 : 0.45)
            }
        }
        .padding(TanqueDS.Spacing.lg)
        .frame(width: 540)
        .background(DashboardDS.bg)
        .environment(\.colorScheme, .light)
        .onAppear {
            switch target {
            case .new(let n, let c, _): name = n; colors = c
            case .edit(let p): name = p.name; colors = p.colors
            }
            selected = 0
            loadChannels()
            if name.isEmpty { nameFocused = true }
        }
        .onChange(of: selected) { loadChannels() }
        .onChange(of: mode) { loadChannels() }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(TanqueDS.Font.monoSemiBold(10.5)).foregroundStyle(DashboardDS.muted)
    }

    // MARK: - The strip

    private var strip: some View {
        HStack(spacing: 6) {
            ForEach(colors.indices, id: \.self) { i in
                Button { selected = i } label: {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(colors[i].swiftUIColor)
                        .frame(height: 64)
                        .overlay(RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(i == selected ? DashboardDS.brass : DashboardDS.border, lineWidth: i == selected ? 2.5 : 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(colors[i].name.map { "\($0) · \(colors[i].hex)" } ?? colors[i].hex)
                .accessibilityLabel("Colour \(i + 1), \(colors[i].hex)")
            }
            VStack(spacing: 4) {
                Button { addColor() } label: { Image(systemName: "plus").frame(width: 22, height: 26) }
                    .buttonStyle(DashboardGhostButtonStyle())
                    .disabled(colors.count >= MyPalette.colorRange.upperBound)
                    .help("Add a colour (a copy of the selected one)")
                    .accessibilityLabel("Add colour")
                Button { removeColor() } label: { Image(systemName: "minus").frame(width: 22, height: 26) }
                    .buttonStyle(DashboardGhostButtonStyle())
                    .disabled(colors.count <= MyPalette.colorRange.lowerBound)
                    .help("Remove the selected colour")
                    .accessibilityLabel("Remove colour")
            }
            .fixedSize()
        }
    }

    private func addColor() {
        guard colors.count < MyPalette.colorRange.upperBound else { return }
        var c = colors.indices.contains(selected) ? colors[selected] : PaletteColor(r: 128, g: 128, b: 128)
        c.name = nil; c.printCMYK = nil; c.swatch = nil
        colors.insert(c, at: min(selected + 1, colors.count))
        selected = min(selected + 1, colors.count - 1)
    }

    private func removeColor() {
        guard colors.count > MyPalette.colorRange.lowerBound, colors.indices.contains(selected) else { return }
        colors.remove(at: selected)
        selected = min(selected, colors.count - 1)
        loadChannels()
    }

    // MARK: - Sliders

    private struct Channel { let label: String; let range: ClosedRange<Double> }

    private var channelSpecs: [Channel] {
        switch mode {
        case .rgb: return [.init(label: "R", range: 0...255), .init(label: "G", range: 0...255), .init(label: "B", range: 0...255)]
        case .hsb: return [.init(label: "H", range: 0...360), .init(label: "S", range: 0...100), .init(label: "B", range: 0...100)]
        case .lab: return [.init(label: "L", range: 0...100), .init(label: "a", range: -128...127), .init(label: "b", range: -128...127)]
        }
    }

    private var editorRows: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: TanqueDS.Spacing.md) {
                Picker("", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                Text("HEX").font(TanqueDS.Font.mono(10)).foregroundStyle(DashboardDS.muted)
                TextField("", text: $hexText)
                    .textFieldStyle(.plain)
                    .font(TanqueDS.Font.mono(12))
                    .foregroundStyle(DashboardDS.text)
                    .frame(width: 80)
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(ColorMath.rgb(fromHex: hexText) == nil ? DashboardDS.red : DashboardDS.border, lineWidth: 1))
                    .onSubmit(applyHex)
                    .help("Type a hex code (#rrggbb or #rgb) and press Return")
            }
            ForEach(Array(channelSpecs.enumerated()), id: \.offset) { i, spec in
                HStack(spacing: 10) {
                    Text(spec.label).font(TanqueDS.Font.mono(11)).foregroundStyle(DashboardDS.muted2).frame(width: 14)
                    Slider(value: Binding(get: { channels[i] }, set: { setChannel(i, $0) }), in: spec.range)
                        .tint(DashboardDS.brass)
                    Text(String(format: "%.0f", channels[i]))
                        .font(TanqueDS.Font.mono(11.5)).foregroundStyle(DashboardDS.text)
                        .frame(width: 36, alignment: .trailing)
                        .monospacedDigit()
                }
                .accessibilityElement(children: .combine)
            }
            if mode == .lab, labIsClipped {
                Text("Outside what sRGB can show: the swatch is the nearest colour it can.")
                    .font(TanqueDS.Font.bodySmall).foregroundStyle(DashboardDS.orange)
            }
        }
    }

    /// LAB channels that land outside sRGB get clamped; say so.
    private var labIsClipped: Bool {
        let c = colors[selected]
        let back = ColorMath.lab(c.r, c.g, c.b)
        return ColorMath.deltaE(back, (channels[0], channels[1], channels[2])) > 1.5
    }

    private func loadChannels() {
        guard colors.indices.contains(selected) else { return }
        let c = colors[selected]
        switch mode {
        case .rgb: channels = [c.r, c.g, c.b]
        case .hsb: let h = ColorMath.hsb(c.r, c.g, c.b); channels = [h.h, h.s, h.v]
        case .lab: let l = c.lab; channels = [l.l, l.a, l.b]
        }
        hexText = c.hex
    }

    private func setChannel(_ i: Int, _ value: Double) {
        guard colors.indices.contains(selected) else { return }
        channels[i] = value
        let rgb: (Double, Double, Double)
        switch mode {
        case .rgb: rgb = (channels[0], channels[1], channels[2])
        case .hsb: rgb = ColorMath.rgb(fromHSB: channels[0], channels[1], channels[2])
        case .lab: rgb = ColorMath.rgb(fromLab: channels[0], channels[1], channels[2])
        }
        setColor(rgb)
        hexText = colors[selected].hex
    }

    private func applyHex() {
        guard let rgb = ColorMath.rgb(fromHex: hexText), colors.indices.contains(selected) else { return }
        setColor(rgb)
        loadChannels()
    }

    /// A changed colour is no longer the book's: its name and print values go.
    private func setColor(_ rgb: (Double, Double, Double)) {
        let r = rgb.0.rounded(), g = rgb.1.rounded(), b = rgb.2.rounded()
        let old = colors[selected]
        guard r != old.r || g != old.g || b != old.b else { return }
        colors[selected] = PaletteColor(r: r, g: g, b: b)
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let palette = MyPalette(id: editing?.id ?? UUID(), name: trimmed, colors: colors,
                                created: editing?.created ?? Date())
        if controller.save(palette) {
            onSaved(palette.palette.id)
            dismiss()
        } else {
            error = controller.storeError ?? "Couldn't save."
        }
    }
}
