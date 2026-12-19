import SwiftUI
import AppKit

// MARK: - Breadcrumb segment

struct DashboardCrumb: Identifiable {
    let id: DashboardMode
    let label: String
}

// MARK: - Top bar (wordmark, breadcrumb, connection dot)

struct DashboardTopBar: View {
    let mode: DashboardMode
    let crumb: [DashboardCrumb]
    let isConnected: Bool
    /// A connection probe is in flight (launch, refresh, or a server switch).
    var isChecking: Bool = false
    /// Sections with work running, and the tooltip saying what.
    var activity: [DashboardMode: String] = [:]
    let onNavigate: (DashboardMode) -> Void
    /// Opens (or closes) the ⌘K command bar. The shortcut lives on the pill,
    /// and the top bar is on every screen, so ⌘K works everywhere.
    var onToggleCommandBar: () -> Void = {}
    /// Shows Labs → Ledger, from the activity strip's popover.
    var onOpenLedger: () -> Void = {}

    @State private var settings = AppSettings.shared

    var body: some View {
        HStack(spacing: 14) {
            Button { onNavigate(.dashboard) } label: {
                HStack(spacing: 9) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 24, height: 24)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    HStack(spacing: 4) {
                        Text("TANQUE")
                            .font(TanqueDS.Font.monoSemiBold(13))
                            .foregroundStyle(DashboardDS.text)
                        Text("STUDIO")
                            .font(TanqueDS.Font.mono(10))
                            .tracking(0.5)
                            .foregroundStyle(DashboardDS.muted)
                    }
                }
            }
            .buttonStyle(.dashboardPlain)
            .help("Go to Dashboard")

            breadcrumbView

            Rectangle().fill(DashboardDS.border).frame(width: 1, height: 16)

            persistentNavView

            // Lowest priority, so it takes only what the strip leaves over.
            Spacer().layoutPriority(-2)

            // Draws nothing while idle, so the bar is unchanged until a render runs.
            // Below everything else but the spacer: the nav keeps its natural width
            // (its labels wrap when squeezed) and the strip picks the widest form
            // that fits in what's left.
            ActivityStripView(onOpenLedger: onOpenLedger)
                .layoutPriority(-1)

            commandBarPill

            serverMenu
        }
        .padding(.leading, 8)
        .padding(.trailing, 22)
        .padding(.top, 28) // clear the traffic-light zone, same convention as AppTopBar
        .frame(height: 56 + 28)
        .background {
            // The window hides its real title bar, so this bar stands in for it:
            // empty space here drags the window and double-clicks it the way the
            // user's "Double-click a window's title bar" setting says. The
            // catcher sits above the colour so the colour can't swallow clicks,
            // and below the buttons so they still get theirs.
            ZStack {
                DashboardDS.surf1
                TitleBarClickCatcher()
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(DashboardDS.border).frame(height: 1)
        }
    }

    // "checking…" rather than "offline" while a probe runs: right after a server
    // switch the badge used to say offline until the answer came back.
    private var statusText: String {
        if isConnected { return "connected" }
        return isChecking ? "checking…" : "offline"
    }

    private var statusColor: SwiftUI.Color {
        if isConnected { return DashboardDS.green }
        return isChecking ? DashboardDS.brass : DashboardDS.muted
    }

    // Connection dot + which server, doubling as the server-preset switcher.
    private var serverMenu: some View {
        let active = settings.activeDTServerPreset
        let serverLabel = active?.name ?? settings.dtHost
        return Menu {
            if settings.dtServerPresets.isEmpty {
                Text("No server presets yet")
            } else {
                // A Toggle is what draws the native checkmark in a macOS menu;
                // a Label's icon is dropped there.
                ForEach(settings.dtServerPresets) { preset in
                    Toggle("\(preset.name)  —  \(preset.address)", isOn: Binding(
                        get: { preset.id == active?.id },
                        set: { _ in settings.applyDTServerPreset(preset) }
                    ))
                }
            }
            Divider()
            Button("Edit Server Presets…") { onNavigate(.settings) }
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 6, height: 6)
                Text(statusText)
                    .font(TanqueDS.Font.mono(10.5))
                    .foregroundStyle(statusColor)
                Text("·").font(TanqueDS.Font.mono(10.5)).foregroundStyle(DashboardDS.muted)
                Text(serverLabel)
                    .font(TanqueDS.Font.mono(10.5))
                    .foregroundStyle(DashboardDS.muted2)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 200, alignment: .leading)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(DashboardDS.muted)
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.dashboardPlain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Draw Things server: \(settings.dtHost):\(settings.dtPort) — click to switch")
    }

    private var commandBarPill: some View {
        Button(action: onToggleCommandBar) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10, weight: .semibold))
                Text("Do anything…")
                    .font(TanqueDS.Font.mono(10.5))
                Text("⌘K")
                    .font(TanqueDS.Font.mono(9.5))
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(DashboardDS.surf2, in: RoundedRectangle(cornerRadius: 3))
            }
            .foregroundStyle(DashboardDS.muted2)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(DashboardDS.bg, in: Capsule())
            .overlay(Capsule().strokeBorder(DashboardDS.border2, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.dashboardPlain)
        .keyboardShortcut("k", modifiers: .command)
        .help("Command bar — run any action (⌘K)")
        .accessibilityLabel("Command bar")
        .accessibilityHint("Search and run any action. Shortcut Command K.")
    }

    private var breadcrumbView: some View {
        HStack(spacing: 6) {
            ForEach(Array(crumb.enumerated()), id: \.element.id) { index, segment in
                if index > 0 {
                    Text("/").font(TanqueDS.Font.mono(12)).foregroundStyle(DashboardDS.muted)
                }
                let isCurrent = index == crumb.count - 1
                if isCurrent {
                    Text(segment.label)
                        .font(TanqueDS.Font.mono(12))
                        .foregroundStyle(DashboardDS.text)
                } else {
                    Button(segment.label) { onNavigate(segment.id) }
                        .buttonStyle(.dashboardPlain)
                        .font(TanqueDS.Font.mono(12))
                        .foregroundStyle(DashboardDS.muted)
                        .help("Go to \(segment.label)")
                }
            }
        }
    }

    // Persistent nav — reachable from every mode (unlike the breadcrumb, which
    // only shows the current drill-down path). Fixes the fork-exploration gap
    // where Focus Room / Labs / Settings had no way back to Project Browser
    // without returning to the Dashboard first.
    private var persistentNavView: some View {
        HStack(spacing: 18) {
            navButton("Generate", target: .focus)
            navButton("Project Browser", target: .projects)
            navButton("Style Browser", target: .styleBrowser)
            navButton("Palettes", target: .palettes)
            navButton("Labs", target: .labs)
            navButton("Settings", target: .settings)
        }
    }

    private func navButton(_ label: String, target: DashboardMode, badge: Bool = false) -> some View {
        Button { onNavigate(target) } label: {
            HStack(spacing: 5) {
                Text(label)
                if badge { DashboardLabsBadge() }
                // Static on purpose — a repeatForever pulse leaks into layout.
                if mode != target, activity[target] != nil {
                    Circle().fill(DashboardDS.brass).frame(width: 6, height: 6)
                }
            }
            // A 14pt-tall label is a precision click. The padding makes the
            // target ~24pt; the matching negative padding outside gives the
            // space back, so nothing in the bar moves.
            .padding(.vertical, 5)
            .padding(.horizontal, 6)
        }
        .buttonStyle(.dashboardPlain)
        .help(mode != target ? (activity[target] ?? "Go to \(label)") : label)
        .padding(.vertical, -5)
        .padding(.horizontal, -6)
        .font(TanqueDS.Font.mono(12))
        .foregroundStyle(mode == target ? DashboardDS.brass : DashboardDS.muted2)
    }

}

// MARK: - Title-bar behaviour for the hidden title bar

/// Empty space in the top bar behaves like a standard title bar: drag to move
/// the window, double-click to do whatever System Settings → Desktop & Dock →
/// "Double-click a window's title bar to" says (Zoom by default).
struct TitleBarClickCatcher: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { CatcherView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class CatcherView: NSView {
        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            if event.clickCount == 2 {
                TitleBarClickCatcher.performDoubleClickAction(on: window)
            } else {
                window.performDrag(with: event)
            }
        }
    }

    static func performDoubleClickAction(on window: NSWindow) {
        let defaults = UserDefaults.standard
        let action = defaults.string(forKey: "AppleActionOnDoubleClick")
            // Older macOS stored only a minimise switch.
            ?? (defaults.bool(forKey: "AppleMiniaturizeOnDoubleClick") ? "Minimize" : "Maximize")
        switch action {
        case "Minimize": window.performMiniaturize(nil)
        case "None":     break
        default:         window.performZoom(nil)   // "Maximize" (Zoom) or "Fill"
        }
    }
}
