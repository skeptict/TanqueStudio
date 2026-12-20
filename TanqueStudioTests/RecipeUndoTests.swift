import XCTest
@testable import Tanque_Studio

/// Recipe loads and Send to Generate on the window's undo list, so Edit ▸ Undo can take
/// one back after its toast has gone.
///
/// These drive `RecipeSession.registerSwap` on a private `UndoManager` with a stand-in
/// value. Applying a real `RecipeState` goes through Randomize, which lives in the user's
/// real AppSettings, so nothing here touches a view model.
@MainActor
final class RecipeUndoTests: XCTestCase {

    /// Generate's settings, as far as the undo list can tell.
    private final class Settings {
        var value: Int
        init(_ value: Int) { self.value = value }
    }

    /// A toast's handle on its change.
    private final class Step {}

    private var manager: UndoManager!

    override func setUp() {
        super.setUp()
        manager = UndoManager()
        manager.groupsByEvent = false
    }

    override func tearDown() {
        manager = nil
        super.tearDown()
    }

    /// A load or send: the value changes, and the change goes on the list as `name`.
    private func change(_ settings: Settings, to value: Int, name: String, step: Step) {
        manager.beginUndoGrouping()
        let before = settings.value
        settings.value = value
        RecipeSession.registerSwap(on: manager, target: step, name: name, back: before,
                                   capture: { settings.value },
                                   restore: { settings.value = $0 })
        manager.endUndoGrouping()
    }

    func testEditUndoPutsBackTheSettingsAndNamesTheChange() {
        let settings = Settings(1), step = Step()
        change(settings, to: 2, name: "Send to Generate", step: step)
        XCTAssertEqual(manager.undoMenuItemTitle, "Undo Send to Generate")

        manager.undo()
        XCTAssertEqual(settings.value, 1)
        XCTAssertEqual(manager.redoMenuItemTitle, "Redo Send to Generate")
        XCTAssertFalse(manager.canUndo)
    }

    func testRedoBringsBackSettingsChangedByHandSince() {
        let settings = Settings(1), step = Step()
        change(settings, to: 2, name: "Send to Generate", step: step)
        settings.value = 3  // a hand edit: not an undo step of its own

        manager.undo()
        XCTAssertEqual(settings.value, 1, "Undo goes back to before the send")
        manager.redo()
        XCTAssertEqual(settings.value, 3, "Redo returns what was there at the Undo")
        manager.undo()
        XCTAssertEqual(settings.value, 1, "and they keep trading places")
        XCTAssertEqual(manager.redoMenuItemTitle, "Redo Send to Generate")
    }

    func testChangesUndoNewestFirst() {
        let settings = Settings(1)
        let send = Step(), load = Step()
        change(settings, to: 2, name: "Send to Generate", step: send)
        change(settings, to: 3, name: "Load Krea 2 Turbo", step: load)
        XCTAssertEqual(manager.undoActionName, "Load Krea 2 Turbo")

        manager.undo()
        XCTAssertEqual(settings.value, 2)
        XCTAssertEqual(manager.undoActionName, "Send to Generate")
        manager.undo()
        XCTAssertEqual(settings.value, 1)
    }

    func testTheToastsUndoTakesItsChangeOffTheList() {
        let settings = Settings(1)
        let send = Step(), load = Step()
        change(settings, to: 2, name: "Send to Generate", step: send)
        change(settings, to: 3, name: "Load Krea 2 Turbo", step: load)

        // The toast restores on its own, then removes its step, as `RecipeSession.undo` does.
        settings.value = 2
        manager.removeAllActions(withTarget: load)
        XCTAssertEqual(manager.undoActionName, "Send to Generate", "the load can't be undone twice")

        manager.undo()
        XCTAssertEqual(settings.value, 1)
        XCTAssertFalse(manager.canUndo)
    }

    func testRemovingAStepAlsoDropsItsRedo() {
        let settings = Settings(1), step = Step()
        change(settings, to: 2, name: "Send to Generate", step: step)
        manager.undo()
        XCTAssertTrue(manager.canRedo)

        manager.removeAllActions(withTarget: step)
        XCTAssertFalse(manager.canRedo)
    }
}
