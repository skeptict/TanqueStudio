import XCTest
@testable import Tanque_Studio

/// Library → Check prompts: splitting Takeout prompts, the word list, and the rule that
/// nothing is sent off the local network or tagged over a hand-set tag.
final class LibraryPromptCheckTests: XCTestCase {

    // MARK: — Splitting

    private var known: [(prompt: String, negative: String)] {
        (0..<30).map { ("a painting of a harbour number \($0), warm light, detailed", "blurry, watermark, deformed, low quality, set \($0)") }
            + [("a close-up of a robin", "blurry, nude")]
    }

    func testSplitsAtAKnownNegativeNotTheFirstDash() {
        let s = LibraryPromptSplitter(known: known)
        XCTAssertEqual(s.split("a close-up of a wren-blurry, nude"), .prompt("a close-up of a wren"))
        XCTAssertEqual(s.split("a close-up of a robin-something new"), .prompt("a close-up of a robin"))
    }

    func testSplitsWhereTheWordsTurnNegative() {
        let s = LibraryPromptSplitter(known: known)
        XCTAssertEqual(s.split("a well-lit painting of a harbour, warm light-deformed, watermark, blurry, low quality"),
                       .prompt("a well-lit painting of a harbour, warm light"))
        XCTAssertEqual(s.split("  no dash at all "), .prompt("no dash at all"))
    }

    // MARK: — Words

    func testClearWordsAndNegations() {
        XCTAssertEqual(LibraryPromptWords.clearWord(in: "A NUDE study, charcoal"), "nude")
        XCTAssertEqual(LibraryPromptWords.clearWord(in: "a see-through veil"), "see-through")
        XCTAssertNil(LibraryPromptWords.clearWord(in: "portrait, no nudity, fully dressed"))
        XCTAssertNil(LibraryPromptWords.clearWord(in: "sheer cliff, a cock crowing"), "left to the model")
        XCTAssertNil(LibraryPromptWords.clearWord(in: "sexy knight in full plate armour"), "left to the model")
        XCTAssertTrue(LibraryPromptWords.hasAnyWord(in: "sexy knight"))
        XCTAssertNil(LibraryPromptWords.clearWord(in: "I see a path through the woods"))
        XCTAssertNil(LibraryPromptWords.clearWord(in: "denuded hills"), "whole words only")
    }

    // MARK: — The model's reply

    func testReadsAnswersAndIgnoresNonsense() {
        XCTAssertEqual(LibraryPromptChecker.answers(in: "Here:\n{\"1\":\"safe\",\"2\":\"MAYBE\",\"4\":\"nsfw\",\"9\":\"safe\"}", count: 4),
                       [.safe, .maybe, nil, nil])
        XCTAssertEqual(LibraryPromptChecker.answers(in: "I can't help with that.", count: 2), [nil, nil])
    }

    // MARK: — Local only

    func testOnlyLocalAddressesCount() async {
        for a in ["127.0.0.1", "192.168.1.2", "10.0.0.4", "172.20.1.1", "100.76.146.33", "::1", "fe80::1%en0", "fd7a::1"] {
            XCTAssertTrue(LocalServerCheck.isPrivate(address: a), a)
        }
        for a in ["8.8.8.8", "172.32.0.1", "100.128.0.1", "2606:4700::1111", "::ffff:8.8.8.8", ""] {
            XCTAssertFalse(LocalServerCheck.isPrivate(address: a), a)
        }
        let local = await LocalServerCheck.isLocal("http://127.0.0.1:11434/v1")
        XCTAssertTrue(local)
        let remote = await LocalServerCheck.isLocal("https://8.8.8.8")
        XCTAssertFalse(remote)
        XCTAssertTrue(LocalServerCheck.looksCloudHosted(model: "openai/gpt-4o"))
        XCTAssertTrue(LocalServerCheck.looksCloudHosted(model: "qwen3-coder:480b-cloud"))
        XCTAssertFalse(LocalServerCheck.looksCloudHosted(model: "ollama/qwen3:8b"))
    }

    // MARK: — Whole run

    private func rec(_ path: String, _ prompt: String?, negative: String? = nil, source: LibraryRecord.MetaSource = .png) -> LibraryRecord {
        var r = LibraryRecord(relativePath: path, fileSize: 1, modified: 1, taken: 1, width: 10, height: 10,
                              prompt: prompt, model: "m", loras: ["nude_lora.ckpt"], source: source)
        r.negativePrompt = negative
        return r
    }

    @MainActor private final class FakeServer { var asked: [String] = []; var down = true }

    @MainActor private func waitUntilIdle(_ c: LibraryPromptChecker) async throws {
        for _ in 0..<400 { if c.state == .idle { return }; try await Task.sleep(for: .milliseconds(20)) }
        XCTFail("still \(c.state)")
    }

    @MainActor func testRunTagsByPromptOnceResumesAndNeverTouchesHandTags() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("prompt-check-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let idx = try LibraryIndex(url: dir.appendingPathComponent("library.sqlite"))
        let root = try idx.addRoot(path: "/Volumes/None/A", bookmark: nil)
        try idx.upsert(rootID: root, records: [
            rec("word.png", "a nude figure"), rec("avoid.png", "an owl", negative: "nude, blurry"),
            rec("owl-takeout.png", "an owl-nude, blurry", source: .takeoutSidecar),
            rec("dance.png", "a slow dance"), rec("dance2.png", "A slow  dance"),
            rec("mine.png", "a nude statue"), rec("vague.png", "girl next door"), rec("none.png", nil),
        ])
        func id(_ name: String) throws -> Int64 {
            try XCTUnwrap(idx.items(LibraryIndex.Query(), limit: 99, offset: 0).first { $0.relativePath == name }?.id)
        }
        func rating(_ name: String) throws -> LibraryIndex.Rating { try XCTUnwrap(idx.detail(id: try id(name))).item.rating }
        try idx.setRating(.safe, ids: [try id("mine.png")])

        let server = FakeServer()
        let check = LibraryPromptChecker { prompts, _ in
            if server.down { throw LLMError.httpError(500) }
            server.asked += prompts
            let kinds = prompts.map { $0.contains("dance") ? "maybe" : $0.contains("owl") ? "safe" : "unclear" }
            return "{" + kinds.enumerated().map { "\"\($0.offset + 1)\":\"\($0.element)\"" }.joined(separator: ",") + "}"
        }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "prompt-check-\(UUID().uuidString)"))
        let store = LibraryStore(directory: dir, defaults: defaults)
        await check.prepare(db: store.db)
        XCTAssertEqual(check.summary.maybeByWord, 1, "the hand-tagged one isn't counted")
        XCTAssertEqual(check.summary.waiting, 5, "the negative prompt and the LoRA name count for nothing")
        XCTAssertEqual(check.summary.handTagged, 1)
        check.model = "test"
        check.start()
        try await waitUntilIdle(check)
        XCTAssertNotNil(check.message, "a server that's down pauses the run and says so")
        XCTAssertEqual(try rating("word.png"), .unchecked, "nothing is tagged before you say so")

        server.down = false
        check.start()
        try await waitUntilIdle(check)
        XCTAssertEqual(server.asked.count, 3, "each different prompt once: \(server.asked)")
        XCTAssertEqual(check.summary.waiting, 0)

        let again = LibraryPromptChecker { _, _ in XCTFail("already answered"); return "" }
        await again.prepare(db: store.db)
        XCTAssertEqual(again.summary, check.summary, "verdicts are kept between launches")

        await check.apply(to: store)
        XCTAssertEqual(try rating("word.png"), .maybe)
        XCTAssertEqual(try rating("dance2.png"), .maybe)
        XCTAssertEqual(try rating("avoid.png"), .safe)
        XCTAssertEqual(try rating("owl-takeout.png"), .safe)
        XCTAssertEqual(try rating("vague.png"), .unchecked)
        XCTAssertEqual(try rating("none.png"), .unchecked)
        XCTAssertEqual(try rating("mine.png"), .safe, "your tag wins")
        XCTAssertEqual(try idx.detail(id: try id("word.png"))?.ratingSource, .prompt)
        XCTAssertEqual(try idx.detail(id: try id("mine.png"))?.ratingSource, .you)

        await check.removeAutomaticTags(from: store)
        XCTAssertEqual(try rating("word.png"), .unchecked)
        XCTAssertEqual(try rating("mine.png"), .safe)
    }

    @MainActor func testTryingChangesNothingAndCheckingAgainReplacesOneGroup() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("prompt-check-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let idx = try LibraryIndex(url: dir.appendingPathComponent("library.sqlite"))
        let root = try idx.addRoot(path: "/Volumes/None/A", bookmark: nil)
        try idx.upsert(rootID: root, records: [
            rec("statue.png", "a nude marble statue"), rec("odd.png", "topless mountain"), rec("vague.png", "nude, somehow"),
            rec("mine.png", "a nude statue"), rec("owl.png", "an owl"),
        ])
        func rating(_ name: String) throws -> LibraryIndex.Rating? {
            try idx.items(LibraryIndex.Query(), limit: 99, offset: 0).first { $0.relativePath == name }?.rating
        }
        try idx.setRating(.nsfw, ids: [try XCTUnwrap(idx.items(LibraryIndex.Query(), limit: 99, offset: 0).first { $0.relativePath == "mine.png" }?.id)])

        let server = FakeServer()
        let check = LibraryPromptChecker { prompts, model in
            server.asked += prompts
            // "second" answers everything but the statues, which it won't touch.
            let kinds = prompts.map { p -> String in
                if model == "first" { return "safe" }
                return p.contains("statue") ? "refused" : p.contains("somehow") ? "unclear" : "safe"
            }
            return "{" + kinds.enumerated().map { "\"\($0.offset + 1)\":\"\($0.element)\"" }.joined(separator: ",") + "}"
        }
        let store = LibraryStore(directory: dir, defaults: try XCTUnwrap(UserDefaults(suiteName: "prompt-check-\(UUID().uuidString)")))
        await check.prepare(db: store.db)
        check.model = "first"
        check.start()
        try await waitUntilIdle(check)
        await check.apply(to: store)
        XCTAssertEqual(try rating("odd.png"), .maybe)
        XCTAssertEqual(try rating("vague.png"), .maybe)
        let before = check.verdicts

        check.model = "second"
        let samples = check.samples(.maybeByWord, count: 18)
        XCTAssertEqual(samples.count, 4)
        check.tryOut(keys: samples.map(\.key))
        try await waitUntilIdle(check)
        XCTAssertEqual(check.trial.count, 4)
        XCTAssertEqual(check.trial.values.filter { $0 == nil }.count, 2, "a refusal shows as no answer")
        XCTAssertEqual(check.verdicts, before, "a trial changes nothing")
        XCTAssertEqual(try idx.promptVerdicts(version: LibraryPromptChecker.version).count, 1, "or saves anything")

        XCTAssertEqual(check.recheckPlan(.maybeByWord).prompts, 4)
        server.asked = []
        check.checkAgain(.maybeByWord)
        try await waitUntilIdle(check)
        XCTAssertFalse(server.asked.contains("an owl"), "only that group")
        XCTAssertEqual(check.recheckPlan(.maybeByWord).prompts, 2, "the refused ones keep their old answer")
        XCTAssertEqual(check.recheckPlan(.safe).prompts, 1, "the owl; this model has read the other")

        let later = LibraryPromptChecker { _, _ in "" }
        await later.prepare(db: store.db)
        XCTAssertEqual(later.summary, check.summary, "the new answers beat the word list after a relaunch")

        await check.apply(to: store)
        XCTAssertEqual(try rating("odd.png"), .safe)
        XCTAssertEqual(try rating("vague.png"), .unchecked, "no longer sorted, so its old tag goes")
        XCTAssertEqual(try rating("statue.png"), .maybe)
        XCTAssertEqual(try rating("mine.png"), .nsfw, "your tag wins")
    }
}
