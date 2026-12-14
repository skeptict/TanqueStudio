import XCTest
import RealityKit
@testable import Tanque_Studio

/// The parts of Writing Desk Assist that decide what is read, printed and saved.
@MainActor
final class WritingDeskAssistTests: XCTestCase {

    // MARK: - What a run reads

    func testLastParagraphIsTextAfterLastBlankLine() {
        let sheet = "notes up here\nmore notes\n\na red fox\nin snow"
        XCTAssertEqual(WritingDeskAssist.lastParagraph(of: sheet), "a red fox\nin snow")
    }

    func testLastParagraphIgnoresTrailingBlankLines() {
        XCTAssertEqual(WritingDeskAssist.lastParagraph(of: "first\n\nsecond\n\n\n"), "second")
    }

    func testLastParagraphTreatsWhitespaceOnlyLinesAsBlank() {
        XCTAssertEqual(WritingDeskAssist.lastParagraph(of: "first\n   \nsecond"), "second")
    }

    func testLastParagraphOfOneParagraphIsAllOfIt() {
        XCTAssertEqual(WritingDeskAssist.lastParagraph(of: "just one line"), "just one line")
        XCTAssertEqual(WritingDeskAssist.lastParagraph(of: ""), "")
    }

    func testWholeSheetScopeReadsEverything() {
        let sheet = "\none\n\ntwo\n"
        XCTAssertEqual(WritingDeskAssist.input(from: sheet, scope: .wholeSheet), "one\n\ntwo")
        XCTAssertEqual(WritingDeskAssist.input(from: sheet, scope: .lastParagraph), "two")
    }

    // MARK: - Printing an answer

    func testAnswerStartsANewParagraph() {
        XCTAssertEqual(WritingDeskAssist.separator(before: ""), "")
        XCTAssertEqual(WritingDeskAssist.separator(before: "text"), "\n\n")
        XCTAssertEqual(WritingDeskAssist.separator(before: "text\n"), "\n")
        XCTAssertEqual(WritingDeskAssist.separator(before: "text\n\n"), "")
    }

    func testCurrentPromptIsTheWholePrintedAnswerEvenAcrossParagraphs() {
        let assist = WritingDeskAssist(defaults: Self.scratchDefaults())
        let answer = "a fox, first paragraph\n\nand a second paragraph"
        assist.lastPrinted = answer
        XCTAssertEqual(assist.currentPrompt(in: "my idea\n\n" + answer + "\n"), answer)
    }

    func testCurrentPromptFallsBackOnceTheSheetMovesOn() {
        let assist = WritingDeskAssist(defaults: Self.scratchDefaults())
        assist.lastPrinted = "the answer"
        XCTAssertEqual(assist.currentPrompt(in: "the answer\n\nsomething new"), "something new")
    }

    // MARK: - Saving

    func testFileNameUsesFirstWordsAndTime() {
        let date = Date(timeIntervalSince1970: 0)
        let name = WritingDeskAssist.fileName(for: "A Red Fox, in the snow at dusk — cinematic", date: date)
        XCTAssertTrue(name.hasPrefix("a-red-fox-in-the-snow-"), name)
        XCTAssertTrue(name.hasSuffix(".txt"), name)
        XCTAssertFalse(name.contains("dusk"), "only the first six words: \(name)")
    }

    func testFileNameFallsBackWhenNoWords() {
        let name = WritingDeskAssist.fileName(for: "— … !!", date: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(name.hasPrefix("prompt-"), name)
    }

    func testFileNameIsCappedAndHasNoTrailingDash() {
        let long = String(repeating: "abcdefghij", count: 10)
        let name = WritingDeskAssist.fileName(for: long, date: Date(timeIntervalSince1970: 0))
        let stem = name.components(separatedBy: "-").first ?? ""
        XCTAssertLessThanOrEqual(stem.count, 48)
    }

    // MARK: - Settings

    func testModeAndScopePersist() {
        let defaults = Self.scratchDefaults()
        let assist = WritingDeskAssist(defaults: defaults)
        XCTAssertEqual(assist.mode, .machine)
        XCTAssertEqual(assist.inputScope, .lastParagraph)
        assist.mode = .panel
        assist.inputScope = .wholeSheet
        let again = WritingDeskAssist(defaults: defaults)
        XCTAssertEqual(again.mode, .panel)
        XCTAssertEqual(again.inputScope, .wholeSheet)
    }

    // MARK: - Clicking the console

    @available(macOS 15, *)
    func testRayHitsBoxInFrontAndMissesBesideOrBehind() {
        let lo = SIMD3<Float>(-0.1, -0.1, -1.1), hi = SIMD3<Float>(0.1, 0.1, -0.9)
        let t = AssistConsole.hit(origin: .zero, direction: [0, 0, -1], min: lo, max: hi)
        XCTAssertEqual(t ?? -1, 0.9, accuracy: 0.0001)
        XCTAssertNil(AssistConsole.hit(origin: .zero, direction: simd_normalize([1, 0, -1]), min: lo, max: hi))
        XCTAssertNil(AssistConsole.hit(origin: .zero, direction: [0, 0, 1], min: lo, max: hi), "box is behind")
    }

    /// Aim at the middle of each control from the seat and from the close-up;
    /// the pick must name that control.
    @available(macOS 15, *)
    func testPickingFindsEachControlFromTheSeatAndTheCloseUp() throws {
        let scene = DenScene()
        scene.viewAspect = 2.4
        for focused in [false, true] {
            scene.focus(on: focused ? scene.screenViewpoint : nil)
            for _ in 0..<120 { scene.update(dt: 1.0 / 60) }   // let the camera arrive
            for control in AssistConsole.Control.allCases {
                let centre = try XCTUnwrap(scene.computer.console.centre(of: control))
                let point = try XCTUnwrap(scene.viewPoint(of: centre), "\(control) behind the camera")
                XCTAssertTrue(abs(point.x) <= 1 && abs(point.y) <= 1, "\(control) out of view (focused \(focused)): \(point)")
                XCTAssertEqual(scene.assistControl(at: point), control, "focused \(focused)")
            }
        }
    }

    /// The close-up frames the screen tightly; every control and plate must
    /// still be whole in it, in narrow and wide windows.
    @available(macOS 15, *)
    func testCloseUpKeepsEveryControlAndPlateWhole() throws {
        for aspect: Float in [1.3, 1.8, 2.4] {
            let scene = DenScene()
            scene.viewAspect = aspect
            scene.computer.console.setOperation("Make Photorealistic", index: 1, count: 5)
            scene.focus(on: scene.screenViewpoint)
            for _ in 0..<120 { scene.update(dt: 1.0 / 60) }
            let box = scene.computer.console.framingBounds
            var points: [SIMD3<Float>] = scene.computer.console.plateCorners.flatMap { $0 }
            for x in [box.min.x, box.max.x] { for y in [box.min.y, box.max.y] { for z in [box.min.z, box.max.z] {
                points.append([x, y, z])
            } } }
            for world in points {
                let point = try XCTUnwrap(scene.viewPoint(of: world))
                XCTAssertTrue(abs(point.x) <= 1 && abs(point.y) <= 1, "aspect \(aspect): \(world) cut off at \(point)")
            }
        }
    }

    /// Every plate must read whole (the dial's nameplate, RUN and the breaker
    /// tags): no breaker stem or knob may stand between the eye and any part
    /// of one, from the seat or close up.
    @available(macOS 15, *)
    func testBreakersDoNotHideAnyPlate() throws {
        let scene = DenScene()
        scene.viewAspect = 1.8
        scene.computer.console.setOperation("Enhance Details & Flair", index: 2, count: 5)
        for focused in [false, true] {
            scene.focus(on: focused ? scene.screenViewpoint : nil)
            for _ in 0..<120 { scene.update(dt: 1.0 / 60) }
            let eye = scene.eyePosition
            let plates = scene.computer.console.plateCorners
            XCTAssertEqual(plates.count, 5, "the nameplate, RUN and three breaker tags")
            for (n, corners) in plates.enumerated() {
                // A grid over the plate, corners included.
                for u in stride(from: Float(0), through: 1, by: 0.1) {
                    for v in stride(from: Float(0), through: 1, by: 0.25) {
                        let top = corners[0] + (corners[1] - corners[0]) * u
                        let bottom = corners[3] + (corners[2] - corners[3]) * u
                        let point = top + (bottom - top) * v
                        for capsule in scene.computer.console.breakerCapsules {
                            let gap = Self.distance(between: (eye, point), and: (capsule.from, capsule.to))
                            XCTAssertGreaterThan(gap, capsule.radius,
                                                 "focused \(focused): a breaker hides plate \(n) at u \(u), v \(v)")
                        }
                    }
                }
            }
        }
    }

    /// The shortest distance between two segments, by sampling the second.
    private static func distance(between a: (SIMD3<Float>, SIMD3<Float>),
                                 and b: (SIMD3<Float>, SIMD3<Float>)) -> Float {
        var best = Float.infinity
        for i in 0...40 {
            let q = b.0 + (b.1 - b.0) * (Float(i) / 40)
            let d = a.1 - a.0
            let t = max(0, min(1, simd_dot(q - a.0, d) / simd_dot(d, d)))
            best = min(best, simd_length(a.0 + d * t - q))
        }
        return best
    }

    /// A throwaway defaults suite, so no test touches the real app's settings.
    private static func scratchDefaults() -> UserDefaults {
        let name = "WritingDeskAssistTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }
}
