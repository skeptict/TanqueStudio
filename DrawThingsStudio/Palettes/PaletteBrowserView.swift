import SwiftUI
import AppKit

/// Palette Browser: Sanzo Wada's 348 colour combinations as a grid of swatch strips,
/// filtered by colour count, swatch book and colour name. Styled like the Style Browser.
struct PaletteBrowserView: View {
    @Bindable var controller: PaletteBrowserController
    /// Written only by Send to: the moodboard and the img2img source.
    let generateVM: GenerateViewModel
    let onNavigateToGenerate: () -> Void
    /// What the last Send to did, shown in the side panel until the selection changes.
    @State private var sentNote: String?
    @State private var editorTarget: PaletteEditorTarget?
    @State private var pendingDelete: MyPalette?
    /// Set by the extract sheet; opened as the editor once that sheet has gone.
    @State private var editorAfterExtract: PaletteEditorTarget?
    @State private var scrollTarget: String?

    var body: some View {
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: TanqueDS.Spacing.lg) {
                        header
                        filters
                        grid
                        credit
                    }
                    .padding(.horizontal, 40)
                    .padding(.top, 32)
                    .padding(.bottom, 32)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: scrollTarget) { _, id in
                    guard let id else { return }
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .center) }
                    scrollTarget = nil
                }
            }
            if let palette = controller.selectedPalette, let selection = controller.selection {
                Divider().overlay(DashboardDS.border)
                PaletteColorDetail(palette: palette, colorIndex: selection.colorIndex,
                                   sentNote: sentNote,
                                   onSelect: { controller.selection?.colorIndex = $0 },
                                   onSend: { send(palette, to: $0, bands: $1) },
                                   onOpenGenerate: onNavigateToGenerate,
                                   onEdit: { editorTarget = editTarget(for: palette) },
                                   onDelete: myPalette(palette).map { mine in { pendingDelete = mine } },
                                   onClose: { controller.selection = nil })
                    .frame(width: 300)
            }
        }
        .background(DashboardDS.bg)
        .onChange(of: controller.selection?.paletteID) { sentNote = nil }
        .sheet(item: $controller.pendingExtraction, onDismiss: {
            if let next = editorAfterExtract { editorAfterExtract = nil; editorTarget = next }
        }) { extraction in
            PaletteExtractSheet(extraction: extraction, wadaPalettes: controller.wadaPalettes,
                                onEdit: { colors, nearest in
                                    editorAfterExtract = .new(
                                        name: "", colors: colors,
                                        note: "Extracted from an image" + (nearest.map { ". Closest Wada palette: \($0.name)." } ?? "."))
                                },
                                onShow: { controller.reveal($0); scrollTarget = $0.id })
        }
        .sheet(item: $editorTarget) { target in
            PaletteEditorSheet(target: target, controller: controller,
                               onSaved: { id in controller.selection = .init(paletteID: id, colorIndex: 0) })
        }
        .confirmationDialog("Delete \u{201C}\(pendingDelete?.name ?? "")\u{201D}?",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete Palette", role: .destructive) {
                if let p = pendingDelete { controller.delete(p.id) }
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("It's removed from your palettes. This can't be undone.")
        }
    }

    private func myPalette(_ palette: Palette) -> MyPalette? {
        if case .mine(let id) = palette.source { return controller.myPalette(id: id) }
        return nil
    }

    /// Yours open as they are; a Wada palette opens as a new copy of yours.
    private func editTarget(for palette: Palette) -> PaletteEditorTarget {
        if let mine = myPalette(palette) { return .edit(mine) }
        return .new(name: "\(palette.name) variation", colors: palette.colors,
                    note: "A copy of Wada's \(palette.name). The original stays as it is.")
    }

    // MARK: - Send to

    enum SendTarget { case moodboard, img2imgSource }

    /// The palette as colour blocks: square on the moodboard (a reference, so its
    /// shape doesn't matter), and at Generate's own size as the img2img source so img2img
    /// starts from the frame it will render. The bands run across or stacked, as picked.
    private func send(_ palette: Palette, to target: SendTarget, bands: PaletteImage.Bands) {
        switch target {
        case .moodboard:
            guard let image = PaletteImage.render(palette, width: 1024, height: 1024, bands: bands) else { return }
            generateVM.addToMoodboard(image)
            sentNote = "Added to the moodboard, \(bands == .across ? "bands across" : "bands stacked") (\(generateVM.moodboardEntries.count) image\(generateVM.moodboardEntries.count == 1 ? "" : "s") there now)."
        case .img2imgSource:
            let w = max(64, generateVM.config.width), h = max(64, generateVM.config.height)
            guard let image = PaletteImage.render(palette, width: w, height: h, bands: bands) else { return }
            generateVM.sourceImage = image
            sentNote = "Set as Generate's img2img source at \(w)×\(h), \(bands == .across ? "bands across" : "bands stacked") (in the img2img & Moodboard section, not the main canvas). Lower the strength to keep more of the colours."
        }
    }

    // MARK: - Header and filters

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Palettes")
                .font(TanqueDS.Font.monoSemiBold(18))
                .foregroundStyle(DashboardDS.text)
            Text("\(controller.wadaPalettes.count) colour combinations from Sanzo Wada's A Dictionary of Color Combinations")
                .font(TanqueDS.Font.mono(11.5))
                .foregroundStyle(DashboardDS.muted)
        }
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: TanqueDS.Spacing.sm) {
            HStack(spacing: TanqueDS.Spacing.md) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(DashboardDS.muted)
                    TextField("", text: $controller.searchText,
                              prompt: Text("Search colour names").foregroundStyle(DashboardDS.muted))
                        .textFieldStyle(.plain)
                        .font(TanqueDS.Font.body)
                        .foregroundStyle(DashboardDS.text)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(DashboardDS.border, lineWidth: 1))
                .frame(maxWidth: 320)
                pills {
                    pill("Any count", active: controller.colorCount == nil) { controller.colorCount = nil }
                    ForEach([2, 3, 4] + controller.extraCounts, id: \.self) { n in
                        pill("\(n) colours", active: controller.colorCount == n) { controller.colorCount = n }
                    }
                }
                Spacer()
                Button { editorTarget = .blank } label: { Label("New palette", systemImage: "plus") }
                    .buttonStyle(DashboardGhostButtonStyle())
                    .fixedSize()
                    .help("Make a palette of your own: 2–6 colours, set with sliders or hex codes.")
                Text("\(controller.visiblePalettes.count) shown")
                    .font(TanqueDS.Font.mono(10.5))
                    .foregroundStyle(DashboardDS.muted)
            }
            HStack(spacing: TanqueDS.Spacing.md) {
                pills {
                    ForEach(PaletteBrowserController.SourceFilter.allCases, id: \.self) { s in
                        pill(s == .mine ? "Mine (\(controller.mine.count))" : s.rawValue,
                             active: controller.sourceFilter == s) { controller.sourceFilter = s }
                    }
                }
                pills {
                    pill("All books", active: controller.book == nil) { controller.book = nil }
                    ForEach(0..<WadaDictionary.bookCount, id: \.self) { b in
                        pill("Book \(b + 1)", active: controller.book == b) { controller.book = b }
                    }
                }
                .help("Wada's colours are split into six swatch books. A palette shows under a book if any of its colours is from it.")
                // The checkbox style draws only the box, so the label is its own button.
                HStack(spacing: 6) {
                    Toggle("", isOn: $controller.starredOnly).toggleStyle(.dashboardCheckbox).labelsHidden()
                    Button("Starred only (\(controller.favorites.count))") { controller.starredOnly.toggle() }
                        .buttonStyle(.dashboardPlain)
                        .font(TanqueDS.Font.bodySmall)
                        .foregroundStyle(DashboardDS.muted2)
                }
                if controller.hasFilters {
                    Button("Clear filters") { controller.clearFilters() }
                        .buttonStyle(.dashboardPlain)
                        .font(TanqueDS.Font.bodySmall)
                        .foregroundStyle(DashboardDS.muted2)
                }
            }
            if let error = controller.storeError {
                Text(error).font(TanqueDS.Font.bodySmall).foregroundStyle(DashboardDS.red)
            }
        }
    }

    private func pills<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 2) { content() }
            .padding(4)
            .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(DashboardDS.border, lineWidth: 1))
            .fixedSize()
    }

    /// Same look as the Style Browser's section pills and the Labs tabs.
    private func pill(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(active ? DashboardDS.brass : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .font(TanqueDS.Font.mono(11))
        .foregroundStyle(active ? DashboardDS.onBrass : DashboardDS.muted2)
    }

    // MARK: - Grid

    @ViewBuilder private var grid: some View {
        let palettes = controller.visiblePalettes
        if palettes.isEmpty {
            Text(controller.sourceFilter == .mine && controller.mine.isEmpty
                 ? "None of yours yet. New palette makes one; so does Copy to edit on any Wada palette."
                 : "No palettes match.")
                .font(TanqueDS.Font.body)
                .foregroundStyle(DashboardDS.muted)
                .padding(.vertical, 40)
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 320), spacing: 16)],
                      alignment: .leading, spacing: 16) {
                ForEach(palettes) { palette in
                    PaletteCard(palette: palette,
                                selectedIndex: controller.selection?.paletteID == palette.id
                                    ? controller.selection?.colorIndex : nil,
                                isStarred: controller.isStarred(palette),
                                onToggleStar: { controller.toggleStar(palette) },
                                onSelectColor: { controller.selection = .init(paletteID: palette.id, colorIndex: $0) })
                        .id(palette.id)
                }
            }
        }
    }

    private var credit: some View {
        Text("Colours from Sanzo Wada's A Dictionary of Color Combinations · data via mattdesl/dictionary-of-colour-combinations (MIT)")
            .font(TanqueDS.Font.mono(10))
            .foregroundStyle(DashboardDS.muted)
            .padding(.top, TanqueDS.Spacing.sm)
    }
}

// MARK: - Card

/// A palette as a strip of equal colour bands. Hovering shows each colour's name;
/// clicking a band selects that colour.
struct PaletteCard: View {
    let palette: Palette
    /// The selected colour's index, if it's in this palette.
    let selectedIndex: Int?
    let isStarred: Bool
    let onToggleStar: () -> Void
    let onSelectColor: (Int) -> Void
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                ForEach(Array(palette.colors.enumerated()), id: \.offset) { i, c in
                    Button { onSelectColor(i) } label: {
                        ZStack(alignment: .bottomLeading) {
                            Rectangle().fill(c.swiftUIColor)
                            if hovering, let name = c.name {
                                Text(name)
                                    .font(TanqueDS.Font.mono(9.5))
                                    .foregroundStyle(c.readableTextColor)
                                    .lineLimit(2)
                                    .padding(6)
                            }
                            if selectedIndex == i {
                                Rectangle().strokeBorder(c.readableTextColor, lineWidth: 2)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(c.name.map { "\($0) · \(c.hex)" } ?? c.hex)
                    .accessibilityLabel(c.name ?? c.hex)
                }
            }
            .frame(height: 96)
            // Yours are tagged on the strip, so the tag never squeezes the name.
            .overlay(alignment: .topTrailing) {
                if !palette.isWada {
                    Text("MINE")
                        .font(TanqueDS.Font.monoSemiBold(8.5))
                        .foregroundStyle(DashboardDS.onBrass)
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(DashboardDS.brass, in: RoundedRectangle(cornerRadius: 3))
                        .padding(6)
                        .allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(DashboardDS.border, lineWidth: 1))
            HStack {
                Text(palette.name)
                    .font(TanqueDS.Font.monoSemiBold(11))
                    .foregroundStyle(DashboardDS.text)
                    .lineLimit(1)
                Spacer()
                Text("\(palette.colors.count) colours")
                    .font(TanqueDS.Font.mono(10))
                    .foregroundStyle(DashboardDS.muted)
                Button(action: onToggleStar) {
                    Image(systemName: isStarred ? "star.fill" : "star")
                        .foregroundStyle(isStarred ? DashboardDS.brass : DashboardDS.muted)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isStarred ? "Unstar" : "Star: starred palettes come first")
                .accessibilityLabel(isStarred ? "Unstar \(palette.name)" : "Star \(palette.name)")
            }
        }
        .padding(10)
        .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10)
            .strokeBorder(selectedIndex != nil ? DashboardDS.brass : DashboardDS.border, lineWidth: selectedIndex != nil ? 1.5 : 1))
        .onHover { hovering = $0 }
    }
}

// MARK: - Colour detail

/// The selected colour: a large swatch, its name and values with copy buttons, and
/// the rest of its palette to step through.
struct PaletteColorDetail: View {
    let palette: Palette
    let colorIndex: Int
    let sentNote: String?
    let onSelect: (Int) -> Void
    let onSend: (PaletteBrowserView.SendTarget, PaletteImage.Bands) -> Void
    let onOpenGenerate: () -> Void
    let onEdit: () -> Void
    /// nil for Wada palettes, which can't be deleted.
    let onDelete: (() -> Void)?
    let onClose: () -> Void
    @State private var copied: String?

    private var color: PaletteColor? { palette.colors.indices.contains(colorIndex) ? palette.colors[colorIndex] : nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(palette.name).font(TanqueDS.Font.monoSemiBold(12)).foregroundStyle(DashboardDS.text)
                    Spacer()
                    Button(action: onClose) { Image(systemName: "xmark") }
                        .buttonStyle(DashboardGhostButtonStyle())
                        .fixedSize()
                        .help("Close")
                }
                if let color {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(color.swiftUIColor)
                        .frame(height: 140)
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(DashboardDS.border, lineWidth: 1))
                    Text(color.name ?? "Unnamed colour")
                        .font(TanqueDS.Font.monoSemiBold(14))
                        .foregroundStyle(DashboardDS.text)
                    if let book = color.swatch {
                        Text("Swatch book \(book + 1)").font(TanqueDS.Font.mono(10.5)).foregroundStyle(DashboardDS.muted)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        valueRow("HEX", color.hex)
                        valueRow("RGB", "\(ColorMath.clamp8(color.r)), \(ColorMath.clamp8(color.g)), \(ColorMath.clamp8(color.b))")
                        valueRow("CMYK", color.cmyk.map(String.init).joined(separator: ", "),
                                 help: color.printCMYK == nil ? "Converted from RGB without a print profile." : "The book's print values, in percent.")
                        let lab = color.lab
                        valueRow("LAB", String(format: "%.1f, %.1f, %.1f", lab.l, lab.a, lab.b),
                                 help: "CIE L*a*b*, D50.")
                    }
                }
                DashboardCardLabel(text: "In this palette")
                HStack(spacing: 6) {
                    ForEach(Array(palette.colors.enumerated()), id: \.offset) { i, c in
                        Button { onSelect(i) } label: {
                            RoundedRectangle(cornerRadius: 6)
                                .fill(c.swiftUIColor)
                                .frame(height: 36)
                                .overlay(RoundedRectangle(cornerRadius: 6)
                                    .strokeBorder(i == colorIndex ? DashboardDS.brass : DashboardDS.border, lineWidth: i == colorIndex ? 2 : 1))
                        }
                        .buttonStyle(.plain)
                        .help(c.name ?? c.hex)
                    }
                }
                Menu {
                    Menu("Generate Moodboard") {
                        ForEach(PaletteImage.Bands.allCases, id: \.self) { bands in
                            Button(bands.label) { onSend(.moodboard, bands) }
                        }
                    }
                    Menu("Generate img2img Source") {
                        ForEach(PaletteImage.Bands.allCases, id: \.self) { bands in
                            Button(bands.label) { onSend(.img2imgSource, bands) }
                        }
                    }
                } label: {
                    Label("Send to…", systemImage: "paperplane")
                        .font(TanqueDS.Font.body)
                        .foregroundStyle(DashboardDS.text)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(DashboardDS.border, lineWidth: 1))
                .help("Send the whole palette to Generate as an image of colour blocks, side by side (Across) or one above the other (Stacked).")
                HStack(spacing: 8) {
                    Button(palette.isWada ? "Copy to edit" : "Edit…", action: onEdit)
                        .buttonStyle(DashboardGhostButtonStyle())
                        .fixedSize()
                        .help(palette.isWada ? "Make a palette of yours from this one, to change." : "Change this palette's name and colours.")
                    if let onDelete {
                        Button("Delete…", action: onDelete)
                            .buttonStyle(DashboardGhostButtonStyle())
                            .fixedSize()
                    }
                }
                if let sentNote {
                    Text(sentNote)
                        .font(TanqueDS.Font.bodySmall)
                        .foregroundStyle(DashboardDS.muted2)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Open Generate", action: onOpenGenerate)
                        .buttonStyle(DashboardGhostButtonStyle())
                        .fixedSize()
                }
            }
            .padding(16)
        }
        .background(DashboardDS.bg)
    }

    private func valueRow(_ label: String, _ value: String, help: String? = nil) -> some View {
        HStack(spacing: 8) {
            Text(label).font(TanqueDS.Font.mono(10)).foregroundStyle(DashboardDS.muted).frame(width: 38, alignment: .leading)
            Text(value).font(TanqueDS.Font.mono(11.5)).foregroundStyle(DashboardDS.text).textSelection(.enabled)
            Spacer()
            Button(copied == label ? "Copied" : "Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(value, forType: .string)
                copied = label
            }
            .buttonStyle(DashboardGhostButtonStyle())
            .fixedSize()
            .help("Copy \(label) to the clipboard")
        }
        .help(help ?? "")
        .onChange(of: colorIndex) { copied = nil }
    }
}

extension PaletteColor {
    var swiftUIColor: Color { Color(.sRGB, red: r / 255, green: g / 255, blue: b / 255) }
    /// Black or white, whichever reads better on this colour.
    var readableTextColor: Color { lab.l > 60 ? Color.black.opacity(0.8) : Color.white.opacity(0.92) }
}
