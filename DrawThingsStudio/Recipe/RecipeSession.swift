//
//  RecipeSession.swift
//  Tanque Studio
//
//  The recipe drawer's state that outlives one view: the load waiting on its diff, the
//  Undo after a Replace or a Send to Generate, and where the settings last came from.
//  Each such change also goes on the main window's undo list, so Edit ▸ Undo can take it
//  back after the toast has gone.
//
//  A drawer-level singleton (as `PatternSourceState` is) rather than new `@Published`
//  state on `GenerateViewModel`, which the render ledger shares. Nothing here persists.
//

import AppKit
import Observation

@MainActor
@Observable
final class RecipeSession {
    static let shared = RecipeSession()

    /// A load that has been worked out but not applied: the diff sheet shows it.
    struct Proposal: Identifiable {
        let id = UUID()
        /// "Load Krea 2 Turbo", "Paste Config from DT".
        let title: String
        let proposed: RecipeState
        let rows: [RecipeDiffRow]
        /// The footer's first sentence: what the load leaves alone, or what else it does.
        var note: String? = nil
        /// The toast when nothing in the config differs.
        var matchesMessage: String = "Already matches"
        /// What the drawer records as the settings' source once applied.
        let provenance: String
        /// Runs after the config is applied: Send All's prompt, Send Config's source image.
        var afterApply: (() -> Void)? = nil
        /// Whether `afterApply` replaces the prompt or the img2img source, so Undo puts
        /// those back too. Left off for loads that don't (Paste Config only flashes), so
        /// their Undo never reverts prompt typing done since.
        var replacesPromptOrSource = false
    }

    /// Where Generate's settings last came from, and what they were then. A save
    /// credits it only while the settings still match.
    struct LoadRecord {
        let provenance: String
        let state: RecipeState
    }

    /// What a Send to Generate from another screen replaces besides the settings.
    struct SentFields {
        let prompt: String
        let negativePrompt: String
        let sourceImage: NSImage?

        init(prompt: String, negativePrompt: String, sourceImage: NSImage?) {
            self.prompt = prompt
            self.negativePrompt = negativePrompt
            self.sourceImage = sourceImage
        }

        init(of vm: GenerateViewModel) {
            prompt = vm.prompt
            negativePrompt = vm.negativePrompt
            sourceImage = vm.sourceImage
        }

        func restore(to vm: GenerateViewModel) {
            vm.prompt = prompt
            vm.negativePrompt = negativePrompt
            vm.sourceImage = sourceImage
        }
    }

    struct Toast: Identifiable {
        let id = UUID()
        let message: String
        /// The settings to restore. Nil when there's nothing to undo ("Already matches").
        let undoState: RecipeState?
        let undoLoad: LoadRecord?
        /// A send's prompt and img2img source, which Undo puts back with the settings.
        var undoSent: SentFields? = nil
        /// The same change on the window's undo list. The toast's Undo takes it off, so
        /// Edit ▸ Undo can't undo it a second time.
        var step: UndoStep? = nil
    }

    /// One recipe change on the window's undo list: the handle its toast holds.
    final class UndoStep {}

    /// What undoing a recipe change puts back.
    struct RestorePoint {
        let state: RecipeState
        let load: LoadRecord?
        /// The prompt, negative prompt and img2img source, for a change that replaced them.
        let sent: SentFields?
    }

    var pending: Proposal?
    var toast: Toast?
    private(set) var lastLoad: LoadRecord?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    /// The main window's undo list, handed over by `DashboardRootView`. Nil until then,
    /// and changes made before it arrives get only the toast's Undo.
    @ObservationIgnored weak var undoManager: UndoManager?

    /// How long a toast with Undo stays up. The Replace button's VoiceOver hint says it.
    static let undoToastSeconds = 30

    private init() {}

    // MARK: Proposing

    /// Shows the diff for a load, or — when it changes nothing — says so and runs the
    /// action's other effects without asking.
    func propose(_ proposal: Proposal, vm: GenerateViewModel) {
        guard !proposal.rows.isEmpty else {
            proposal.afterApply?()
            show(Toast(message: proposal.matchesMessage, undoState: nil, undoLoad: nil))
            return
        }
        pending = proposal
    }

    /// Builds and proposes a load of `proposed` against Generate's current settings.
    func propose(title: String, proposed: RecipeState, provenance: String, vm: GenerateViewModel,
                 note: String? = nil, matchesMessage: String = "Already matches",
                 replacesPromptOrSource: Bool = false,
                 afterApply: (() -> Void)? = nil) {
        let rows = RecipeDiff.changes(from: Self.state(of: vm), to: proposed)
        propose(Proposal(title: title, proposed: proposed, rows: rows, note: note,
                         matchesMessage: matchesMessage, provenance: provenance, afterApply: afterApply,
                         replacesPromptOrSource: replacesPromptOrSource),
                vm: vm)
    }

    // MARK: Applying

    func replace(with proposal: Proposal, vm: GenerateViewModel) {
        pending = nil
        let before = RestorePoint(state: Self.state(of: vm), load: lastLoad,
                                  sent: proposal.replacesPromptOrSource ? SentFields(of: vm) : nil)
        apply(proposal.proposed, to: vm)
        lastLoad = LoadRecord(provenance: proposal.provenance, state: Self.state(of: vm))
        proposal.afterApply?()
        let n = proposal.rows.count
        // "Undo Load Krea 2 Turbo", "Undo Paste Config from DT", "Undo Send Both".
        show(Toast(message: "Replaced \(n) setting\(n == 1 ? "" : "s")",
                   undoState: before.state, undoLoad: before.load, undoSent: before.sent,
                   step: registerUndo(proposal.title, back: before, vm: vm)))
    }

    /// Records a load the drawer didn't route through `replace` (Choose Config…'s
    /// in-sheet Apply), so it gets the same Undo.
    func noteReplaced(rows: Int, previous: RecipeState, provenance: String, vm: GenerateViewModel) {
        let before = RestorePoint(state: previous, load: lastLoad, sent: nil)
        lastLoad = LoadRecord(provenance: provenance, state: Self.state(of: vm))
        show(Toast(message: "Replaced \(rows) setting\(rows == 1 ? "" : "s")",
                   undoState: before.state, undoLoad: before.load,
                   step: registerUndo("Apply Config", back: before, vm: vm)))
    }

    /// A Send to Generate from another screen (Project Browser, Story Studio, the Style
    /// Browser, Labs → Library). `send` writes into Generate at once — pressing the button
    /// was the choice, so there's no sheet on arrival — and then a toast says how many
    /// settings it replaced, with an Undo that puts back everything it changed: settings,
    /// prompt, negative prompt and img2img source.
    func noteSend(from screen: String, vm: GenerateViewModel, _ send: () -> Void) {
        let sent = SentFields(of: vm)
        let before = RestorePoint(state: Self.state(of: vm), load: lastLoad, sent: sent)
        send()
        var (toast, load) = Self.afterSend(from: screen, previous: before.state, after: Self.state(of: vm),
                                           previousLoad: before.load, sent: sent)
        lastLoad = load
        toast.step = registerUndo("Send to Generate", back: before, vm: vm)
        show(toast)
    }

    /// The toast and source record a send leaves: how many settings it replaced, and an
    /// Undo back to `previous`, the load record before it, and what `sent` holds.
    static func afterSend(from screen: String, previous: RecipeState, after: RecipeState,
                          previousLoad: LoadRecord?, sent: SentFields) -> (Toast, LoadRecord) {
        let rows = RecipeDiff.changes(from: previous, to: after).count
        return (Toast(message: sendMessage(rows: rows, screen: screen),
                      undoState: previous, undoLoad: previousLoad, undoSent: sent),
                LoadRecord(provenance: "Sent from \(screen)", state: after))
    }

    /// "Replaced 7 settings from Project Browser", or, when the settings already matched,
    /// "Sent from Story Studio · settings already matched".
    static func sendMessage(rows: Int, screen: String) -> String {
        guard rows > 0 else { return "Sent from \(screen) \u{00B7} settings already matched" }
        return "Replaced \(rows) setting\(rows == 1 ? "" : "s") from \(screen)"
    }

    /// After a saved recipe is deleted, stops naming it as where the settings came from.
    func forgetSource(_ provenance: String) {
        lastLoad = Self.record(lastLoad, afterDeleting: provenance)
    }

    static let deletedRecipeProvenance = "From a recipe since deleted"

    /// `record` with the deleted recipe's name dropped, when it's the one it names.
    static func record(_ record: LoadRecord?, afterDeleting provenance: String) -> LoadRecord? {
        guard let record, record.provenance == provenance else { return record }
        return LoadRecord(provenance: deletedRecipeProvenance, state: record.state)
    }

    /// The toast's Undo. It puts back the same things Edit ▸ Undo would, then takes the
    /// change off the window's undo list so it can't be undone twice.
    func undo(vm: GenerateViewModel) {
        guard let toast, let state = toast.undoState else { return }
        if let step = toast.step { undoManager?.removeAllActions(withTarget: step) }
        restore(RestorePoint(state: state, load: toast.undoLoad, sent: toast.undoSent), to: vm)
        dismissToast()
    }

    func dismissToast() {
        toastTask?.cancel()
        toast = nil
    }

    /// Writes a recipe state into Generate. A random-seed state with no seed yet gets
    /// one, as every other load does, so the Seed field never shows -1.
    func apply(_ state: RecipeState, to vm: GenerateViewModel) {
        var config = state.config
        if state.randomizeSeed && config.seed < 0 {
            config.seed = Int(UInt32.random(in: 0...UInt32.max))
        }
        vm.config = config
        vm.randomizeSeed = state.randomizeSeed
        if !ModelAvailability.isAvailable(config.model, in: vm.models) {
            vm.transientWarning = "Model '\(config.model)' isn't in Draw Things' model list."
        }
    }

    static func state(of vm: GenerateViewModel) -> RecipeState {
        RecipeState(config: vm.config, randomizeSeed: vm.randomizeSeed)
    }

    // MARK: Undo list

    private func restore(_ point: RestorePoint, to vm: GenerateViewModel) {
        apply(point.state, to: vm)
        point.sent?.restore(to: vm)
        lastLoad = point.load
    }

    /// Puts a change just made on the window's undo list as `name` ("Undo Send to
    /// Generate"). Undo goes back to `before`; Redo to what was there at the Undo, so
    /// settings changed by hand since the change come back with it.
    private func registerUndo(_ name: String, back before: RestorePoint,
                              vm: GenerateViewModel) -> UndoStep? {
        guard let undoManager else { return nil }
        let step = UndoStep()
        let withSent = before.sent != nil
        Self.registerSwap(on: undoManager, target: step, name: name, back: before,
                          capture: {
                              RestorePoint(state: Self.state(of: vm), load: self.lastLoad,
                                           sent: withSent ? SentFields(of: vm) : nil)
                          },
                          restore: { point in
                              self.restore(point, to: vm)
                              // Undone from the menu while its toast still shows.
                              if self.toast?.step === step { self.dismissToast() }
                          })
        return step
    }

    /// Registers one undoable change on `manager`. Undoing it captures what's there,
    /// restores `point`, and registers the way back, so Undo and Redo trade places for
    /// as long as the list keeps them. `target` is the handle that takes it off again.
    static func registerSwap<Point, Target: AnyObject>(
        on manager: UndoManager, target: Target, name: String, back point: Point,
        capture: @escaping () -> Point, restore: @escaping (Point) -> Void
    ) {
        manager.registerUndo(withTarget: target) { [weak manager] target in
            guard let manager else { return }
            let now = capture()
            restore(point)
            registerSwap(on: manager, target: target, name: name, back: now,
                         capture: capture, restore: restore)
        }
        manager.setActionName(name)
    }

    // MARK: Toast

    private func show(_ toast: Toast) {
        toastTask?.cancel()
        self.toast = toast
        let id = toast.id
        // Long enough to read and reach for Undo; a hover keeps nothing alive, so it
        // errs long. After it goes, Edit ▸ Undo still takes the change back.
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(toast.undoState == nil ? 2.5 : Double(Self.undoToastSeconds)))
            guard !Task.isCancelled, let self, self.toast?.id == id else { return }
            self.toast = nil
        }
    }
}
