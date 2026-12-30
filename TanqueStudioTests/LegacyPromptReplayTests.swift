import XCTest
@testable import Tanque_Studio

@MainActor
final class LegacyPromptReplayTests: XCTestCase {

    // MARK: - Choosing the entry

    func testUsesLatestEntryNotAboveEdits() {
        let entries = [entry(at: 5, "five"), entry(at: 9, "nine"), entry(at: 0, "zero")]
        XCTAssertEqual(resolve(entries, edits: 8).positive, "five")
        XCTAssertEqual(resolve(entries, edits: 9).positive, "nine")
    }

    func testTieUsesFirstListed() {
        let entries = [entry(at: 0, "old"), entry(at: 3, "first"), entry(at: 3, "second")]
        XCTAssertEqual(resolve(entries, edits: 4).positive, "first")
    }

    func testNoUsableEntryIsEmpty() {
        for entries in [[], [entry(at: 5, "later", "later")]] {
            let result = resolve(entries, edits: 4)
            XCTAssertEqual(result.positive, "")
            XCTAssertEqual(result.negative, "")
        }
    }

    func testUnknownLineageIsEmpty() {
        let result = DTProjectDatabase.resolveLegacyPrompt(
            lineage: 2, edits: 0, history: [1: [entry(at: 0, "cat", "dog")]], pointers: [:]
        )
        XCTAssertEqual(result.positive, "")
        XCTAssertEqual(result.negative, "")
    }

    // MARK: - Pointers

    func testPointerIsFollowedOnce() {
        let history: [Int64: [DTTextHistoryEntry]] = [
            1: [entry(at: 0, "one")], 2: [entry(at: 0, "two")], 3: [entry(at: 0, "three")]
        ]
        let result = DTProjectDatabase.resolveLegacyPrompt(
            lineage: 1, edits: 0, history: history, pointers: [1: 2, 2: 3]
        )
        XCTAssertEqual(result.positive, "two")
    }

    func testPointerToMissingLineageIsEmpty() {
        let result = DTProjectDatabase.resolveLegacyPrompt(
            lineage: 1, edits: 0, history: [1: [entry(at: 0, "one")]], pointers: [1: 2]
        )
        XCTAssertEqual(result.positive, "")
    }

    // MARK: - Edit count

    func testAppliesOnlyEditsUpToCount() {
        let entries = [entry(at: 10, "", edits: [edit(0, 0, "a"), edit(1, 0, "b"), edit(2, 0, "c")])]
        XCTAssertEqual(resolve(entries, edits: 10).positive, "")
        XCTAssertEqual(resolve(entries, edits: 12).positive, "ab")
        XCTAssertEqual(resolve(entries, edits: 13).positive, "abc")
        XCTAssertEqual(resolve(entries, edits: .max).positive, "abc")
    }

    func testExtremeEditDistance() {
        let entries = [entry(at: .min, "", edits: [edit(0, 0, "a")])]
        XCTAssertEqual(resolve(entries, edits: .max).positive, "a")
        XCTAssertEqual(resolve(entries, edits: .min).positive, "")
    }

    // MARK: - Edits

    func testInsert() {
        XCTAssertEqual(replay("a cat", edit(2, 0, "big ")), "a big cat")
    }

    func testReplace() {
        XCTAssertEqual(replay("a cat sat", edit(2, 3, "horse")), "a horse sat")
    }

    func testDelete() {
        XCTAssertEqual(replay("a big cat", edit(2, 4, "")), "a cat")
    }

    func testPositiveAndNegativeAreSeparate() {
        let entries = [entry(at: 0, "cat", "blur", edits: [
            edit(0, 0, "big "), edit(0, 4, "noise", type: .negative), edit(7, 0, "s")
        ])]
        let result = resolve(entries, edits: 3)
        XCTAssertEqual(result.positive, "big cats")
        XCTAssertEqual(result.negative, "noise")
    }

    // MARK: - Bad data

    func testLocationMovesToNearestEnd() {
        XCTAssertEqual(replay("cat", edit(-4, 1, "b")), "bat")
        XCTAssertEqual(replay("cat", edit(9, 1, "s")), "cats")
        XCTAssertEqual(replay("cat", edit(.min, 0, "a ")), "a cat")
        XCTAssertEqual(replay("cat", edit(.max, .max, "s")), "cats")
    }

    func testLengthIsLimited() {
        XCTAssertEqual(replay("cat", edit(1, -2, "h")), "chat")
        XCTAssertEqual(replay("cat", edit(1, .min, "h")), "chat")
        XCTAssertEqual(replay("cat", edit(1, 50, "ow")), "cow")
        XCTAssertEqual(replay("cat", edit(1, .max, "ow")), "cow")
    }

    func testEditingEmptyText() {
        XCTAssertEqual(replay("", edit(3, 3, "cat")), "cat")
        XCTAssertEqual(replay("", edit(0, 1, "")), "")
    }

    // MARK: - Characters

    func testEmojiCountsAsOneCharacter() {
        XCTAssertEqual(replay("👩‍👩‍👧 🇫🇷 cat", edit(2, 1, "👍🏽")), "👩‍👩‍👧 👍🏽 cat")
        XCTAssertEqual(replay("👩‍👩‍👧cat", edit(0, 1, "")), "cat")
    }

    func testCombinedCharacterCountsAsOne() {
        XCTAssertEqual(replay("cafe\u{301} noir", edit(4, 0, "s")), "cafe\u{301}s noir")
    }

    func testInsertedAccentKeepsItsOwnPosition() {
        let accent = edit(1, 0, "\u{301}")
        XCTAssertEqual(replay("eb", accent), "e\u{301}b")
        XCTAssertEqual(replay("eb", accent, edit(2, 1, "x")), "e\u{301}x")
        XCTAssertEqual(replay("eb", accent, edit(1, 1, "")), "eb")
    }

    // MARK: - Helpers

    private func entry(
        at startEdits: Int64, _ positive: String, _ negative: String = "",
        edits: [DTTextModification] = []
    ) -> DTTextHistoryEntry {
        DTTextHistoryEntry(
            lineage: 1, startEdits: startEdits, startPositiveText: positive,
            startNegativeText: negative, modifications: edits
        )
    }

    private func edit(
        _ location: Int, _ length: Int, _ text: String,
        type: DTTextModification.TextType = .positive
    ) -> DTTextModification {
        DTTextModification(type: type, location: location, length: length, text: text)
    }

    private func resolve(
        _ entries: [DTTextHistoryEntry], edits: Int64
    ) -> (positive: String, negative: String) {
        DTProjectDatabase.resolveLegacyPrompt(
            lineage: 1, edits: edits, history: [1: entries], pointers: [:]
        )
    }

    /// Applies every edit to a positive starting text.
    private func replay(_ start: String, _ edits: DTTextModification...) -> String {
        resolve([entry(at: 0, start, edits: edits)], edits: Int64(edits.count)).positive
    }
}
