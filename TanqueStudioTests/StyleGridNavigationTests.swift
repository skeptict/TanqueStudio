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
        XCTAssertNil(StyleGridNavigation.move(.right, from: nil, in: [], columns: 3))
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
}
