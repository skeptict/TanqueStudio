import SwiftUI

/// An image waiting to have a palette taken from it.
struct PaletteExtraction: Identifiable {
    let id = UUID()
    let image: NSImage
}

/// Shows the colours k-means finds in an image (2–6 of them) and the closest
/// Wada palette, then hands the colours to the editor or jumps to the Wada one.
struct PaletteExtractSheet: View {
    let extraction: PaletteExtraction
    let wadaPalettes: [Palette]
    /// "Open in Editor": the colours, to edit and save as yours.
    let onEdit: ([PaletteColor], _ nearest: Palette?) -> Void
    /// "Show in Palettes": the closest Wada palette.
    let onShow: (Palette) -> Void

    @Environment(\.dismiss) private var dismiss
    @AppStorage("paletteExtractCount") private var count = 4
    @State private var colors: [PaletteColor] = []
    @State private var nearest: (palette: Palette, distance: Double)?

    var body: some View {
        VStack(alignment: .leading, spacing: TanqueDS.Spacing.md) {
            Text("Extract Palette").font(TanqueDS.Font.monoSemiBold(15)).foregroundStyle(DashboardDS.text)
            Image(nsImage: extraction.image)
                .resizable().scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: 220)
                .clipShape(RoundedRectangle(cornerRadius: 8))

            HStack {
                Text("COLOURS").font(TanqueDS.Font.monoSemiBold(10.5)).foregroundStyle(DashboardDS.muted)
                Spacer()
                Stepper(value: $count, in: MyPalette.colorRange) {
                    Text("\(count)").font(TanqueDS.Font.mono(12)).foregroundStyle(DashboardDS.text).monospacedDigit()
                }
                .fixedSize()
                .help("How many colours to find (2–6)")
            }
            strip(colors, height: 56)
            Text("The image's main colours, most common first.")
                .font(TanqueDS.Font.bodySmall).foregroundStyle(DashboardDS.muted)

            if let nearest {
                Text("CLOSEST IN WADA'S DICTIONARY").font(TanqueDS.Font.monoSemiBold(10.5)).foregroundStyle(DashboardDS.muted)
                HStack(spacing: 10) {
                    strip(nearest.palette.colors, height: 36)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(nearest.palette.name).font(TanqueDS.Font.monoSemiBold(11)).foregroundStyle(DashboardDS.text)
                        Text(String(format: "ΔE %.1f", nearest.distance))
                            .font(TanqueDS.Font.mono(10)).foregroundStyle(DashboardDS.muted)
                            .help("How far apart the two palettes are: each colour's CIE76 difference to the nearest colour in the other, averaged both ways. Under ~10 is close; over ~25 is a loose match.")
                    }
                    .fixedSize()
                    Button("Show") { onShow(nearest.palette); dismiss() }
                        .buttonStyle(DashboardGhostButtonStyle())
                        .fixedSize()
                        .help("Open \(nearest.palette.name) in the Palette Browser")
                }
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(DashboardGhostButtonStyle())
                    .fixedSize()
                    .keyboardShortcut(.cancelAction)
                Button("Open in Editor") { onEdit(colors, nearest?.palette); dismiss() }
                    .buttonStyle(DashboardPrimaryButtonStyle())
                    .fixedSize()
                    .disabled(colors.count < MyPalette.colorRange.lowerBound)
                    .help("Fine-tune these colours, name them and save them as one of your palettes")
            }
        }
        .padding(TanqueDS.Spacing.lg)
        .frame(width: 520)
        .background(DashboardDS.bg)
        .environment(\.colorScheme, .light)
        .onAppear(perform: run)
        .onChange(of: count) { run() }
    }

    private func strip(_ colors: [PaletteColor], height: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(colors.enumerated()), id: \.offset) { _, c in
                Rectangle().fill(c.swiftUIColor).help(c.hex)
            }
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(DashboardDS.border, lineWidth: 1))
    }

    private func run() {
        let k = min(max(count, MyPalette.colorRange.lowerBound), MyPalette.colorRange.upperBound)
        colors = PaletteExtractor.extract(from: extraction.image, count: k)
        nearest = PaletteExtractor.nearest(to: colors, in: wadaPalettes)
    }
}
