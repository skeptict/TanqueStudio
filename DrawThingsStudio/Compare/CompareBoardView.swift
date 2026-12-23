import SwiftUI
import AppKit

// MARK: - Compare board
//
// The overlay itself (Docs/compare-board-spec.md): opens over whatever screen sent the
// images, Esc returns there. Grid lays the images out by what differs; Pinned keeps the
// order they came in; A / B flips two in place. Zoom and pan are shared by every image.

struct CompareBoardView: View {
    @Bindable var session: CompareSession
    let onClose: () -> Void
    /// Send to Generate: the image's settings, prompt and seed.
    let onSend: (CompareItem) -> Void
    /// More like this: the image's settings with a new seed and Renders 4.
    let onMore: (CompareItem) -> Void
    /// Delete rejected, after the confirm: the gallery images to delete.
    let onDelete: ([CompareItem]) -> Void

    @State private var keys = CompareKeyMonitor()
    @State private var confirmingDelete = false
    @State private var pinchBase: CGFloat?
    @State private var dragBase: CGSize?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: onClose)
                .accessibilityHidden(true)

            VStack(spacing: 0) {
                header
                summary
                Rectangle().fill(DashboardDS.border).frame(height: 1)
                board
                Rectangle().fill(DashboardDS.border).frame(height: 1)
                footer
            }
            .background(DashboardDS.bg, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(DashboardDS.border2, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .shadow(color: .black.opacity(0.2), radius: 28, y: 10)
            .padding(18)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Compare board")
            .accessibilityAddTraits(.isModal)
        }
        .onAppear {
            keys.start(handle)
            // Whatever had focus behind the board (the prompt box) would otherwise keep a
            // blinking caret under it.
            NSApp.keyWindow?.makeFirstResponder(nil)
        }
        .onDisappear { keys.stop() }
        .task(id: session.id) { await loadImages() }
        .confirmationDialog(deleteTitle, isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                let doomed = session.rejects.compactMap { session.item($0) }.filter { $0.galleryID != nil }
                onDelete(doomed)
                session.remove(Set(doomed.map(\.id)))
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("They will be removed from the gallery and deleted from disk.")
        }
    }

    private var deleteTitle: String {
        let n = session.rejects.filter { session.item($0)?.galleryID != nil }.count
        return "Delete \(n) rejected image\(n == 1 ? "" : "s")?"
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 12) {
            Text("Compare")
                .font(TanqueDS.Font.mono(13, weight: .semibold))
                .foregroundStyle(DashboardDS.text)
            Text("\(session.items.count) images \u{00B7} from the \(session.source)")
                .font(TanqueDS.Font.mono(11))
                .foregroundStyle(DashboardDS.muted)
            Rectangle().fill(DashboardDS.border2).frame(width: 1, height: 18)
            HStack(spacing: 4) {
                ForEach(CompareSession.Mode.allCases) { mode in
                    chip(mode.rawValue, on: session.mode == mode) {
                        session.mode = mode
                        session.showingB = false
                    }
                    .accessibilityAddTraits(session.mode == mode ? .isSelected : [])
                }
            }
            Spacer(minLength: 12)
            Text("Zoom")
                .font(TanqueDS.Font.mono(11))
                .foregroundStyle(DashboardDS.muted)
            Slider(value: Binding(get: { session.scale }, set: { session.scale = $0 }), in: 1...4)
                .frame(width: 120)
                .tint(DashboardDS.brass)
                .accessibilityLabel("Synced zoom")
                .accessibilityValue("\(Int(session.scale * 100)) percent")
            Button {
                session.scale = 1
                session.offset = .zero
            } label: {
                Text("\(Int(session.scale * 100))%")
                    .font(TanqueDS.Font.mono(11))
                    .monospacedDigit()
                    .foregroundStyle(DashboardDS.muted2)
                    .frame(width: 42, alignment: .trailing)
            }
            .buttonStyle(.plain)
            .help("Reset zoom to 100% (pinch zooms, drag pans, double-click resets)")
            Button(action: onClose) {
                Text(session.mode == .ab ? "Close \u{00D7}" : "Esc \u{00D7}")
                    .font(TanqueDS.Font.mono(11))
                    .foregroundStyle(DashboardDS.muted2)
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(DashboardDS.border2, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close Compare")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(DashboardDS.surf1)
    }

    private func chip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(TanqueDS.Font.mono(11))
                .foregroundStyle(on ? DashboardDS.brass : DashboardDS.muted2)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(on ? DashboardDS.brassSubtle : DashboardDS.surf2, in: Capsule())
                .overlay(Capsule().strokeBorder(on ? DashboardDS.brass : DashboardDS.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: What differs

    private var summary: some View {
        HStack(spacing: 6) {
            Text(arrangement)
                .foregroundStyle(DashboardDS.text)
            if !session.layout.common.isEmpty {
                Text("\u{00B7} same for all: \(session.layout.common.joined(separator: ", "))")
                    .foregroundStyle(DashboardDS.muted)
            }
            Spacer(minLength: 0)
        }
        .font(TanqueDS.Font.mono(11))
        .lineLimit(1)
        .truncationMode(.tail)
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background(DashboardDS.surf1.opacity(0.55))
    }

    private func label(for key: String) -> String {
        if key == "tag" { return session.items.lazy.compactMap(\.tag).first?.kind.lowercased() ?? "image" }
        return key == "prompt" ? "prompt" : (RecipeCatalog.item(id: key)?.label.lowercased() ?? key)
    }

    private var arrangement: String {
        switch session.mode {
        case .pinned:
            return "In the order they were chosen"
        case .ab:
            return session.picks.count >= 2
                ? "A / B flips your first two picks in place"
                : "A / B flips the selected image and the next \u{00B7} pick two to choose the pair"
        case .grid:
            switch session.layout.shape {
            case .grid(let c, let r): return "Laid out by \(label(for: c)) across \u{00D7} \(label(for: r)) down"
            case .row(let k): return "Laid out by \(label(for: k))"
            case .free:
                let v = session.layout.varying.map { $0.lowercased() }
                return v.isEmpty ? "Nothing in the settings differs"
                    : "No full grid \u{00B7} \(v.joined(separator: ", ")) vary"
            }
        }
    }

    // MARK: Board

    private static let labelHeight: CGFloat = 30
    private static let gap: CGFloat = 10

    @ViewBuilder
    private var board: some View {
        GeometryReader { geo in
            Group {
                if session.mode == .ab {
                    abView(in: geo.size)
                } else {
                    gridView(in: geo.size)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .padding(16)
        .background(DashboardDS.surf2.opacity(0.45))
    }

    private func gridView(in size: CGSize) -> some View {
        let order = session.order
        let cols = max(session.columns, 1)
        let rows = max((order.count + cols - 1) / cols, 1)
        let colHeads = session.columnHeads
        let rowHeads = session.rowHeads
        let headW: CGFloat = rowHeads.isEmpty ? 0 : 92
        let headH: CGFloat = colHeads.isEmpty ? 0 : 20
        let gap = Self.gap
        let byW = (size.width - headW - gap * CGFloat(cols - 1)) / CGFloat(cols)
        let byH = (size.height - headH - CGFloat(rows) * (Self.labelHeight + gap)) / CGFloat(rows)
        let side = max(min(byW, byH), 60)

        return ScrollView([.horizontal, .vertical]) {
            VStack(alignment: .leading, spacing: gap) {
                if !colHeads.isEmpty {
                    HStack(spacing: gap) {
                        if headW > 0 { Color.clear.frame(width: headW, height: 1) }
                        ForEach(Array(colHeads.enumerated()), id: \.offset) { _, h in
                            Text(h).frame(width: side)
                        }
                    }
                    .font(TanqueDS.Font.mono(11))
                    .foregroundStyle(DashboardDS.muted2)
                    .frame(height: headH)
                }
                ForEach(0..<rows, id: \.self) { r in
                    HStack(alignment: .top, spacing: gap) {
                        if headW > 0 {
                            Text(rowHeads.indices.contains(r) ? rowHeads[r] : "")
                                .font(TanqueDS.Font.mono(11))
                                .foregroundStyle(DashboardDS.muted2)
                                .frame(width: headW, height: side, alignment: .leading)
                        }
                        ForEach(order[(r * cols)..<min(r * cols + cols, order.count)], id: \.self) { id in
                            cell(id, side: side)
                        }
                    }
                }
            }
            .frame(minWidth: size.width, minHeight: size.height, alignment: .center)
        }
        .scrollDisabled(side > 60)
    }

    private func cell(_ id: UUID, side: CGFloat) -> some View {
        let selected = session.selection == id
        let mark = session.marks[id]
        return VStack(alignment: .leading, spacing: 4) {
            tile(id, side: side)
                .opacity(mark == .reject ? 0.35 : 1)
                .overlay(RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(selected ? DashboardDS.brass : DashboardDS.border, lineWidth: selected ? 2.5 : 1))
                .overlay(alignment: .topLeading) { markBadge(mark) }
                .contentShape(Rectangle())
                .onTapGesture { session.selection = id }
                .accessibilityElement()
                .accessibilityLabel(accessibilityLabel(id))
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { session.selection = id }
            HStack(spacing: 6) {
                Text(session.layout.labels[id] ?? "")
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(DashboardDS.text)
                    .help(session.layout.labels[id] ?? "")
                Spacer(minLength: 0)
                markButton("P", active: mark == .pick, help: "Pick (P)") { session.mark(id, .pick) }
                markButton("X", active: mark == .reject, help: "Reject (X)") { session.mark(id, .reject) }
            }
            .font(TanqueDS.Font.mono(10.5))
            .frame(width: side, height: Self.labelHeight)
        }
    }

    private func accessibilityLabel(_ id: UUID) -> String {
        var parts = [session.layout.labels[id].flatMap { $0.isEmpty ? nil : $0 } ?? "Image"]
        switch session.marks[id] {
        case .pick: parts.append("picked")
        case .reject: parts.append("rejected")
        case nil: break
        }
        return parts.joined(separator: ", ")
    }

    private func markButton(_ title: String, active: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(TanqueDS.Font.mono(10, weight: .semibold))
                .foregroundStyle(active ? DashboardDS.onBrass : DashboardDS.muted2)
                .frame(width: 20, height: 18)
                .background(active ? (title == "X" ? DashboardDS.red : DashboardDS.green) : DashboardDS.surf2,
                            in: RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    @ViewBuilder
    private func markBadge(_ mark: CompareSession.Mark?) -> some View {
        if let mark {
            Text(mark == .pick ? "PICK" : "REJECTED")
                .font(TanqueDS.Font.mono(9, weight: .semibold))
                .foregroundStyle(DashboardDS.onBrass)
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(mark == .pick ? DashboardDS.green : DashboardDS.red, in: RoundedRectangle(cornerRadius: 3))
                .padding(6)
                .accessibilityHidden(true)
        }
    }

    /// One image, square, fitted, with the shared zoom and pan. Pan is kept as a fraction
    /// of the tile, so a grid tile and the larger A / B tile show the same spot.
    private func tile(_ id: UUID, side: CGFloat) -> some View {
        let image = session.images[id] ?? session.item(id)?.thumbnail
        return ZStack {
            DashboardDS.surf3
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .scaleEffect(session.scale)
                    .offset(x: session.offset.width * side, y: session.offset.height * side)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .gesture(panGesture(side: side))
        .simultaneousGesture(pinchGesture)
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            session.scale = 1
            session.offset = .zero
        })
    }

    private func panGesture(side: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { v in
                guard session.scale > 1.01 else { return }
                let base = dragBase ?? session.offset
                dragBase = base
                session.offset = CGSize(width: base.width + v.translation.width / side,
                                        height: base.height + v.translation.height / side)
            }
            .onEnded { _ in dragBase = nil }
    }

    private var pinchGesture: some Gesture {
        MagnifyGesture()
            .onChanged { v in
                let base = pinchBase ?? session.scale
                pinchBase = base
                session.scale = min(max(base * v.magnification, 1), 4)
            }
            .onEnded { _ in
                pinchBase = nil
                if session.scale <= 1.01 { session.offset = .zero }
            }
    }

    private func abView(in size: CGSize) -> some View {
        let side = max(min(size.width, size.height - 56), 80)
        return VStack(spacing: 10) {
            if let shown = session.abShown {
                tile(shown, side: side)
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(DashboardDS.brass, lineWidth: 2.5))
                    .overlay(alignment: .topLeading) { markBadge(session.marks[shown]) }
                    .contentShape(Rectangle())
                    .onTapGesture { session.showingB.toggle() }
                HStack(spacing: 10) {
                    Text(session.showingB ? "B" : "A")
                        .font(TanqueDS.Font.mono(13, weight: .semibold))
                    Text(session.abLabels[shown].flatMap { $0.isEmpty ? nil : $0 } ?? "same settings")
                        .font(TanqueDS.Font.mono(12))
                        .lineLimit(1)
                    Button("Flip (Space)") { session.showingB.toggle() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Button("Back to \(session.modeBeforeAB.rawValue) (Esc)") { session.leaveAB() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .foregroundStyle(DashboardDS.text)
            } else {
                Text("A / B needs two images.")
                    .font(TanqueDS.Font.mono(12))
                    .foregroundStyle(DashboardDS.muted)
                Button("Back to \(session.modeBeforeAB.rawValue) (Esc)") { session.leaveAB() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Footer

    private var footer: some View {
        let picks = session.picks.count, rejects = session.rejects.count
        let deletable = session.rejects.contains { session.item($0)?.galleryID != nil }
        let target = session.target.flatMap { session.item($0) }
        return HStack(spacing: 12) {
            Text("\(picks) picked \u{00B7} \(rejects) rejected")
                .foregroundStyle(DashboardDS.text)
            Text("arrows move \u{00B7} P pick \u{00B7} X reject \u{00B7} Space A/B \u{00B7} M more \u{00B7} \u{21A9} send")
                .foregroundStyle(DashboardDS.muted)
                .lineLimit(1)
            Spacer(minLength: 8)
            // Only gallery images can be deleted from here; a style set's can't.
            if session.items.contains(where: { $0.galleryID != nil }) {
                Button("Delete Rejected\u{2026}") { confirmingDelete = true }
                    .buttonStyle(.bordered)
                    .tint(DashboardDS.red)
                    .disabled(!deletable)
                    .help("Delete the rejected images from the gallery. Asks first.")
            }
            Button("More Like This") { if let target { onMore(target) } }
                .buttonStyle(.bordered)
                .disabled(target == nil)
                .help("Load this image\u{2019}s settings into Generate with a new seed and Renders 4. You press Generate. (M)")
            Button("Send to Generate") { if let target { onSend(target) } }
                .buttonStyle(.borderedProminent)
                .tint(DashboardDS.brass)
                .disabled(target == nil)
                .help("Load this image\u{2019}s settings, prompt and seed into Generate. (Return)")
        }
        .font(TanqueDS.Font.mono(11))
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(DashboardDS.surf1)
    }

    // MARK: Keys

    private func handle(_ key: CompareKeyMonitor.Key) -> Bool {
        guard !confirmingDelete else { return false }
        switch key {
        case .left, .right:
            if session.mode == .ab { session.showingB.toggle() } else { session.move(key == .left ? .left : .right) }
        case .up: if session.mode != .ab { session.move(.up) }
        case .down: if session.mode != .ab { session.move(.down) }
        case .space: if session.mode == .ab { session.showingB.toggle() } else { session.mode = .ab }
        case .pick: session.mark(session.target, .pick)
        case .reject: session.mark(session.target, .reject)
        case .more: if let t = session.target.flatMap({ session.item($0) }) { onMore(t) }
        case .send: if let t = session.target.flatMap({ session.item($0) }) { onSend(t) }
        case .escape: if !session.leaveAB() { onClose() }
        }
        return true
    }

    // MARK: Loading

    /// Full-size images, one at a time, through the gallery's folder grant: Generate's
    /// folder is often outside the app's container. The thumbnail shows until each loads.
    private func loadImages() async {
        for item in session.items where session.images[item.id] == nil {
            if Task.isCancelled { return }
            // Never `reauthorizeFolder` here: that opens a folder picker, and opening the
            // board must not. An image that can't be read keeps its thumbnail.
            if let data = try? ImageFolderAccess.readData(at: item.url), let image = NSImage(data: data) {
                session.images[item.id] = image
            }
            await Task.yield()
        }
    }
}

/// The board's keys while it's open. Like the command bar's monitor: a local monitor sees
/// them before any text field behind the board can. Keys with ⌘/⌥/⌃ pass through, so the
/// menus still work. (⌘K itself does nothing while the board is open.)
final class CompareKeyMonitor {
    enum Key { case left, right, up, down, space, pick, reject, more, send, escape }
    private var monitor: Any?

    func start(_ handler: @escaping (Key) -> Bool) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.modifierFlags.isDisjoint(with: [.command, .option, .control]) else { return event }
            let key: Key
            switch event.keyCode {
            case 123: key = .left
            case 124: key = .right
            case 125: key = .down
            case 126: key = .up
            case 49: key = .space
            case 36, 76: key = .send
            case 53: key = .escape
            default:
                switch event.charactersIgnoringModifiers?.lowercased() {
                case "p": key = .pick
                case "x": key = .reject
                case "m": key = .more
                default: return event
                }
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

/// The number on an image ⌘-clicked for Compare, in the order chosen.
struct CompareNumberBadge: View {
    let number: Int

    var body: some View {
        Text("\(number)")
            .font(TanqueDS.Font.mono(9, weight: .semibold))
            .foregroundStyle(DashboardDS.onBrass)
            .frame(minWidth: 16, minHeight: 16)
            .background(DashboardDS.brass, in: Circle())
            .accessibilityLabel("Chosen for Compare, \(number)")
    }
}
