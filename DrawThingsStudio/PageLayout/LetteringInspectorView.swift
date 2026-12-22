//
//  LetteringInspectorView.swift
//  TanqueStudio
//
//  Letter mode's inspector: one balloon's text and style, or the project's
//  lettering style when nothing is selected.
//

import SwiftUI
import SwiftData
import AppKit

struct LetteringInspectorView: View {
    @Bindable var item: LetteringItem
    let page: StoryPage
    @Bindable var project: StoryProject
    let geometry: PageGeometry
    var onDuplicate: () -> Void
    var onDelete: () -> Void

    private var style: LetteringStyle { .decode(project.letteringStyleJSON) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(item.kind.label).tanqueSectionLabel()
                TextEditor(text: $item.text)
                    .font(TanqueDS.Font.body)
                    .scrollContentBackground(.hidden)
                    .padding(4)
                    .frame(height: 84)
                    .background(TanqueDS.Color.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: TanqueDS.Layout.inputCornerRadius))
                    .overlay(RoundedRectangle(cornerRadius: TanqueDS.Layout.inputCornerRadius)
                        .strokeBorder(TanqueDS.Color.surfaceBorder, lineWidth: 1))
                    .accessibilityLabel("Lettering Text")

                let composed = LetteringController.compose(item, on: page, geometry: geometry, style: style)
                if LetteringController.overflows(composed, anchor: LetteringController.anchorRect(item, on: page, geometry: geometry)) {
                    Label("Runs past the edge of its \(item.anchorPanelID == nil ? "page" : "panel").",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(TanqueDS.Font.bodySmall)
                        .foregroundStyle(TanqueDS.Color.brass)
                }

                PaintedLetteringNote(item: item, page: page, composed: composed, language: nil)

                if item.needsPlacing {
                    HStack {
                        Label("To place", systemImage: "scope")
                            .help("New from the script. Drag it into place, or mark it as placed where it is.")
                        Spacer(minLength: 0)
                        Button("Mark as Placed") { item.needsPlacing = false; LetteringController.touch(page) }
                            .buttonStyle(.borderless)
                    }
                    .foregroundStyle(TanqueDS.Color.brass)
                }

                LetteringRow("Kind") {
                    Picker("Kind", selection: Binding(get: { item.kind }, set: { item.kind = $0 })) {
                        ForEach(LetteringKind.allCases) { Text($0.label).tag($0) }
                    }
                }
                if item.kind != .caption {
                    LetteringRow("Speaker") {
                        TextField("None", text: $item.speaker).textFieldStyle(.roundedBorder)
                    }
                }
                LetteringRow("Anchor") {
                    Picker("Anchor", selection: anchor) {
                        Text("Page").tag(UUID?.none)
                        ForEach(geometry.panelRects, id: \.panel.id) { rect in
                            if let panel = page.panel(forSlot: rect.panel.id) {
                                Text("Panel \(rect.panel.id)").tag(UUID?.some(panel.id))
                            }
                        }
                    }
                }

                Divider()
                LetteringFontRow(name: override(\.fontName, style.font(for: item.kind)))
                LetteringNumberRow("Size", unit: "pt", value: override(\.fontSize, style.size(for: item.kind)), range: 4...200)
                LetteringNumberRow("Width", unit: "pt", value: $item.width, range: 30...800)
                LetteringNumberRow("Rotation", unit: "°", value: $item.rotation, range: -180...180)
                LetteringRow("Align") {
                    Picker("Align", selection: Binding(
                        get: { item.alignment ?? style.alignment(for: item.kind) },
                        set: { item.alignment = $0; LetteringController.touch(page) }
                    )) {
                        Image(systemName: "text.alignleft").accessibilityLabel("Left").tag(LetteringAlignment.leading)
                        Image(systemName: "text.aligncenter").accessibilityLabel("Center").tag(LetteringAlignment.center)
                        Image(systemName: "text.alignright").accessibilityLabel("Right").tag(LetteringAlignment.trailing)
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                LetteringRow("All caps") {
                    Toggle("All caps", isOn: override(\.uppercase, style.uppercase)).toggleStyle(.checkbox)
                }
                LetteringColorRow("Fill", hex: override(\.fillHex, style.fill(for: item.kind)))
                LetteringColorRow("Outline", hex: override(\.strokeHex, style.stroke))
                if item.kind != .soundEffect {
                    LetteringColorRow("Text", hex: override(\.textHex, style.text))
                }
                LetteringNumberRow("Line width", unit: "pt", value: override(\.outlineWidth, style.outlineWidth), range: 0...20)
                if hasOverrides {
                    Button("Use Project Style", action: clearOverrides)
                        .buttonStyle(.borderless)
                        .foregroundStyle(TanqueDS.Color.brass)
                }

                Divider()
                order("Reads", position: item.readingOrder + 1, earlier: "Read Earlier", later: "Read Later") {
                    LetteringController.moveReading(item, by: $0, on: page)
                }
                order("Layer", position: nil, earlier: "Send Backward", later: "Bring Forward") {
                    LetteringController.moveLayer(item, by: $0, on: page)
                }
                HStack {
                    Button("Duplicate", action: onDuplicate)
                        .keyboardShortcut("d", modifiers: .command)
                    Spacer()
                    Button("Delete…", role: .destructive, action: onDelete)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(TanqueDS.Color.brass)
            }
            .font(TanqueDS.Font.bodySmall)
            .padding(TanqueDS.Spacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(TanqueDS.Color.surface1)
        .onChange(of: item.text) { LetteringController.touch(page) }
    }

    /// Reads the balloon's own value or the project's; writing stores an override.
    private func override<T>(_ key: ReferenceWritableKeyPath<LetteringItem, T?>, _ fallback: T) -> Binding<T> {
        Binding(get: { item[keyPath: key] ?? fallback },
                set: { item[keyPath: key] = $0; LetteringController.touch(page) })
    }

    private var anchor: Binding<UUID?> {
        Binding(get: { item.anchorPanelID }, set: { id in
            LetteringController.setAnchor(page.panels.first { $0.id == id }, for: item, on: page, geometry: geometry)
        })
    }

    private var hasOverrides: Bool {
        item.fontName != nil || item.fontSize != nil || item.uppercase != nil || item.alignmentRaw != nil
            || item.fillHex != nil || item.strokeHex != nil || item.textHex != nil || item.outlineWidth != nil
    }

    private func clearOverrides() {
        item.fontName = nil
        item.fontSize = nil
        item.uppercase = nil
        item.alignmentRaw = nil
        item.fillHex = nil
        item.strokeHex = nil
        item.textHex = nil
        item.outlineWidth = nil
        LetteringController.touch(page)
    }

    private func order(_ label: String, position: Int?, earlier: String, later: String,
                       move: @escaping (Int) -> Void) -> some View {
        LetteringRow(label) {
            if let position { Text("\(position) of \(page.lettering.count)") }
            Button { move(-1) } label: { Image(systemName: "chevron.up") }
                .accessibilityLabel(earlier).help(earlier)
            Button { move(1) } label: { Image(systemName: "chevron.down") }
                .accessibilityLabel(later).help(later)
        }
        .buttonStyle(.borderless)
    }
}

// MARK: - Translation

/// One balloon in another language: its text, and a size for that language alone.
struct LetteringTranslationInspectorView: View {
    @Bindable var item: LetteringItem
    let page: StoryPage
    let project: StoryProject
    let geometry: PageGeometry
    let language: LetteringLanguage
    let onTranslate: () -> Void

    @Environment(\.modelContext) private var modelContext

    var body: some View {
        let composed = LetteringController.compose(item, on: page, geometry: geometry,
                                                   style: .decode(project.letteringStyleJSON), language: language)
        let translation = item.translation(language.code)
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("\(item.kind.label) · \(language.name)").tanqueSectionLabel()
                Text(item.text)
                    .foregroundStyle(TanqueDS.Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                TextEditor(text: LetteringTranslations.binding(item, language.code, modelContext))
                    .font(TanqueDS.Font.body)
                    .scrollContentBackground(.hidden)
                    .environment(\.layoutDirection, language.isRightToLeft ? .rightToLeft : .leftToRight)
                    .padding(4)
                    .frame(height: 84)
                    .background(TanqueDS.Color.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: TanqueDS.Layout.inputCornerRadius))
                    .overlay(RoundedRectangle(cornerRadius: TanqueDS.Layout.inputCornerRadius)
                        .strokeBorder(TanqueDS.Color.surfaceBorder, lineWidth: 1))
                    .accessibilityLabel("\(language.name) Text")

                PaintedLetteringNote(item: item, page: page, composed: composed, language: language)

                if composed.status.contains(.untranslated) {
                    warning("Not translated yet, so the page shows the original.", "globe")
                    Button("Translate…", action: onTranslate)
                        .buttonStyle(.borderless)
                        .foregroundStyle(TanqueDS.Color.brass)
                }
                if composed.status.contains(.doesNotFit) {
                    warning("Too long for this balloon. Shorten it, or set a width or size below.", "textformat.size")
                }
                if let translation {
                    if translation.isOutOfDate {
                        warning("The original has changed since: “\(translation.madeFrom)”", "clock.arrow.circlepath")
                        Button("Still Right") { translation.madeFrom = item.text; LetteringController.touch(page) }
                            .buttonStyle(.borderless)
                            .foregroundStyle(TanqueDS.Color.brass)
                    }
                    Text(translation.originLabel).foregroundStyle(TanqueDS.Color.textSecondary)
                    Toggle("Reviewed", isOn: Binding(get: { translation.reviewed }, set: {
                        translation.reviewed = $0
                        LetteringController.touch(page)
                    }))
                    .toggleStyle(.checkbox)

                    Divider()
                    LetteringNumberRow("Width", unit: "pt", value: Binding(
                        get: { Double(composed.width) }, set: { set(\.width, to: $0, shown: composed.width, on: translation) }
                    ), range: 30...800)
                    LetteringNumberRow("Size", unit: "pt", value: Binding(
                        get: { Double(composed.fontSize) }, set: { set(\.fontSize, to: $0, shown: composed.fontSize, on: translation) }
                    ), range: 4...200)
                    if translation.width != nil || translation.fontSize != nil {
                        Button("Fit Automatically") {
                            translation.width = nil
                            translation.fontSize = nil
                            LetteringController.touch(page)
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(TanqueDS.Color.brass)
                    }
                }
                Divider()
                Text("Position and style are the same in every language. Switch to the original to change style.")
                    .foregroundStyle(TanqueDS.Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(TanqueDS.Font.bodySmall)
            .padding(TanqueDS.Spacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(TanqueDS.Color.surface1)
    }

    /// A field writes its rounded value back when it loses focus; only a real change
    /// turns automatic fitting off.
    private func set(_ key: ReferenceWritableKeyPath<LetteringTranslation, Double?>, to value: Double, shown: CGFloat,
                     on translation: LetteringTranslation) {
        guard abs(value - Double(shown)) >= 0.1 else { return }
        translation[keyPath: key] = value
        LetteringController.touch(page)
    }

    private func warning(_ text: String, _ symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .foregroundStyle(TanqueDS.Color.brass)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Project style

struct LetteringStyleInspectorView: View {
    let page: StoryPage
    @Bindable var project: StoryProject
    let geometry: PageGeometry

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Lettering Style").tanqueSectionLabel()
                Text("Used by every balloon in this project unless you change it on the balloon. Click a balloon to edit it.")
                    .foregroundStyle(TanqueDS.Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                LetteringFontRow(label: "Dialogue", name: value(\.dialogueFont))
                LetteringNumberRow("Size", unit: "pt", value: value(\.fontSize), range: 4...200)
                LetteringFontRow(label: "Effect font", name: value(\.soundEffectFont))
                LetteringNumberRow("Effect size", unit: "pt", value: value(\.soundEffectSize), range: 4...400)
                LetteringRow("All caps") {
                    Toggle("All caps", isOn: value(\.uppercase)).toggleStyle(.checkbox)
                }
                LetteringColorRow("Balloons", hex: value(\.balloonFill))
                LetteringColorRow("Captions", hex: value(\.captionFill))
                LetteringColorRow("Effects", hex: value(\.soundEffectFill))
                LetteringColorRow("Outline", hex: value(\.stroke))
                LetteringColorRow("Text", hex: value(\.text))
                LetteringNumberRow("Line width", unit: "pt", value: value(\.outlineWidth), range: 0...20)
                if page.lettering.count > 1 {
                    Divider()
                    Button("Sort Reading Order by Position") {
                        LetteringController.sortReading(page, geometry: geometry)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(TanqueDS.Color.brass)
                }
            }
            .font(TanqueDS.Font.bodySmall)
            .padding(TanqueDS.Spacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(TanqueDS.Color.surface1)
    }

    private func value<T>(_ key: WritableKeyPath<LetteringStyle, T>) -> Binding<T> {
        Binding(get: { LetteringStyle.decode(project.letteringStyleJSON)[keyPath: key] }, set: {
            var style = LetteringStyle.decode(project.letteringStyleJSON)
            style[keyPath: key] = $0
            project.letteringStyleJSON = style.json
            project.modifiedAt = Date()
        })
    }
}

// MARK: - Rows

private struct LetteringRow<Content: View>: View {
    let label: String
    let content: Content

    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(label)
                .foregroundStyle(TanqueDS.Color.textSecondary)
                .lineLimit(1)
                .frame(width: 84, alignment: .leading)
            content
                .labelsHidden()
                .controlSize(.small)
            Spacer(minLength: 0)
        }
    }
}

private struct LetteringNumberRow: View {
    let label: String
    let unit: String
    @Binding var value: Double
    let range: ClosedRange<Double>

    init(_ label: String, unit: String, value: Binding<Double>, range: ClosedRange<Double>) {
        self.label = label
        self.unit = unit
        self._value = value
        self.range = range
    }

    var body: some View {
        let clamped = Binding(get: { value }, set: { value = min(range.upperBound, max(range.lowerBound, $0)) })
        LetteringRow(label) {
            TextField(label, value: clamped, format: .number.precision(.fractionLength(0...1)))
                .textFieldStyle(.roundedBorder)
                .frame(width: 58)
            Stepper(label, value: clamped, in: range, step: 1)
            Text(unit).foregroundStyle(TanqueDS.Color.textMuted)
        }
    }
}

private struct LetteringColorRow: View {
    let label: String
    @Binding var hex: String

    init(_ label: String, hex: Binding<String>) {
        self.label = label
        self._hex = hex
    }

    var body: some View {
        LetteringRow(label) {
            ColorPicker(label, selection: Binding(get: { Color(cgColor: LetteringRenderer.color(hex)) }, set: {
                guard let c = NSColor($0).usingColorSpace(.sRGB) else { return }
                hex = String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()),
                             Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
            }), supportsOpacity: false)
        }
    }
}

/// Every installed font by family; a balloon stores the PostScript name.
private struct LetteringFontRow: View {
    var label = "Font"
    @Binding var name: String

    private struct Face: Identifiable { let id: String; let label: String }

    private static let faces: [Face] = NSFontManager.shared.availableFontFamilies.flatMap { family in
        (NSFontManager.shared.availableMembers(ofFontFamily: family) ?? []).compactMap { member in
            guard let postScript = member.first as? String, member.count > 1, let face = member[1] as? String else { return nil }
            return Face(id: postScript, label: "\(family) \(face)")
        }
    }

    var body: some View {
        LetteringRow(label) {
            Picker(label, selection: $name) {
                if !Self.faces.contains(where: { $0.id == name }) {
                    Text("\(name) (not installed)").tag(name)
                }
                ForEach(Self.faces) { Text($0.label).tag($0.id) }
            }
        }
    }
}

/// Says a balloon is in the art already, so edits to it need another painting.
struct PaintedLetteringNote: View {
    let item: LetteringItem
    let page: StoryPage
    let composed: ComposedLettering
    let language: LetteringLanguage?

    var body: some View {
        if let painting = PaintedTakes.painting(item, on: page, language: language) {
            let changed = painting.texts[item.id] != composed.text
            Label(changed ? "The words have changed since this was painted. Paint it again to update the art."
                          : "Painted into the art. To change it, edit it here and paint it again, or place the original take.",
                  systemImage: "paintbrush")
                .font(TanqueDS.Font.bodySmall)
                .foregroundStyle(changed ? TanqueDS.Color.brass : TanqueDS.Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
