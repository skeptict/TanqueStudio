import XCTest
@testable import Tanque_Studio

/// Where recipes come from: Draw Things' preset list as it's refreshed, a config pasted
/// from the clipboard, and StoryFlow's import of `custom_configs.json`. Nothing here
/// downloads anything, reads the real clipboard, or writes to the app's folders.
@MainActor
final class RecipeSourcesTests: XCTestCase {

    private final class StubFetcher: CloudCatalogFetching {
        var data = Data()
        var status = 200
        var error: Error?
        private(set) var calls = 0

        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            calls += 1
            if let error { throw error }
            return (data, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    private var folder: URL!
    private var cache: URL { folder.appendingPathComponent("presets.json") }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("RecipeSourcesTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func list(_ count: Int, prefix: String = "New") throws -> Data {
        try JSONSerialization.data(withJSONObject: (0..<count).map {
            ["name": "\(prefix) \($0)", "configuration": ["model": "\(prefix.lowercased())_\($0)_q8p.ckpt", "steps": 7]]
        })
    }

    // MARK: Presets

    func testTheBundledListHasBothQwenImage21Presets() throws {
        let presets = DrawThingsPresets(fetcher: nil, cacheURL: nil)
        XCTAssertNil(presets.lastRefresh)
        let names = presets.configs.map(\.name)
        XCTAssertTrue(names.contains("Qwen Image 2.1"))
        XCTAssertTrue(names.contains("Qwen Image 2.1 Turbo"))
        XCTAssertEqual(names.count, presets.recipePresets.count)
    }

    func testARefreshReplacesTheListAndOutlivesTheLaunch() async throws {
        let fetcher = StubFetcher()
        fetcher.data = try list(12)
        let presets = DrawThingsPresets(fetcher: fetcher, cacheURL: cache)
        await presets.refreshIfNeeded()
        XCTAssertEqual(presets.configs.count, 12)
        XCTAssertEqual(RecipeBaselineResolver.match(model: "new_3_q6p.ckpt", loras: [], in: presets.recipePresets)?.name, "New 3")

        let relaunched = DrawThingsPresets(fetcher: fetcher, cacheURL: cache)
        XCTAssertEqual(relaunched.configs.map(\.name), presets.configs.map(\.name))
        await relaunched.refreshIfNeeded()
        XCTAssertEqual(fetcher.calls, 1, "downloaded today already")
        await relaunched.refreshIfNeeded(now: Date().addingTimeInterval(25 * 60 * 60))
        XCTAssertEqual(fetcher.calls, 2, "a day later it looks again")
    }

    func testABadDownloadKeepsTheCurrentList() async throws {
        let bundled = DrawThingsPresets(fetcher: nil, cacheURL: nil).configs.count
        let cases: [(Data, Int, Error?)] = [
            (Data("<html>".utf8), 200, nil), (try list(3), 200, nil),
            (try list(12), 503, nil), (Data(), 200, URLError(.notConnectedToInternet)),
        ]
        for (data, status, error) in cases {
            let fetcher = StubFetcher()
            (fetcher.data, fetcher.status, fetcher.error) = (data, status, error)
            let presets = DrawThingsPresets(fetcher: fetcher, cacheURL: cache)
            await presets.refreshIfNeeded()
            XCTAssertEqual(presets.configs.count, bundled)
            XCTAssertNil(presets.lastRefresh)
            XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))
            await presets.refreshIfNeeded()
            XCTAssertEqual(fetcher.calls, 1, "a failure waits before retrying")
            await presets.refreshIfNeeded(now: Date().addingTimeInterval(2 * 60 * 60))
            XCTAssertEqual(fetcher.calls, 2)
        }
    }

    func testADamagedCacheFallsBackToTheBundledList() throws {
        try Data("[]".utf8).write(to: cache)
        let presets = DrawThingsPresets(fetcher: nil, cacheURL: cache)
        XCTAssertGreaterThan(presets.configs.count, 40)
        XCTAssertNil(presets.lastRefresh, "so the next refresh isn't put off")
    }

    // MARK: Paste as Recipe

    func testAPastedConfigKeepsEverySettingButTheXLSizes() throws {
        let pasted = try XCTUnwrap(RecipeLibrary.pastedRecipe(from: """
        {"model":"qwen_image_2.1_q8p.ckpt","steps":40,"width":1024,"height":768,"seed":42,"clipSkip":2,
         "sampler":16,"originalImageWidth":1024,"someFutureKey":true}
        """))
        XCTAssertEqual(pasted.summary, "qwen_image_2.1_q8p \u{00B7} 40 steps \u{00B7} 1024\u{00D7}768")
        XCTAssertEqual(pasted.seed, 42)
        XCTAssertEqual(RecipeLibrary.suggestedName(for: pasted, existing: ["qwen_image_2.1_q8p"]), "qwen_image_2.1_q8p 2")

        let variable = try XCTUnwrap(RecipeLibrary.makeVariable(name: "Mine", pasted: pasted))
        XCTAssertEqual(variable.type, .config)
        let saved = try XCTUnwrap(RecipeLibrary.dictionary(fromJSON: variable.configJSON ?? ""))
        XCTAssertNil(saved["originalImageWidth"])
        XCTAssertEqual(saved["someFutureKey"] as? Bool, true)
        let loaded = try XCTUnwrap(RecipeLibrary.proposal(
            fromJSON: variable.configJSON ?? "", current: RecipeState(config: .init(), randomizeSeed: true)))
        XCTAssertEqual(loaded.config.model, "qwen_image_2.1_q8p.ckpt")
        XCTAssertEqual(loaded.config.steps, 40)
        XCTAssertEqual(loaded.config.extras["clipSkip"], .int(2))
        XCTAssertFalse(loaded.randomizeSeed)
    }

    func testAnEntryFromTheConfigFileBringsItsName() throws {
        let entry = #"{"name":"Harbor","configuration":{"model":"m.ckpt","seed":-1}}"#
        for text in [entry, "[\(entry)]"] {
            let pasted = try XCTUnwrap(RecipeLibrary.pastedRecipe(from: text))
            XCTAssertEqual(RecipeLibrary.suggestedName(for: pasted, existing: []), "Harbor")
            XCTAssertEqual(pasted.model, "m.ckpt")
            XCTAssertNil(pasted.seed, "-1 means random")
        }
    }

    func testOtherClipboardTextIsNotARecipe() {
        for text in ["", "a prompt", "[]", "42", #"{"title":"x"}"#, #"[{"steps":1},{"steps":2}]"#] {
            XCTAssertNil(RecipeLibrary.pastedRecipe(from: text), text)
        }
    }

    // MARK: Lists

    func testEveryPresetSummarisesAndIsFoundByModel() {
        let entries = RecipeLibrary.entries(from: DrawThingsPresets.shared.configs, kind: .drawThingsPreset)
        for entry in entries { XCTAssertTrue(RecipeLibrary.summary(of: entry).contains("steps"), entry.name) }
        XCTAssertEqual(Set(RecipeLibrary.filter(entries, by: " qwen_image_2.1 ").map(\.name)),
                       ["Qwen Image 2.1", "Qwen Image 2.1 Turbo"])
        XCTAssertEqual(RecipeLibrary.filter(entries, by: " ").count, entries.count)
    }

    // MARK: StoryFlow import

    func testImportReadsDrawThingsOwnFile() throws {
        let file = #"""
        [{"name":"Harbor","configuration":{"model":"a.ckpt","steps":9}},
         {"name":"Taken","configuration":{"model":"b.ckpt"}},
         {"name":"No model","configuration":{"steps":3}},
         {"name":"Harbor","configuration":{"model":"c.ckpt"}},
         {"name":"Flat","model":"d.ckpt","steps":5}]
        """#
        let result = StoryFlowStorage.configVariables(fromCustomConfigsJSON: Data(file.utf8), existingNames: ["Taken"])
        XCTAssertEqual(result.variables.map(\.name), ["Harbor", "Flat"])
        XCTAssertEqual(result.skipped, 3)
        let harbor = try XCTUnwrap(RecipeLibrary.dictionary(fromJSON: result.variables[0].configJSON ?? ""))
        XCTAssertEqual(harbor["model"] as? String, "a.ckpt", "the settings themselves, not the wrapper")
        XCTAssertEqual(harbor["steps"] as? Int, 9)

        let keyed = StoryFlowStorage.configVariables(
            fromCustomConfigsJSON: Data(#"{"B":{"model":"b.ckpt"},"A":{"model":"a.ckpt"}}"#.utf8), existingNames: [])
        XCTAssertEqual(keyed.variables.map(\.name), ["A", "B"])
        XCTAssertEqual(StoryFlowStorage.configVariables(fromCustomConfigsJSON: Data("x".utf8), existingNames: []).skipped, 0)
    }
}
