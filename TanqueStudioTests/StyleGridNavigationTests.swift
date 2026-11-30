import XCTest
@testable import Tanque_Studio

/// Arrow keys in the Style Browser: the grid's highlight and the preview
/// sheet's previous / next. Nothing wraps.
final class StyleGridNavigationTests: XCTestCase {

    /// Seven cards in rows of three:
    ///   a b c
    ///   d e f
    ///   g
    private let keys = ["a", "b", "c", "d", "e", "f", "g"]

    private func move(_ m: StyleGridNavigation.Move, from key: String?) -> String? {
        StyleGridNavigation.move(m, from: key, in: keys, columns: 3)
    }

    func testLeftAndRightStepOneAndStopAtTheEnds() {
        XCTAssertEqual(move(.right, from: "b"), "c")
        XCTAssertEqual(move(.right, from: "c"), "d", "right runs on into the next row")
        XCTAssertEqual(move(.left, from: "d"), "c")
        XCTAssertEqual(move(.left, from: "a"), "a")
        XCTAssertEqual(move(.right, from: "g"), "g")
    }

    func testUpAndDownMoveARow() {
        XCTAssertEqual(move(.down, from: "b"), "e")
        XCTAssertEqual(move(.up, from: "e"), "b")
        XCTAssertEqual(move(.up, from: "c"), "c", "top row stays put")
        XCTAssertEqual(move(.down, from: "g"), "g", "bottom row stays put")
    }

    func testDownIntoAShortLastRowLandsOnTheLastCard() {
        XCTAssertEqual(move(.down, from: "d"), "g")
        XCTAssertEqual(move(.down, from: "e"), "g")
        XCTAssertEqual(move(.down, from: "f"), "g")
    }

    func testNoSelectionOrAFilteredOutOneStartsAtTheFirstCard() {
        XCTAssertEqual(move(.down, from: nil), "a")
        XCTAssertEqual(move(.left, from: "gone"), "a")
        XCTAssertNil(StyleGridNavigation.move(.right, from: nil, in: [String](), columns: 3))
    }

    func testOneColumnMovesUpAndDownByOne() {
        XCTAssertEqual(StyleGridNavigation.move(.down, from: "a", in: keys, columns: 1), "b")
        XCTAssertEqual(StyleGridNavigation.move(.up, from: "b", in: keys, columns: 0), "a")
    }

    func testColumnCountMatchesTheAdaptiveGrid() {
        // n columns need n × 170 + (n − 1) × 14.
        XCTAssertEqual(StyleGridNavigation.columnCount(forWidth: 0), 1)
        XCTAssertEqual(StyleGridNavigation.columnCount(forWidth: 169), 1)
        XCTAssertEqual(StyleGridNavigation.columnCount(forWidth: 353), 1)
        XCTAssertEqual(StyleGridNavigation.columnCount(forWidth: 354), 2)
        XCTAssertEqual(StyleGridNavigation.columnCount(forWidth: 906), 5)
        XCTAssertEqual(StyleGridNavigation.columnCount(forWidth: 905), 4)
    }

    func testTheSheetsNeighboursStopAtTheEnds() {
        XCTAssertEqual(StyleGridNavigation.neighbor(of: "c", in: keys, offset: -1), "b")
        XCTAssertEqual(StyleGridNavigation.neighbor(of: "c", in: keys, offset: 1), "d")
        XCTAssertNil(StyleGridNavigation.neighbor(of: "a", in: keys, offset: -1))
        XCTAssertNil(StyleGridNavigation.neighbor(of: "g", in: keys, offset: 1))
        XCTAssertNil(StyleGridNavigation.neighbor(of: "gone", in: keys, offset: 1))
    }

    // MARK: Project Browser — the same rules over Draw Things row ids

    /// Row ids in Draw Things' order (newest first), rows of three:
    ///   90 80 70
    ///   60 50
    private let rowids: [Int64] = [90, 80, 70, 60, 50]

    func testRowIDsMoveLikeStyleKeys() {
        XCTAssertEqual(StyleGridNavigation.move(.right, from: Int64(70), in: rowids, columns: 3), 60)
        XCTAssertEqual(StyleGridNavigation.move(.down, from: Int64(80), in: rowids, columns: 3), 50)
        XCTAssertEqual(StyleGridNavigation.move(.down, from: Int64(70), in: rowids, columns: 3), 50,
                       "nothing directly below: the last card, on the next row")
        XCTAssertEqual(StyleGridNavigation.move(.up, from: Int64(50), in: rowids, columns: 3), 80)
        XCTAssertEqual(StyleGridNavigation.move(.left, from: nil, in: rowids, columns: 3), 90)
        XCTAssertEqual(StyleGridNavigation.neighbor(of: Int64(60), in: rowids, offset: -1), 70)
        XCTAssertNil(StyleGridNavigation.neighbor(of: Int64(50), in: rowids, offset: 1))
    }

    func testColumnCountForAnotherCardSize() {
        // Project Browser: 120-pt cards, 8-pt gaps — n columns need n × 120 + (n − 1) × 8.
        XCTAssertEqual(StyleGridNavigation.columnCount(forWidth: 247, minimumCardWidth: 120, spacing: 8), 1)
        XCTAssertEqual(StyleGridNavigation.columnCount(forWidth: 248, minimumCardWidth: 120, spacing: 8), 2)
        XCTAssertEqual(StyleGridNavigation.columnCount(forWidth: 376, minimumCardWidth: 120, spacing: 8), 3)
        XCTAssertEqual(StyleGridNavigation.columnCount(forWidth: 0, minimumCardWidth: 120, spacing: 8), 1)
        XCTAssertEqual(StyleGridNavigation.columnCount(forWidth: 500, minimumCardWidth: 0, spacing: 8), 1)
    }
}
