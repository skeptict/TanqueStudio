import SwiftUI
import AppKit

// MARK: - Tanque Design System

enum TanqueDS {

    // MARK: Colors
    enum Color {
        // Surfaces
        static let surface0      = SwiftUI.Color(hex: "#0a0a0a")   // deepest bg
        static let surface1      = SwiftUI.Color(hex: "#111111")   // sidebar, panels
        static let surface2      = SwiftUI.Color(hex: "#1a1a1a")   // cards, inputs
        static let surface3      = SwiftUI.Color(hex: "#242424")   // elevated cards
        static let surfaceBorder = SwiftUI.Color(hex: "#2a2a2a")   // dividers, strokes

        // Accent
        static let brass         = SwiftUI.Color(hex: "#c9a058")
        static let brassSubtle   = SwiftUI.Color(hex: "#c9a058").opacity(0.15)
        static let brassDim      = SwiftUI.Color(hex: "#c9a058").opacity(0.6)

        // Semantic
        static let textPrimary   = SwiftUI.Color(hex: "#e8e8e8")
        static let textSecondary = SwiftUI.Color(hex: "#888888")
        static let textMuted     = SwiftUI.Color(hex: "#555555")
        static let connected     = SwiftUI.Color(hex: "#4caf7d")
        static let labsBadge     = SwiftUI.Color(hex: "#c9a058")
    }

    // MARK: Typography
    enum Font {
        // IBM Plex Mono ships as three distinct PostScript families (no shared
        // weight axis), so each weight maps to its own named font rather than
        // a single family + SwiftUI.Font.Weight.
        static func mono(_ size: CGFloat, weight: SwiftUI.Font.Weight = .regular) -> SwiftUI.Font {
            switch weight {
            case .medium: return monoMedium(size)
            case .semibold, .bold, .heavy, .black: return monoSemiBold(size)
            default: return .custom("IBMPlexMono-Regular", size: size)
            }
        }
        static func monoMedium(_ size: CGFloat) -> SwiftUI.Font {
            .custom("IBMPlexMono-Medium", size: size)
        }
        static func monoSemiBold(_ size: CGFloat) -> SwiftUI.Font {
            .custom("IBMPlexMono-SemiBold", size: size)
        }

        // Semantic aliases
        static let sectionLabel = monoMedium(9.5)
        static let bodySmall    = mono(11)
        static let body         = mono(12)
        static let bodyMedium   = monoMedium(12)
        static let statusBar    = mono(10.5)
        static let tabLabel     = monoMedium(11)
        static let navItem      = mono(12)
        static let badgeLabel   = monoSemiBold(8.5)
    }

    // MARK: Layout
    enum Layout {
        static let topBarHeight: CGFloat      = 50
        static let statusBarHeight: CGFloat   = 28
        static let sidebarWidth: CGFloat      = 200
        static let panelCornerRadius: CGFloat = 4
        static let inputCornerRadius: CGFloat = 3
        static let badgeCornerRadius: CGFloat = 3
    }

    // MARK: Spacing
    enum Spacing {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 24
    }
}

// MARK: - Color hex initializer
extension SwiftUI.Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch hex.count {
        case 3:
            (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6:
            (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8:
            (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (255, 0, 0, 0)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue: Double(b) / 255,
            opacity: Double(a) / 255
        )
    }
}

// MARK: - DS Section Label modifier
struct TanqueSectionLabel: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(TanqueDS.Font.sectionLabel)
            .foregroundStyle(TanqueDS.Color.textMuted)
            .kerning(0.8)
            .textCase(.uppercase)
    }
}

extension View {
    func tanqueSectionLabel() -> some View {
        modifier(TanqueSectionLabel())
    }
}

// MARK: - Resizable text box height

/// Drag handle rendered below a text box to resize it vertically, matching
/// `PanelDragHandle`'s cursor/gesture pattern (GenerateView.swift) but for height
/// instead of width. Height lives in `@State` at the call site — session-only,
/// nothing here is written to AppSettings.
struct TanqueVerticalResizeHandle: View {
    @Binding var height: CGFloat
    let minHeight: CGFloat
    let maxHeight: CGFloat
    var tint: SwiftUI.Color = TanqueDS.Color.textMuted

    @State private var isHovered = false
    @State private var dragStart: CGFloat?

    var body: some View {
        ZStack {
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: 12)
                .contentShape(Rectangle())
                .onHover { hovering in
                    isHovered = hovering
                    if hovering { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if dragStart == nil { dragStart = height }
                            let base = dragStart ?? height
                            height = min(maxHeight, max(minHeight, base + value.translation.height))
                        }
                        .onEnded { _ in dragStart = nil }
                )

            Capsule()
                .fill(tint.opacity(isHovered ? 0.6 : 0.3))
                .frame(width: 28, height: 3)
                .allowsHitTesting(false)
        }
    }
}

/// Wraps `content` (typically a `TextEditor`) with a fixed, draggable `height` in
/// place of a static `.frame(minHeight:maxHeight:)` — for text boxes the user
/// should be able to grow themselves rather than live inside a fixed cap.
struct TanqueResizableHeight: ViewModifier {
    @Binding var height: CGFloat
    let minHeight: CGFloat
    let maxHeight: CGFloat
    var tint: SwiftUI.Color = TanqueDS.Color.textMuted

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            content.frame(height: height)
            TanqueVerticalResizeHandle(height: $height, minHeight: minHeight, maxHeight: maxHeight, tint: tint)
        }
    }
}

extension View {
    func tanqueResizableHeight(_ height: Binding<CGFloat>,
                               min minHeight: CGFloat,
                               max maxHeight: CGFloat,
                               tint: SwiftUI.Color = TanqueDS.Color.textMuted) -> some View {
        modifier(TanqueResizableHeight(height: height, minHeight: minHeight, maxHeight: maxHeight, tint: tint))
    }
}

// MARK: - Copy-all button for text boxes

/// Small "Copy all" button for a text box: copies `text` to the general pasteboard
/// and shows a checkmark for ~1.5 s. Full strength in its tint, dimmed only when
/// `text` is empty (disabled). Use it through `TextBoxActions` / `.tanqueTextActions(_:)`, which keep it
/// off the text: in the box's label row, or in a slim row above the box.
struct CopyTextButton: View {
    let text: String
    var tint: SwiftUI.Color = TanqueDS.Color.textSecondary

    @State private var copied = false
    @State private var resetTask: Task<Void, Never>?

    private var isEmpty: Bool { text.isEmpty }

    var body: some View {
        Button(action: copy) {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(copied ? TanqueDS.Color.connected : tint)
                .frame(width: 22, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Not `.disabled`: a disabled plain button is greyed by the system on top of
        // this, which made the empty state near-invisible. Inert, at 60%, instead.
        .opacity(isEmpty ? 0.6 : 1)
        .allowsHitTesting(!isEmpty)
        .accessibilityAddTraits(isEmpty ? [] : .isButton)
        .help("Copy all")
        .accessibilityLabel(copied ? "Copied" : "Copy all")
        .onDisappear { resetTask?.cancel() }
    }

    private func copy() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        copied = true
        resetTask?.cancel()
        resetTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            copied = false
        }
    }
}

/// Small "Clear all" button for a text box. Clearing empties the box at once; for
/// 5 s the icon becomes "Undo clear", which puts the text back. Setting the text
/// from code bypasses the editor's own undo, so this is the guard instead of a
/// confirmation dialog. Typing in the box during those 5 s drops the undo.
struct ClearTextButton: View {
    @Binding var text: String
    var tint: SwiftUI.Color = TanqueDS.Color.textSecondary

    @State private var cleared: String?
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        Button(action: tap) {
            Image(systemName: cleared != nil ? "arrow.uturn.backward" : "xmark.circle")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(cleared != nil ? TanqueDS.Color.brass : tint)
                .frame(width: 22, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isDisabled ? 0.6 : 1)
        .allowsHitTesting(!isDisabled)
        .help(cleared != nil ? "Undo clear" : "Clear all")
        .accessibilityLabel(cleared != nil ? "Undo clear" : "Clear all")
        .onChange(of: text) { _, newValue in
            if cleared != nil && !newValue.isEmpty { endUndo() }
        }
        .onDisappear { resetTask?.cancel() }
    }

    private var isDisabled: Bool { text.isEmpty && cleared == nil }

    private func tap() {
        if let previous = cleared {
            endUndo()
            text = previous
            return
        }
        cleared = text
        text = ""
        resetTask?.cancel()
        resetTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            cleared = nil
        }
    }

    private func endUndo() {
        resetTask?.cancel()
        cleared = nil
    }
}

/// Copy all + Clear all, side by side — the pair every prompt box gets. Use it in a
/// box's label row, or `.tanqueTextActions(_:)` for a slim row just above the box.
struct TextBoxActions: View {
    @Binding var text: String
    var tint: SwiftUI.Color = TanqueDS.Color.textSecondary

    var body: some View {
        HStack(spacing: 0) {
            CopyTextButton(text: text, tint: tint)
            ClearTextButton(text: $text, tint: tint)
        }
    }
}

extension View {
    /// Puts `TextBoxActions` (copy + clear) in a slim row just above this box,
    /// right-aligned, so the buttons never sit on top of the text.
    func tanqueTextActions(_ text: Binding<String>,
                           tint: SwiftUI.Color = TanqueDS.Color.textSecondary) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                TextBoxActions(text: text, tint: tint)
            }
            self
        }
    }
}
