import AppKit
import Observation
import RealityKit
import SwiftUI

/// Frame rate and scene size, kept apart from the main view so two updates a
/// second do not re-evaluate the whole tab.
@MainActor
@Observable
final class DeskReadout {
    var text = ""
    private var elapsed: Float = 0
    private var frames = 0
    private var slowest: Float = 0

    /// Counts whole frames over a second. Averaging 1/dt instead reads high
    /// and jumps about, because short frames count for more than long ones.
    @available(macOS 15, *)
    func sample(_ scene: DenScene, dt: Float) {
        elapsed += dt
        frames += 1
        slowest = max(slowest, dt)
        guard elapsed >= 1 else { return }
        let fps = Int((Float(frames) / elapsed).rounded())
        let worst = Int((slowest * 1000).rounded())
        let triangles = scene.triangleCount.formatted(.number)
        text = "\(fps) fps · slowest frame \(worst) ms · \(triangles) triangles · \(scene.lightCount) lights"
        elapsed = 0
        frames = 0
        slowest = 0
    }
}

private struct DeskReadoutLabel: View {
    let readout: DeskReadout
    var body: some View {
        Text(readout.text)
            .font(TanqueDS.Font.mono(10.5))
            .foregroundStyle(DashboardDS.muted)
    }
}

/// Labs → Writing Desk: a 3D den where typing appears on a steampunk machine.
/// A spike, to find out whether writing this way is any good.
@available(macOS 15, *)
struct WritingDeskView: View {
    /// Puts a prompt into Generate and goes there.
    var onSendToGenerate: (String) -> Void = { _ in }
    /// Opens a new Style Browser set with the prompt as its subject.
    var onSendToStyleBrowser: (String) -> Void = { _ in }

    @State private var session = WritingDeskSession.shared
    @State private var assist = WritingDeskAssist.shared
    /// An Assist answer being typed onto the sheet.
    @State private var printTask: Task<Void, Never>?
    /// What is still to be typed of that answer.
    @State private var printQueue: [Character] = []
    @State private var showSettings = false
    /// The console control under the pointer, for the hand cursor and the status line.
    @State private var hoveredControl: AssistConsole.Control?
    @State private var deskSize: CGSize = .zero
    @State private var den: DenScene?
    @State private var updates: EventSubscription?
    @State private var sounds = DeskSounds()
    @State private var readout = DeskReadout()
    @State private var lookAround = false
    @State private var muted = false
    @State private var focused = false
    @State private var mood = DenScene.Mood.chiaroscuro
    @State private var paint = PaintedLookState.Style.fine
    @State private var paintedRoom = false
    @State private var missingBackdrops: [String] = []
    @State private var confirmNewSheet = false
    @FocusState private var deskFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            toolbar
            assistRow
            statusLine
            HStack(alignment: .top, spacing: 12) {
                desk
                if assist.mode == .panel {
                    WritingDeskAssistPanel(
                        assist: assist,
                        sheet: session.text,
                        onPrint: { printOnSheet($0) },
                        onSave: { session.status = assist.savePrompt($0) },
                        onSendToGenerate: { send($0, to: onSendToGenerate) },
                        onSendToStyleBrowser: { send($0, to: onSendToStyleBrowser) })
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.25), value: assist.mode)
        }
        .padding(.horizontal, 40)
        .padding(.bottom, 24)
        .confirmationDialog("Start a new sheet?", isPresented: $confirmNewSheet, titleVisibility: .visible) {
            Button("Save, then new sheet") {
                if session.save() { startNewSheet() }
                deskFocused = true
            }
            Button("Discard this sheet", role: .destructive) {
                startNewSheet()
                deskFocused = true
            }
            Button("Cancel", role: .cancel) { deskFocused = true }
        } message: {
            Text("This sheet has writing that isn't saved.")
        }
        .onAppear {
            assist.loadOperations()
            syncConsole()
        }
        .onChange(of: assist.controller.selectedOperationID) { _, _ in syncConsole() }
        .onChange(of: assist.controller.isProcessing || printTask != nil) { _, busy in
            den?.computer.console.leverHeld = busy
        }
        .onChange(of: assist.controller.resultText) { _, result in
            // On the machine, an answer types itself onto the sheet. The panel
            // shows it instead and leaves printing to its button.
            guard assist.mode == .machine, let result else { return }
            assist.controller.clearOutcome()
            printOnSheet(result)
        }
        .onChange(of: assist.controller.errorText) { _, error in
            if assist.mode == .machine, let error { session.status = "Assist failed: \(error)" }
        }
        .onDisappear {
            updateHover(nil)
            finishPrinting()
            updates?.cancel()
            updates = nil
            sounds.stop()
        }
    }

    // MARK: - Chrome

    private var toolbar: some View {
        HStack(spacing: 8) {
            Button("New sheet") {
                if session.hasUnsavedText { confirmNewSheet = true } else { startNewSheet() }
                deskFocused = true
            }
            .buttonStyle(DashboardGhostButtonStyle()).fixedSize()

            Button("Save") {
                session.save()
                deskFocused = true
            }
            .buttonStyle(DashboardPrimaryButtonStyle()).fixedSize()

            Button("Reveal in Finder") {
                session.revealInFinder()
                deskFocused = true
            }
            .buttonStyle(DashboardGhostButtonStyle()).fixedSize()

            Spacer(minLength: 16)

            Button(focused ? "Focus: on" : "Focus: off") {
                toggleFocus()
                deskFocused = true
            }
            .buttonStyle(DashboardGhostButtonStyle()).fixedSize()
            .help("Zoom in on the screen. Esc does the same.")

            Button("Light: \(mood.rawValue)") {
                mood = mood.next
                den?.mood = mood
                deskFocused = true
            }
            .buttonStyle(DashboardGhostButtonStyle()).fixedSize()

            if #available(macOS 26, *) {
                Button("Painted: \(paint.rawValue)") {
                    paint = paint.next
                    den?.paint.look = paint
                    deskFocused = true
                }
                .buttonStyle(DashboardGhostButtonStyle()).fixedSize()
            }

            Button(paintedRoom ? "Room: painted" : "Room: built") {
                paintedRoom.toggle()
                den?.paintedRoom = paintedRoom
                deskFocused = true
            }
            .buttonStyle(DashboardGhostButtonStyle()).fixedSize()
            .help("Swap the built room for one painting, room.png in the backdrops folder.")

            Button("Backdrops folder") {
                WritingDeskSession.reveal(folder: BackdropLoader.backdropsFolder)
                deskFocused = true
            }
            .buttonStyle(DashboardGhostButtonStyle()).fixedSize()

            Button("Reload") {
                den?.loadBackdrops()
                missingBackdrops = den?.missingBackdrops ?? []
                deskFocused = true
            }
            .buttonStyle(DashboardGhostButtonStyle()).fixedSize()
            .help("Read the backdrop images again.")

            Button(lookAround ? "Look around: on" : "Look around: off") {
                lookAround.toggle()
                den?.lookAround = lookAround
                deskFocused = true
            }
            .buttonStyle(DashboardGhostButtonStyle()).fixedSize()

            Button(sounds.unavailable ? "Sound: unavailable" : (muted ? "Sound: off" : "Sound: on")) {
                muted.toggle()
                sounds.muted = muted
                deskFocused = true
            }
            .buttonStyle(DashboardGhostButtonStyle()).fixedSize()
        }
    }

    private var statusLine: some View {
        HStack(spacing: 14) {
            Text(statusText)
                .font(TanqueDS.Font.mono(10.5))
                .foregroundStyle(DashboardDS.muted2)
                .lineLimit(1)
            Spacer(minLength: 8)
            DeskReadoutLabel(readout: readout)
        }
    }

    private var statusText: String {
        if let hoveredControl {
            return hoveredControl.describe(operation: assist.currentOperation?.name ?? "no operation",
                                           running: assist.controller.isProcessing || printTask != nil)
        }
        var parts: [String] = []
        if assist.controller.isProcessing {
            parts.append("Assist is working on it\u{2026}")
        } else if printTask != nil {
            parts.append("Printing the answer\u{2026}")
        } else if !session.status.isEmpty {
            parts.append(session.status)
        }
        if !missingBackdrops.isEmpty {
            parts.append("Using a plain gradient for \(missingBackdrops.joined(separator: " and "))")
        }
        if paintedRoom, den?.hasRoomPlate == false {
            parts.append("Add room.png to the backdrops folder for the painted room")
        }
        if den?.computer.screenFailed == true { parts.append("The screen could not be drawn") }
        if paint != .off, den?.paint.failed == true { parts.append("The painted look could not start") }
        if parts.isEmpty {
            parts.append(deskFocused
                ? "Type to write. Return throws a breaker. Esc zooms in and out. The lever, dial and breakers on the right run Assist."
                : "Click the desk to type.")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - The 3D view

    private var desk: some View {
        GeometryReader { geo in
            RealityView { content in
                let scene = DenScene()
                scene.computer.setText(session.text)
                scene.lookAround = lookAround
                scene.paint.look = paint
                scene.mood = mood
                scene.paintedRoom = paintedRoom
                if geo.size.height > 0 { scene.viewAspect = Float(geo.size.width / geo.size.height) }
                if focused { scene.focus(on: scene.screenViewpoint) }
                if #available(macOS 26, *) {
                    content.renderingEffects.customPostProcessing = .effect(PaintedLook(state: scene.paint))
                }
                scene.computer.onGearTick = { [sounds] in sounds.gearTick() }
                scene.onHover = { control in updateHover(control) }
                content.add(scene.root)
                updates = content.subscribe(to: SceneEvents.Update.self) { [readout] event in
                    MainActor.assumeIsolated {
                        let dt = Float(event.deltaTime)
                        scene.update(dt: dt)
                        readout.sample(scene, dt: dt)
                    }
                }
                den = scene
                deskSize = geo.size
                missingBackdrops = scene.missingBackdrops
                syncConsole()
            }
            .onChange(of: geo.size) { _, size in
                deskSize = size
                guard size.height > 0, let den else { return }
                den.viewAspect = Float(size.width / size.height)
                if focused { den.focus(on: den.screenViewpoint) }
            }
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let p):
                    guard geo.size.width > 0, geo.size.height > 0 else { return }
                    let point = Self.viewPoint(p, in: geo.size)
                    den?.pointer = point
                    den?.pointerInside = true
                case .ended:
                    den?.pointer = .zero
                    den?.pointerInside = false
                }
            }
        }
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(DashboardDS.border2, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .focusable()
        .focusEffectDisabled()
        .focused($deskFocused)
        .onKeyPress(phases: [.down, .repeat]) { handle($0) }
        .simultaneousGesture(SpatialTapGesture().onEnded { value in
            deskFocused = true
            clickDesk(at: value.location)
        })
        .onAppear { deskFocused = true }
    }

    // MARK: - Assist

    private var assistRow: some View {
        HStack(spacing: 8) {
            Text("ASSIST")
                .font(TanqueDS.Font.monoSemiBold(9.5))
                .tracking(0.6)
                .foregroundStyle(DashboardDS.muted)

            Button(assist.mode == .machine ? "Assist: on the machine" : "Assist: side panel") {
                assist.mode = assist.mode == .machine ? .panel : .machine
                deskFocused = true
            }
            .buttonStyle(DashboardGhostButtonStyle()).fixedSize()
            .help("Switch between running Assist on the machine and in a side panel.")

            if assist.mode == .machine {
                Menu {
                    ForEach(assist.operations) { op in
                        Button(op.name) { assist.controller.selectedOperationID = op.id }
                    }
                } label: {
                    Text(assist.currentOperation?.name ?? "No text operations")
                        .font(TanqueDS.Font.body)
                        .foregroundStyle(DashboardDS.text)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(DashboardDS.border, lineWidth: 1))
                .help("The Assist operation to run. These are the same operations as Generate's Assist, less the ones that need a picture.")

                Button(assist.controller.isProcessing ? "Stop" : "Run") {
                    runOnMachine()
                    deskFocused = true
                }
                .buttonStyle(DashboardPrimaryButtonStyle()).fixedSize()
                .help("Runs the operation on the sheet's \(assist.inputScope.label.lowercased()); the answer types itself below. \u{2318}Return does the same.")

                Rectangle().fill(DashboardDS.border).frame(width: 1, height: 16)

                Button("Save prompt") {
                    session.status = assist.savePrompt(assist.currentPrompt(in: session.text))
                    deskFocused = true
                }
                .buttonStyle(DashboardGhostButtonStyle()).fixedSize()
                .help("Saves the last answer, or the sheet's last paragraph, as a .txt file in your prompts folder.")

                Button("Send to Generate") {
                    send(assist.currentPrompt(in: session.text), to: onSendToGenerate)
                }
                .buttonStyle(DashboardGhostButtonStyle()).fixedSize()
                .help("Puts the last answer, or the sheet's last paragraph, into Generate's prompt.")

                Button("Send to Style Browser") {
                    send(assist.currentPrompt(in: session.text), to: onSendToStyleBrowser)
                }
                .buttonStyle(DashboardGhostButtonStyle()).fixedSize()
                .help("Opens a new Style Browser set with the last answer, or the sheet's last paragraph, as its subject.")
            }

            Spacer(minLength: 16)

            Button("Settings") { showSettings.toggle() }
                .buttonStyle(DashboardGhostButtonStyle()).fixedSize()
                .popover(isPresented: $showSettings, arrowEdge: .bottom) { settingsPopover }
        }
    }

    private var settingsPopover: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Writing Desk settings")
                .font(TanqueDS.Font.monoSemiBold(13))
                .foregroundStyle(DashboardDS.text)

            settingsRow("Assist") {
                Picker("", selection: $assist.mode) {
                    ForEach(WritingDeskAssist.Mode.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }

            settingsRow("Assist reads") {
                Picker("", selection: $assist.inputScope) {
                    ForEach(WritingDeskAssist.InputScope.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }

            settingsRow("Prompts folder") {
                HStack(spacing: 8) {
                    Text(assist.promptsFolderName ?? "Not chosen yet")
                        .font(TanqueDS.Font.mono(11.5))
                        .foregroundStyle(assist.promptsFolderName == nil ? DashboardDS.muted : DashboardDS.text)
                    Button("Choose\u{2026}") { assist.choosePromptsFolder() }
                        .buttonStyle(DashboardGhostButtonStyle()).fixedSize()
                    if assist.promptsFolderName != nil {
                        Button("Show in Finder") { assist.revealPromptsFolder() }
                            .buttonStyle(DashboardGhostButtonStyle()).fixedSize()
                    }
                }
            }

            settingsRow("LLM model") {
                LLMModelPicker(modelName: Binding(
                    get: { AppSettings.shared.llmModelName },
                    set: { AppSettings.shared.llmModelName = $0 }))
                .frame(width: 300)
            }

            Text("The model and LLM server are shared with Generate's Assist.")
                .font(TanqueDS.Font.mono(10.5))
                .foregroundStyle(DashboardDS.muted)
        }
        .padding(18)
        .frame(width: 440, alignment: .leading)
        .background(DashboardDS.surf1)
    }

    private func settingsRow<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased())
                .font(TanqueDS.Font.monoSemiBold(9.5))
                .tracking(0.6)
                .foregroundStyle(DashboardDS.muted)
            content()
        }
    }

    /// Run, or Stop while a run is going. Reads the sheet, not the panel's input.
    private func runOnMachine() {
        if assist.controller.isProcessing {
            assist.controller.stop()
            session.status = "Assist stopped"
            return
        }
        let input = WritingDeskAssist.input(from: session.text, scope: assist.inputScope)
        if let problem = assist.run(input: input) {
            session.status = problem
        } else {
            den?.computer.flipBreakers()
            sounds.breaker()
        }
    }

    /// Types an answer onto the sheet as a new paragraph, a few characters at a
    /// time, with the keys and sounds going.
    private func printOnSheet(_ answer: String) {
        let body = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        finishPrinting()
        assist.lastPrinted = body
        printQueue = Array(WritingDeskAssist.separator(before: session.text) + body)
        den?.computer.flipBreakers()
        sounds.breaker()
        // About 25 screen redraws a second, and no answer takes much over 4 s:
        // the screen image is redrawn per update, so one character a tick would
        // be slow for a long answer and heavy on the frame rate.
        let perTick = max(1, Int((Double(printQueue.count) / 100).rounded(.up)))
        printTask = Task { @MainActor in
            while !printQueue.isEmpty {
                let chunk = String(printQueue.prefix(perTick))
                printQueue.removeFirst(min(perTick, printQueue.count))
                session.append(chunk)
                den?.computer.setText(session.text)
                den?.computer.keystroke(chunk.last)
                sounds.key()
                try? await Task.sleep(for: .milliseconds(40))
                if Task.isCancelled { return }
            }
            printTask = nil
            session.status = "Printed. Save prompt or send it on."
        }
    }

    /// Puts down whatever is still to be printed, at once.
    private func finishPrinting() {
        guard printTask != nil else { return }
        printTask?.cancel()
        printTask = nil
        if !printQueue.isEmpty {
            session.append(String(printQueue))
            printQueue = []
            den?.computer.setText(session.text)
        }
    }

    private func send(_ prompt: String, to destination: (String) -> Void) {
        let prompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else {
            session.status = "Nothing to send yet"
            return
        }
        finishPrinting()
        destination(prompt)
    }

    // MARK: - The console on the desk

    /// A point in the desk view as -1...1 across and up, as the scene wants it.
    private static func viewPoint(_ p: CGPoint, in size: CGSize) -> SIMD2<Float> {
        [Float(p.x / size.width) * 2 - 1, 1 - Float(p.y / size.height) * 2]
    }

    private func clickDesk(at location: CGPoint) {
        guard deskSize.width > 0, deskSize.height > 0, let den,
              let control = den.assistControl(at: Self.viewPoint(location, in: deskSize))
        else { return }
        let console = den.computer.console
        switch control {
        case .lever:
            console.pullLever()
            sounds.breaker()
            runOnMachine()
        case .dial:
            let ops = assist.operations
            guard !ops.isEmpty else {
                session.status = "No text operations found"
                return
            }
            let i = ops.firstIndex { $0.id == assist.currentOperation?.id } ?? -1
            assist.controller.selectedOperationID = ops[(i + 1) % ops.count].id
            sounds.key()
        case .save:
            console.throwSwitch(.save)
            sounds.breaker()
            session.status = assist.savePrompt(assist.currentPrompt(in: session.text))
        case .generate:
            console.throwSwitch(.generate)
            sounds.breaker()
            send(assist.currentPrompt(in: session.text), to: onSendToGenerate)
        case .styleBrowser:
            console.throwSwitch(.styleBrowser)
            sounds.breaker()
            send(assist.currentPrompt(in: session.text), to: onSendToStyleBrowser)
        }
    }

    /// The hand cursor over a control, the arrow everywhere else.
    private func updateHover(_ control: AssistConsole.Control?) {
        guard control != hoveredControl else { return }
        if control != nil, hoveredControl == nil {
            NSCursor.pointingHand.push()
        } else if control == nil, hoveredControl != nil {
            NSCursor.pop()
        }
        hoveredControl = control
    }

    /// Puts the current operation on the console's plate and turns the dial to it.
    private func syncConsole() {
        guard let den else { return }
        let ops = assist.operations
        let index = ops.firstIndex { $0.id == assist.currentOperation?.id } ?? 0
        den.computer.console.setOperation(assist.currentOperation?.name ?? "No operations", index: index, count: ops.count)
        den.computer.console.leverHeld = assist.controller.isProcessing || printTask != nil
    }

    // MARK: - Typing

    private func handle(_ press: KeyPress) -> KeyPress.Result {
        if press.modifiers.contains(.command), press.key == .return {
            runOnMachine()
            return .handled
        }
        if press.modifiers.contains(.command) || press.modifiers.contains(.control) { return .ignored }
        // The sheet belongs to the machine while it prints an answer.
        if printTask != nil, press.key != .escape { return .handled }

        switch press.key {
        case .escape:
            toggleFocus()
            return .handled
        case .return:
            session.newline()
            den?.computer.flipBreakers()
            sounds.breaker()
        // The Delete key arrives as U+007F here, not as `.delete` (U+0008).
        case .delete, KeyEquivalent("\u{7F}"):
            session.deleteBackward()
            den?.computer.keystroke(nil)
            sounds.key()
        case .tab:
            session.append("    ")
            den?.computer.keystroke(" ")
            sounds.key()
        default:
            let typed = String(press.characters.filter(Self.isPrintable))
            guard !typed.isEmpty else { return .ignored }
            session.append(typed)
            den?.computer.keystroke(typed.last)
            sounds.key()
        }
        session.status = ""
        den?.computer.setText(session.text)
        return .handled
    }

    nonisolated private static func isPrintable(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { scalar in
            // Arrow and function keys arrive as private-use scalars.
            scalar.value >= 0x20 && scalar.value != 0x7F && !(0xF700...0xF8FF).contains(scalar.value)
        }
    }

    private func toggleFocus() {
        focused.toggle()
        den?.focus(on: focused ? den?.screenViewpoint : nil)
    }

    private func startNewSheet() {
        printTask?.cancel()
        printTask = nil
        printQueue = []
        assist.lastPrinted = nil
        session.newSheet()
        den?.computer.setText("")
        den?.computer.flipBreakers(all: true)
        sounds.breaker()
    }
}
