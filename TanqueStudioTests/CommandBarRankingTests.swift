import XCTest
@testable import Tanque_Studio

/// The ⌘K bar's filter and ranking. Pure: nothing here runs a command.
final class CommandBarRankingTests: XCTestCase {

    private func cmd(_ id: String, _ title: String, _ group: StudioCommand.Group,
                     keywords: [String] = [], enabled: Bool = true) -> StudioCommand {
        StudioCommand(id: id, title: title, group: group, keywords: keywords, isEnabled: enabled, perform: {})
    }

    private lazy var commands: [StudioCommand] = [
        cmd("nav.dash", "Dashboard", .navigate, keywords: ["home"]),
        cmd("nav.pal", "Palettes", .navigate, keywords: ["colours"]),
        cmd("nav.gen", "Generate", .navigate),
        cmd("labs.rq", "Render Queue", .labs, keywords: ["labs"]),
        cmd("labs.lib", "Library", .labs, keywords: ["labs"]),
        cmd("dt.local", "Local Mac", .server, keywords: ["draw things", "dt", "dt+", "server"]),
        cmd("dt.bridge", "DT+ Bridge", .server, keywords: ["draw things", "dt", "server"]),
        cmd("img.pal", "Extract Palette", .image, keywords: ["colours"]),
        cmd("img.mood", "Add to Moodboard", .image),
        cmd("gen.run", "Generate Image", .generate, keywords: ["render"]),
    ]

    private let elsewhere = CommandContext(mode: .dashboard, hasCanvasImage: false)
    private let canvas = CommandContext(mode: .focus, hasCanvasImage: true)

    private func ids(_ sections: [CommandSection]) -> [String] {
        sections.flatMap { $0.commands.map(\.id) }
    }

    // MARK: words / matching

    func testWordsKeepPlusAndSplitPunctuation() {
        XCTAssertEqual(CommandRanker.words("DT+ Bridge — Local/Mac"), ["dt+", "bridge", "local", "mac"])
    }

    func testPartialWordMatchesTitle() {
        XCTAssertNotNil(CommandRanker.matchScore(cmd("a", "Palettes", .navigate), query: "pal"))
    }

    func testMultiWordPrefixes() {
        XCTAssertEqual(CommandRanker.matchScore(cmd("a", "Render Queue", .labs), query: "render q"), 100)
        XCTAssertNotNil(CommandRanker.matchScore(cmd("a", "Render Queue", .labs), query: "q rend"))
    }

    func testPlusIsPartOfTheWord() {
        let ranked = ids(CommandRanker.rank(commands, query: "dt+", context: elsewhere, recents: []))
        XCTAssertEqual(Set(ranked), ["dt.local", "dt.bridge"])
        XCTAssertEqual(ranked.first, "dt.bridge", "a title match beats a keyword match")
    }

    func testKeywordMatchesButBelowTitle() {
        let title = CommandRanker.matchScore(cmd("a", "Library", .labs), query: "lib")!
        let keyword = CommandRanker.matchScore(cmd("b", "Render Queue", .labs, keywords: ["library"]), query: "lib")!
        XCTAssertGreaterThan(title, keyword)
    }

    func testSubstringFallbackIsWeak() {
        XCTAssertEqual(CommandRanker.matchScore(cmd("a", "Moodboard", .image), query: "board"), 10)
    }

    func testNoMatch() {
        XCTAssertNil(CommandRanker.matchScore(cmd("a", "Palettes", .navigate), query: "xyz"))
        XCTAssertTrue(CommandRanker.rank(commands, query: "zzz", context: elsewhere, recents: []).isEmpty)
    }

    func testCaseInsensitive() {
        XCTAssertNotNil(CommandRanker.matchScore(cmd("a", "Style Browser", .navigate), query: "STY BR"))
    }

    // MARK: ranking by context

    func testElsewhereNavigationComesFirst() {
        let ranked = CommandRanker.rank(commands, query: "", context: elsewhere, recents: [])
        XCTAssertEqual(ranked.first?.group, .navigate)
    }

    func testOnGenerateWithImageImageActionsComeFirst() {
        let ranked = CommandRanker.rank(commands, query: "", context: canvas, recents: [])
        XCTAssertEqual(ranked.first?.group, .image)
    }

    func testContextBoostDecidesBetweenEqualMatches() {
        // "pal" matches the Palettes section and Extract Palette.
        let onCanvas = ids(CommandRanker.rank(commands, query: "pal", context: canvas, recents: []))
        XCTAssertEqual(onCanvas.first, "img.pal")
        let away = ids(CommandRanker.rank(commands, query: "pal", context: elsewhere, recents: []))
        XCTAssertEqual(away.first, "nav.pal")
    }

    func testDisabledSinksBelowEnabled() {
        let list = [cmd("a", "Generate Image", .generate, enabled: false), cmd("b", "Generate Draft", .generate)]
        XCTAssertEqual(ids(CommandRanker.rank(list, query: "gen", context: elsewhere, recents: [])), ["b", "a"])
    }

    // MARK: recents

    func testRecentsLeadWhenQueryIsEmpty() {
        let ranked = CommandRanker.rank(commands, query: "", context: elsewhere, recents: ["labs.rq", "dt.local"])
        XCTAssertEqual(ranked.first?.group, .recent)
        XCTAssertEqual(ranked.first?.commands.map(\.id), ["labs.rq", "dt.local"])
        // Not listed twice.
        XCTAssertEqual(ids(ranked).filter { $0 == "labs.rq" }.count, 1)
    }

    func testRecentsIgnoredWhileTyping() {
        let ranked = CommandRanker.rank(commands, query: "dash", context: elsewhere, recents: ["labs.rq"])
        XCTAssertFalse(ranked.contains { $0.group == .recent })
    }

    func testStaleOrDisabledRecentsAreSkipped() {
        let list = commands + [cmd("off", "Cancel Generation", .generate, enabled: false)]
        let ranked = CommandRanker.rank(list, query: "", context: elsewhere, recents: ["gone", "off", "nav.gen"])
        XCTAssertEqual(ranked.first?.commands.map(\.id), ["nav.gen"])
    }

    func testRecordingMovesToFrontAndCaps() {
        var recents: [String] = []
        for id in ["a", "b", "c", "d", "e", "f"] { recents = CommandRanker.recording(id, in: recents) }
        XCTAssertEqual(recents, ["f", "e", "d", "c", "b"])
        XCTAssertEqual(CommandRanker.recording("c", in: recents), ["c", "f", "e", "d", "b"])
    }

    // MARK: fallback

    func testFallbackOnlyWhenNothingMatches() {
        let fallback: (String) -> StudioCommand? = { text in
            StudioCommand(id: "lib.search", title: "Search Library for '\(text)'", group: .library, perform: {})
        }
        let none = CommandRanker.rank(commands, query: "kitten", context: elsewhere, recents: [], fallback: fallback)
        XCTAssertEqual(ids(none), ["lib.search"])
        XCTAssertEqual(none.first?.commands.first?.title, "Search Library for 'kitten'")
        let some = CommandRanker.rank(commands, query: "dash", context: elsewhere, recents: [], fallback: fallback)
        XCTAssertFalse(ids(some).contains("lib.search"))
    }
}
