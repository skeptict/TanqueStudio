import XCTest
@testable import Tanque_Studio

/// The Compare board's state: selection, marks, A / B, removing (Docs/compare-board-spec.md).
@MainActor
final class CompareSessionTests: XCTestCase {

    private func item(seed: Int, strength: Double = 1, galleryID: UUID? = nil) -> CompareItem {
        var meta = PNGMetadata()
        meta.prompt = "a lighthouse at dusk"
        meta.model = "krea_2_turbo_q6p.ckpt"
        meta.width = 1024
        meta.height = 1024
        meta.steps = 8
        meta.seed = seed
        meta.strength = strength
        let id = UUID()
        return CompareItem(id: id, url: URL(fileURLWithPath: "/tmp/\(id).png"), thumbnail: nil,
                           metadata: meta, galleryID: galleryID)
    }

    /// 2 × 2 of seed by strength: arrows walk the grid and stop at its edges.
    func testArrowsWalkTheGridAndStopAtTheEdges() {
        let items = [1, 2].flatMap { seed in [0.8, 0.9].map { item(seed: seed, strength: $0) } }
        let s = CompareSession(items: items, source: "filmstrip")
        XCTAssertEqual(s.columns, 2)
        let order = s.order
        XCTAssertEqual(s.selection, order[0])
        s.move(.left); XCTAssertEqual(s.selection, order[0])
        s.move(.up); XCTAssertEqual(s.selection, order[0])
        s.move(.right); XCTAssertEqual(s.selection, order[1])
        s.move(.down); XCTAssertEqual(s.selection, order[3])
        s.move(.down); XCTAssertEqual(s.selection, order[3])
    }

    /// Pressing the same mark again clears it; the other mark replaces it.
    func testMarksToggleAndReplace() {
        let s = CompareSession(items: [item(seed: 1), item(seed: 2)], source: "filmstrip")
        let id = s.order[0]
        s.mark(id, .pick); XCTAssertEqual(s.picks, [id])
        s.mark(id, .reject); XCTAssertEqual(s.picks, []); XCTAssertEqual(s.rejects, [id])
        s.mark(id, .reject); XCTAssertEqual(s.rejects, [])
    }

    /// A / B flips the first two picks; with fewer, the selected image and its neighbour.
    func testABPairPrefersPicks() {
        let s = CompareSession(items: [1, 2, 3].map { item(seed: $0) }, source: "filmstrip")
        let o = s.order
        XCTAssertEqual(s.abPair?.a, o[0]); XCTAssertEqual(s.abPair?.b, o[1])
        s.selection = o[2]
        XCTAssertEqual(s.abPair?.a, o[1]); XCTAssertEqual(s.abPair?.b, o[2])
        s.mark(o[2], .pick); s.mark(o[0], .pick)
        XCTAssertEqual(s.abPair?.a, o[0]); XCTAssertEqual(s.abPair?.b, o[2])
        s.mode = .ab
        s.showingB = true
        XCTAssertEqual(s.target, o[2], "Send acts on the image A / B is showing")
    }

    /// Esc in A / B goes back to the layout it was opened from, keeping your marks; anywhere
    /// else there is nothing to go back to, so the board closes.
    func testLeavingABReturnsToTheEarlierLayout() {
        let s = CompareSession(items: [1, 2].map { item(seed: $0) }, source: "filmstrip")
        XCTAssertFalse(s.leaveAB())
        s.mode = .pinned
        s.mode = .ab
        s.mode = .ab
        s.mark(s.abShown, .pick)
        s.showingB = true
        XCTAssertTrue(s.leaveAB())
        XCTAssertEqual(s.mode, .pinned)
        XCTAssertFalse(s.showingB)
        XCTAssertEqual(s.picks.count, 1)
        XCTAssertFalse(s.leaveAB(), "a second Esc closes the board")
    }

    /// A / B labels only what differs between the two, not across the whole board.
    func testABLabelsComparesOnlyThePair() {
        let a = item(seed: 1), b = item(seed: 2), c = item(seed: 3, strength: 0.5)
        let s = CompareSession(items: [a, b, c], source: "filmstrip")
        s.mark(a.id, .pick); s.mark(b.id, .pick)
        XCTAssertEqual(s.abLabels[a.id], "seed 1")
        XCTAssertEqual(s.abLabels[b.id], "seed 2")
    }

    /// Removing images (after Delete rejected) lays the rest out again and moves a
    /// selection that went with them.
    func testRemoveRelaysOutAndMovesSelection() {
        let s = CompareSession(items: [1, 2, 3].map { item(seed: $0) }, source: "filmstrip")
        let gone = s.order[0]
        s.mark(gone, .reject)
        s.remove([gone])
        XCTAssertEqual(s.items.count, 2)
        XCTAssertEqual(s.rejects, [])
        XCTAssertFalse(s.order.contains(gone))
        XCTAssertEqual(s.selection, s.order.first)
        XCTAssertEqual(s.layout.shape, .row(key: "seed"))
    }

    /// Send locks the image's own seed, whatever Randomize says in Generate.
    func testSendLocksTheImagesSeed() {
        let i = item(seed: 4242)
        var current = DrawThingsGenerationConfig()
        current.seed = 1
        let state = i.sendState(current: RecipeState(config: current, randomizeSeed: true))
        XCTAssertEqual(state.config.seed, 4242)
        XCTAssertFalse(state.randomizeSeed)
        XCTAssertEqual(state.config.model, "krea_2_turbo_q6p.ckpt")
    }
}
