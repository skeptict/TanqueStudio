import SwiftUI
import AppKit

/// One opening of the bar: the commands as they were when it opened.
struct CommandBarSession {
    let id = UUID()
    let commands: [StudioCommand]
    let context: CommandContext
}

/// Remembers what had keyboard focus when the bar opened, so closing it can put
/// focus back. A text field's focus is really its field editor, so the field
/// itself is what gets remembered.
final class CommandBarFocusReturn {
    private weak var responder: NSResponder?

    func save() {
        var current = NSApp.keyWindow?.firstResponder
        if let editor = current as? NSTextView, editor.isFieldEditor,
           let owner = editor.delegate as? NSResponder {
            current = owner
        }
        responder = current
    }

    func discard() { responder = nil }

    func restore() {
        guard let view = responder as? NSView else { responder = nil; return }
        responder = nil
        // After SwiftUI has removed the bar's field, or it takes focus back.
        DispatchQueue.main.async {
            view.window?.makeFirstResponder(view)
        }
    }
}

/// The ⌘K command bar: a search field over grouped, ranked commands.
/// ↑/↓ move, Return runs, Esc or a click outside closes.
struct CommandBarView: View {
    let commands: [StudioCommand]
    let context: CommandContext
    let recents: [String]
    var fallback: ((String) -> StudioCommand?)? = nil
    let onRun: (StudioCommand) -> Void
    let onClose: () -> Void

    @State private var query = ""
    @State private var selection = 0
    @FocusState private var fieldFocused: Bool
    @State private var appeared = false
    @State private var keys = CommandBarKeyMonitor()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var sections: [CommandSection] {
        CommandRanker.rank(commands, query: query, context: context, recents: recents, fallback: fallback)
    }

    var body: some View {
        let sections = self.sections
        let rows = sections.flatMap { section in section.commands.map { (section.group, $0) } }

        ZStack(alignment: .top) {
            Color.black.opacity(0.18)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: onClose)
                .accessibilityHidden(true)

            VStack(spacing: 0) {
                searchField(rows: rows)
                Rectangle().fill(DashboardDS.border2).frame(height: 1)
                results(sections: sections, rows: rows)
            }
            .frame(width: 560)
            .background(DashboardDS.bg, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(DashboardDS.border2, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .shadow(color: .black.opacity(0.18), radius: 28, y: 10)
            // A small drop-in on open; just the fade under Reduce Motion.
            .scaleEffect(appeared || reduceMotion ? 1 : 0.97, anchor: .top)
            .offset(y: appeared || reduceMotion ? 0 : -6)
            .padding(.top, 70)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Command bar")
            .accessibilityAddTraits(.isModal)
        }
        .onDisappear { keys.stop() }
        .onAppear {
            keys.start(handle)
            // Set in onAppear itself, focus is asked for before the field is in the
            // window, and whatever had it (the prompt box) keeps it.
            DispatchQueue.main.async { fieldFocused = true }
            if !reduceMotion { withAnimation(.easeOut(duration: 0.16)) { appeared = true } }
        }
        .onChange(of: query) { _, _ in selection = 0 }
    }

    // MARK: Field

    /// ↑/↓/Return/Esc. Returns true when the key was the bar's.
    private func handle(_ key: CommandBarKeyMonitor.Key) -> Bool {
        let rows = sections.flatMap { $0.commands }
        switch key {
        case .down: if !rows.isEmpty { selection = min(selection + 1, rows.count - 1) }
        case .up: selection = max(selection - 1, 0)
        case .return: if rows.indices.contains(selection) { run(rows[selection]) }
        case .escape: onClose()
        }
        return true
    }

    private func searchField(rows: [(StudioCommand.Group, StudioCommand)]) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(DashboardDS.muted)
                .accessibilityHidden(true)
            TextField("", text: $query, prompt: Text("Do anything…").foregroundStyle(DashboardDS.muted))
                .textFieldStyle(.plain)
                .font(TanqueDS.Font.mono(14))
                .foregroundStyle(DashboardDS.text)
                .focused($fieldFocused)
                .accessibilityLabel("Search commands")
                .accessibilityHint("Type to filter. Up and down arrows choose, Return runs, Escape closes.")
            Text("esc")
                .font(TanqueDS.Font.mono(10))
                .foregroundStyle(DashboardDS.muted)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(DashboardDS.border2, lineWidth: 1))
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    // MARK: Results

    @ViewBuilder
    private func results(sections: [CommandSection], rows: [(StudioCommand.Group, StudioCommand)]) -> some View {
        if rows.isEmpty {
            Text("No matching commands")
                .font(TanqueDS.Font.mono(12))
                .foregroundStyle(DashboardDS.muted)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 22)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(sections) { section in
                            Text(section.group.rawValue.uppercased())
                                .font(TanqueDS.Font.mono(9.5))
                                .tracking(1.0)
                                .foregroundStyle(DashboardDS.muted)
                                .padding(.horizontal, 16)
                                .padding(.top, 10)
                                .padding(.bottom, 4)
                                .accessibilityAddTraits(.isHeader)
                            ForEach(section.commands) { command in
                                let index = rows.firstIndex { $0.0 == section.group && $0.1.id == command.id } ?? 0
                                row(command, group: section.group, isSelected: index == selection)
                                    .id(rowID(section.group, command))
                                    .onHover { if $0 { selection = index } }
                            }
                        }
                    }
                    .padding(.bottom, 8)
                }
                .frame(maxHeight: 380)
                .fixedSize(horizontal: false, vertical: true)
                .onChange(of: selection) { _, new in
                    guard rows.indices.contains(new) else { return }
                    proxy.scrollTo(rowID(rows[new].0, rows[new].1))
                }
            }
        }
    }

    private func row(_ command: StudioCommand, group: StudioCommand.Group, isSelected: Bool) -> some View {
        Button { run(command) } label: {
            HStack(spacing: 10) {
                Image(systemName: command.symbol)
                    .font(.system(size: 12))
                    .frame(width: 18)
                    .foregroundStyle(isSelected ? DashboardDS.brass : DashboardDS.muted2)
                Text(command.title)
                    .font(TanqueDS.Font.mono(12.5))
                    .foregroundStyle(DashboardDS.text)
                    .lineLimit(1)
                if let subtitle = command.subtitle {
                    Text(subtitle)
                        .font(TanqueDS.Font.mono(10.5))
                        .foregroundStyle(DashboardDS.muted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
                if command.isChecked {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(DashboardDS.brass)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
            .background(isSelected ? DashboardDS.brassSubtle : Color.clear)
            .contentShape(Rectangle())
            .opacity(command.isEnabled ? 1 : 0.45)
        }
        .buttonStyle(.plain)
        .disabled(!command.isEnabled)
        .accessibilityLabel(accessibilityLabel(command, group: group))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func accessibilityLabel(_ command: StudioCommand, group: StudioCommand.Group) -> String {
        var parts = [command.title]
        if let subtitle = command.subtitle { parts.append(subtitle) }
        parts.append(group.rawValue)
        if command.isChecked { parts.append("current") }
        if !command.isEnabled { parts.append("unavailable") }
        return parts.joined(separator: ", ")
    }

    private func rowID(_ group: StudioCommand.Group, _ command: StudioCommand) -> String {
        "\(group.rawValue)/\(command.id)"
    }

    private func run(_ command: StudioCommand) {
        guard command.isEnabled else { return }
        onRun(command)
    }
}

/// Catches ↑/↓/Return/Esc while the bar is open. SwiftUI's `onKeyPress` on a
/// macOS TextField never sees them: the field editor takes arrows and Esc as
/// moveUp/moveDown/cancelOperation first. Keys with ⌘/⌥/⌃ held, and keys typed
/// while an input method is composing, pass through untouched.
final class CommandBarKeyMonitor {
    enum Key { case up, down, `return`, escape }
    private var monitor: Any?

    func start(_ handler: @escaping (Key) -> Bool) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.modifierFlags.isDisjoint(with: [.command, .option, .control]) else { return event }
            if let editor = event.window?.firstResponder as? NSTextView, editor.hasMarkedText() { return event }
            let key: Key
            switch event.keyCode {
            case 126: key = .up
            case 125: key = .down
            case 36, 76: key = .return
            case 53: key = .escape
            default: return event
            }
            return handler(key) ? nil : event
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    deinit { stop() }
}
