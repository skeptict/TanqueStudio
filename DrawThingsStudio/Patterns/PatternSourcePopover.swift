import SwiftUI
import AppKit
import ConstructionKit

/// What the Pattern popover remembers while the app runs (not across launches).
@MainActor @Observable
final class PatternSourceState {
    static let shared = PatternSourceState()
    var params = PatternSourceParams()
    /// The image last sent as the source, so the strength note shows only while it is still the source.
    var appliedImage: NSImage?
    /// Strength before Use as Source moved it, for the note's Revert.
    var strengthBefore: Double?
}

/// Draw Things' img2img strength window that worked for patterns (2026-11-04 test):
/// 0.7 gave the pattern back almost unchanged, 0.95 lost the geometry.
enum PatternStrength {
    static let window: ClosedRange<Double> = 0.85...0.90
    static let suggested = 0.88
}

struct PatternSourcePopover: View {
    @Bindable var vm: GenerateViewModel
    var onDone: () -> Void
    @State private var state = PatternSourceState.shared
    @State private var preview: NSImage?

    private var canvasW: Int { DrawThingsGenerationConfig.snapDimensionTo64(vm.config.width) }
    private var canvasH: Int { DrawThingsGenerationConfig.snapDimensionTo64(vm.config.height) }

    private static let presets: [(name: String, ground: PatternRGB, line: PatternRGB)] = [
        ("Light", PatternRGB(r: 0.96, g: 0.95, b: 0.93), PatternRGB(r: 0.45, g: 0.45, b: 0.47)),
        ("Dark",  PatternRGB(r: 0.05, g: 0.05, b: 0.06), PatternRGB(r: 0.80, g: 0.64, b: 0.30)),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("PATTERN SOURCE").font(TanqueDS.Font.mono(10)).tracking(1.0).foregroundStyle(DashboardDS.muted)

            previewBox

            Picker("", selection: unitBinding) {
                ForEach(RepeatUnitType.allCases, id: \.self) { unit in
                    Text("\(unit.title) · \(unit.symmetryLabel)").tag(unit)
                }
            }
            .pickerStyle(.segmented).labelsHidden()

            sliderRow("Contact angle", value: String(format: "%.1f°", state.params.contactAngle)) {
                Slider(value: $state.params.contactAngle, in: state.params.unit.contactAngleRange, step: 0.5)
            }
            .help("The angle the star lines leave each tile edge at. Changes the star's shape.")
            sliderRow("Repeats across", value: "\(state.params.repeatsAcross)") {
                Slider(value: Binding(get: { Double(state.params.repeatsAcross) },
                                      set: { state.params.repeatsAcross = Int($0.rounded()) }),
                       in: 2...16, step: 1)
            }
            .help("How many tile columns span the canvas width.")
            sliderRow("Line weight", value: String(format: "%.0f px", state.params.lineWidth)) {
                Slider(value: $state.params.lineWidth, in: 1...40, step: 1)
            }

            HStack(spacing: 10) {
                colorWell("Ground", $state.params.ground)
                colorWell("Lines", $state.params.line)
                Spacer()
                ForEach(Self.presets, id: \.name) { preset in
                    Button(preset.name) {
                        state.params.ground = preset.ground
                        state.params.line = preset.line
                    }
                    .buttonStyle(.plain).foregroundStyle(DashboardDS.brass).font(TanqueDS.Font.mono(11))
                    .fixedSize()
                }
            }
            Text("Colours steer the material: a light ground tends to give a light render, a dark one a dark render.")
                .font(TanqueDS.Font.mono(10)).foregroundStyle(DashboardDS.muted)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Text(verbatim: "\(canvasW)×\(canvasH)").font(TanqueDS.Font.mono(11)).foregroundStyle(DashboardDS.muted2)
                Spacer()
                Button("Cancel", action: onDone)
                    .buttonStyle(.plain).foregroundStyle(DashboardDS.muted2).font(TanqueDS.Font.mono(11.5))
                    .keyboardShortcut(.cancelAction)
                Button("Use as Source", action: useAsSource)
                    .buttonStyle(.plain).font(TanqueDS.Font.monoSemiBold(11.5))
                    .foregroundStyle(DashboardDS.onBrass)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(DashboardDS.brass, in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .frame(width: 320)
        .background(DashboardDS.bg)
        .tint(DashboardDS.brass)
        .environment(\.colorScheme, .light)
        .task(id: PreviewKey(params: state.params, w: canvasW, h: canvasH)) { await renderPreview() }
    }

    private struct PreviewKey: Equatable { var params: PatternSourceParams; var w: Int; var h: Int }

    private var previewBox: some View {
        ZStack {
            DashboardDS.surf2
            if let preview {
                Image(nsImage: preview).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
            }
        }
        .frame(height: 200)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var unitBinding: Binding<RepeatUnitType> {
        Binding(get: { state.params.unit }, set: { unit in
            guard unit != state.params.unit else { return }
            state.params.unit = unit
            state.params.contactAngle = unit.defaultContactAngle
        })
    }

    private func sliderRow<S: View>(_ label: String, value: String, @ViewBuilder slider: () -> S) -> some View {
        VStack(spacing: 2) {
            HStack {
                Text(label).font(TanqueDS.Font.mono(11.5)).foregroundStyle(DashboardDS.muted2)
                Spacer()
                Text(value).font(TanqueDS.Font.mono(11.5)).foregroundStyle(DashboardDS.brass)
            }
            slider().tint(DashboardDS.brass)
        }
    }

    private func colorWell(_ label: String, _ rgb: Binding<PatternRGB>) -> some View {
        HStack(spacing: 8) {
            ColorPicker("", selection: Binding(
                get: { Color(.sRGB, red: rgb.wrappedValue.r, green: rgb.wrappedValue.g, blue: rgb.wrappedValue.b) },
                set: { color in
                    guard let c = NSColor(color).usingColorSpace(.sRGB) else { return }
                    rgb.wrappedValue = PatternRGB(r: c.redComponent, g: c.greenComponent, b: c.blueComponent)
                }), supportsOpacity: false)
                .labelsHidden()
                .frame(width: 44)
            Text(label).font(TanqueDS.Font.mono(11)).foregroundStyle(DashboardDS.muted2)
                .fixedSize()
        }
    }

    /// The same drawing as the source, at most 400 px on its long side.
    private func renderPreview() async {
        let params = state.params, w = canvasW, h = canvasH
        let fit = min(1, 400 / Double(max(w, h)))
        let pw = max(1, Int(Double(w) * fit)), ph = max(1, Int(Double(h) * fit))
        let image = await Task.detached(priority: .userInitiated) {
            PatternSourceImage.render(params, pixelWidth: pw, pixelHeight: ph, canvasWidth: w)
        }.value
        guard !Task.isCancelled else { return }
        preview = image
    }

    private func useAsSource() {
        guard let image = PatternSourceImage.render(state.params, pixelWidth: canvasW, pixelHeight: canvasH) else { return }
        vm.sourceImage = image
        state.appliedImage = image
        if PatternStrength.window.contains(vm.config.strength) {
            state.strengthBefore = nil
        } else {
            state.strengthBefore = vm.config.strength
            vm.config.strength = PatternStrength.suggested
        }
        onDone()
    }
}
