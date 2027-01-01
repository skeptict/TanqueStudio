import AppKit
import XCTest
@testable import Tanque_Studio

/// Video lengths by model, Prefix, save start numbers, folder modes and moodboard slots.
@MainActor
final class StoryFlowVideoAndLoopStepsTests: XCTestCase {

    // MARK: Helpers

    private func step(_ itemType: String, _ value: Any) throws -> WorkflowStep {
        // Objects are stored as JSON text, the way the Editor saves them.
        var stored = value
        if value is [String: Any] {
            let data = try JSONSerialization.data(withJSONObject: value, options: .sortedKeys)
            stored = try XCTUnwrap(String(data: data, encoding: .utf8))
        }
        let raw = try JSONSerialization.data(withJSONObject: stored, options: .fragmentsAllowed)
        var step = WorkflowStep(type: .passthrough)
        step.parameters["itemType"] = itemType
        step.parameters["rawValueJSON"] = try XCTUnwrap(String(data: raw, encoding: .utf8))
        return step
    }

    private func loop(_ count: Int, start: Int = 0) -> WorkflowStep {
        var step = WorkflowStep(type: .loop)
        step.parameters["count"] = String(count)
        step.parameters["start"] = String(start)
        return step
    }

    private let endLoop = WorkflowStep(type: .endLoop)

    private func config(_ model: String) -> DrawThingsGenerationConfig { .init(model: model) }

    /// A scratch folder standing in for the run's output folder, with a "frames" folder in it.
    private func scratch(images: [String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("storyflow-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("frames")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        for name in images { try png.write(to: folder.appendingPathComponent(name)) }
        return root
    }

    @discardableResult
    private func run(_ steps: [WorkflowStep], in root: URL? = nil,
                     variables: [WorkflowVariable] = []) async throws -> StoryFlowEngine {
        var workflow = Workflow(name: "steps test")
        workflow.steps = steps
        let engine = StoryFlowEngine()
        engine.run(workflow: workflow, variables: variables)
        if let root { engine.outputFolder = root }   // the run itself hasn't started yet
        for _ in 0..<1000 {
            switch engine.runState {
            case .completed: return engine
            case .failed(let message): XCTFail(message); return engine
            default: try await Task.sleep(nanoseconds: 10_000_000)
            }
        }
        engine.cancel()
        XCTFail("run did not finish")
        return engine
    }

    private func loaded(_ engine: StoryFlowEngine) -> [String] {
        engine.stepLog.filter { $0.contains("✓ loopLoad") }
            .compactMap { $0.components(separatedBy: "→ ").last }
    }

    private func saved(_ engine: StoryFlowEngine) -> [String] {
        engine.stepLog.filter { $0.contains("✓ loopSave") }
            .compactMap { $0.components(separatedBy: "→ ").last }
    }

    // MARK: Lengths

    func testLengthsPerModel() {
        XCTAssertEqual(Array(StoryFlowVideoModel.wan.lengths.prefix(4)), [1, 5, 9, 13])
        XCTAssertEqual(Array(StoryFlowVideoModel.ltx.lengths.prefix(4)), [1, 9, 17, 25])
        XCTAssertEqual(Array(StoryFlowVideoModel.h3.lengths.prefix(4)), [1, 22, 39, 56])
        XCTAssertEqual(StoryFlowVideoModel.allCases.map(\.lengths.last), [129, 1001, 362])
        XCTAssertEqual(StoryFlowVideoModel.allCases.map(\.fps), [16, 25, 24])
        for model in StoryFlowVideoModel.allCases {
            XCTAssertTrue(model.lengths.allSatisfy(model.isValid), model.label)
        }
    }

    func testH3Lengths() {
        for frames in [1, 124, 192, 362, 379] { XCTAssertTrue(StoryFlowVideoModel.h3.isValid(frames), "\(frames)") }
        for frames in [0, 5, 121, 125, 361] { XCTAssertFalse(StoryFlowVideoModel.h3.isValid(frames), "\(frames)") }
    }

    func testRoundingUpAndNearest() {
        XCTAssertEqual(StoryFlowVideoModel.h3.roundedUp(108), 124)
        XCTAssertEqual(StoryFlowVideoModel.h3.roundedUp(363), 379, "long counts aren't capped")
        XCTAssertEqual(StoryFlowVideoModel.ltx.roundedUp(2), 9)
        XCTAssertEqual(StoryFlowVideoModel.wan.roundedUp(80), 81)
        XCTAssertEqual(StoryFlowVideoModel.h3.nearest(to: 121).below, 107)
        XCTAssertEqual(StoryFlowVideoModel.h3.nearest(to: 121).above, 124)
        XCTAssertEqual(StoryFlowVideoModel.h3.nearest(to: 4).below, 1)
    }

    func testOnlyTheThreeKnownFamiliesHaveRules() {
        XCTAssertEqual(StoryFlowVideoModel(family: config("minimax_h3_q8p.ckpt").modelFamily), .h3)
        XCTAssertEqual(StoryFlowVideoModel(family: config("ltx_2.3_22b_distilled_q8p.ckpt").modelFamily), .ltx)
        XCTAssertEqual(StoryFlowVideoModel(family: config("wan_v2.1_14b_720p_q6p_svd.ckpt").modelFamily), .wan)
        XCTAssertNil(StoryFlowVideoModel(family: config("hunyuan_video_t2v_720p_q5p_svd.ckpt").modelFamily))
    }

    // MARK: Video Frames

    func testVideoFramesSaveTheEditorsWay() throws {
        var frames = try step("frames", 24)
        XCTAssertEqual(StoryFlowPassthroughValue.frames(of: frames), .init(frames: 24))

        StoryFlowPassthroughValue.setFrames(.init(frames: 124, model: .h3), on: &frames)
        XCTAssertEqual(frames.parameters["rawValueJSON"], #""{\"frames\":124,\"model\":\"h3\"}""#)
        let workflow = { var w = Workflow(name: "w"); w.steps = [frames]; return w }()
        let project = StoryFlowProjectCodec.toProject(workflow: workflow, variables: [])
        XCTAssertEqual(StoryFlowProjectCodec.toPipelineArray(project).first?["frames"] as? Int, 124)

        StoryFlowPassthroughValue.setFrames(.init(frames: 124), on: &frames)
        XCTAssertEqual(frames.parameters["rawValueJSON"], "124")
    }

    func testAnUnknownModelNameSurvivesAFrameEdit() throws {
        var frames = try step("frames", ["model": "later", "frames": 9])
        StoryFlowPassthroughValue.setFrames(.init(frames: 10), on: &frames)
        XCTAssertEqual(StoryFlowPassthroughValue.object(of: frames)["model"] as? String, "later")
        XCTAssertEqual(StoryFlowPassthroughValue.object(of: frames)["frames"] as? Int, 10)
    }

    func testACountThatDoesntFitIsWarnedAboutAndSentAsTyped() async throws {
        let odd = try step("frames", ["model": "h3", "frames": 400])
        var workflow = Workflow(name: "w")
        workflow.steps = [odd]
        XCTAssertEqual(StoryFlowRunPreflight(workflow: workflow).frameProblems.count, 1)

        let log = try await run([odd]).stepLog.joined(separator: "\n")
        XCTAssertTrue(log.contains("✓ frames → 400"), log)
        XCTAssertTrue(log.contains("396 and 413"), log)

        workflow.steps = [try step("frames", ["model": "h3", "frames": 379])]
        XCTAssertEqual(StoryFlowRunPreflight(workflow: workflow).frameProblems, [], "long but valid")
    }

    // MARK: Frames by Dialog

    private func dialog(_ model: String) -> (frames: Int, fps: Int32) {
        let line = "\"" + Array(repeating: "word", count: 20).joined(separator: " ") + "\""
        return StoryFlowEngine.dialogFrames(in: line, wordsPerSecond: 2.5, padding: 24, config: config(model))
    }

    func testDialogKeepsLTXTimingForLTXAndWhenNoModelIsSet() {
        for model in ["ltx_2.3_22b_distilled_q8p.ckpt", ""] {
            XCTAssertEqual(dialog(model).frames, 225, model)
            XCTAssertEqual(dialog(model).fps, 25, model)
        }
    }

    func testDialogForH3AndWanEndsOnAValidLengthAtTheModelsRate() {
        XCTAssertEqual(dialog("minimax_h3_q8p.ckpt").frames, 226)
        XCTAssertEqual(dialog("minimax_h3_q8p.ckpt").fps, 24)
        XCTAssertEqual(StoryFlowEngine.clipFPS(for: config("minimax_h3_q8p.ckpt"),
                                               framesDialogFPS: dialog("minimax_h3_q8p.ckpt").fps), 24)
        XCTAssertEqual(dialog("wan_v2.1_14b_720p_q6p_svd.ckpt").frames, 153)
        XCTAssertEqual(dialog("wan_v2.1_14b_720p_q6p_svd.ckpt").fps, 16)
    }

    func testDialogWithNoModelSaysItUsedLTXTiming() async throws {
        let engine = try await run([try step("framesDialog", ["wps": 2.4, "padding": 24, "generate": false])])
        XCTAssertTrue(engine.stepLog.contains { $0.contains("no model set yet") })
    }

    // MARK: Prefix

    func testPrefixGoesInFrontWithNoSeparator() async throws {
        var hero = WorkflowVariable(name: "hero", type: .prompt)
        hero.promptValue = "a knight"
        let steps = [try step("concat", "middle"), try step("prefix", "@hero, "),
                     try step("prefix", "first "), try step("concat", " end")]
        let engine = try await run(steps, variables: [hero])
        XCTAssertTrue(engine.stepLog.contains { $0.hasSuffix("concat → first a knight, middle end") },
                      engine.stepLog.joined(separator: "\n"))
    }

    func testPrefixIsExportedAndNotReportedAsSkipped() throws {
        var workflow = Workflow(name: "w")
        workflow.steps = [try step("prefix", "intro "), WorkflowStep(type: .generate)]
        let preflight = StoryFlowRunPreflight(workflow: workflow)
        XCTAssertEqual(preflight.groups.map(\.itemType), [])
        XCTAssertEqual(preflight.blankRenders, 0)
        let project = StoryFlowProjectCodec.toProject(workflow: workflow, variables: [])
        XCTAssertEqual(StoryFlowProjectCodec.toPipelineArray(project).first?["prefix"] as? String, "intro ")
    }

    // MARK: Save start numbers

    func testEachSaveStepCountsFromItsOwnStart() async throws {
        let root = try scratch(images: ["a.png"])
        let engine = try await run([
            try step("loopLoad", "frames"),
            loop(2),
            try step("loopSave", ["path": "out/x.png", "start": 5]),
            try step("loopSave", ["path": "out/y.png", "start": 40]),
            endLoop,
            loop(1), try step("loopSave", ["path": "out/z.png", "start": 0]), endLoop,
        ], in: root)
        XCTAssertEqual(saved(engine), ["out/x_005.png", "out/y_040.png", "out/x_006.png", "out/y_041.png",
                                       "out/z_000.png"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("out/y_041.png").path))
    }

    func testOlderProjectsStillCountFromTheLoopsStart() async throws {
        let engine = try await run([
            try step("loopLoad", "frames"), loop(2, start: 10), try step("loopSave", "out/x.png"), endLoop,
        ], in: try scratch(images: ["a.png"]))
        XCTAssertEqual(saved(engine), ["out/x_010.png", "out/x_011.png"])
    }

    // MARK: Folder modes

    private func names(_ value: Any, passes: Int, files: [String]) async throws -> [String] {
        loaded(try await run([loop(passes), try step("loopLoad", value), endLoop], in: try scratch(images: files)))
    }

    func testFolderModes() async throws {
        let files = ["1_a.png", "2_b.png", "3_c.png"]
        let looped = files + files
        for value: Any in ["frames", ["path": "frames"], ["path": "frames", "wild": "loop"],
                           ["path": "frames", "wild": "unheard-of"]] {
            let result = try await names(value, passes: 6, files: files)
            XCTAssertEqual(result, looped, "\(value)")
        }
        let once = try await names(["path": "frames", "wild": "once"], passes: 5, files: files)
        XCTAssertEqual(once, files + ["3_c.png", "3_c.png"])

        let shuffled = try await names(["path": "frames", "wild": "shuffle"], passes: 6, files: files)
        XCTAssertEqual(shuffled.prefix(3).sorted(), files, "each file once before any repeats")
        XCTAssertEqual(shuffled.suffix(3).sorted(), files)

        let random = try await names(["path": "frames", "wild": "random"], passes: 6, files: files)
        XCTAssertEqual(random.count, 6)
        XCTAssertTrue(Set(random).isSubset(of: files))
    }

    func testAFolderStepStartsOverInTheNextLoop() async throws {
        let once = try step("loopLoad", ["path": "frames", "wild": "once"])
        let block = [loop(2), once, endLoop]
        let second = [loop(2), try step("loopLoad", ["path": "frames", "wild": "once"]), endLoop]
        let engine = try await run(block + second, in: try scratch(images: ["1_a.png", "2_b.png"]))
        XCTAssertEqual(loaded(engine), ["1_a.png", "2_b.png", "1_a.png", "2_b.png"])
    }

    func testFilesSavedDuringTheRunArePickedUp() async throws {
        for wild in ["loop", "once"] {
            let engine = try await run([
                loop(2),
                try step("loopLoad", ["path": "frames", "wild": wild]),
                try step("loopSave", ["path": "frames/z.png", "start": 0]),
                endLoop,
            ], in: try scratch(images: ["a.png"]))
            XCTAssertEqual(loaded(engine), ["a.png", "z_000.png"], wild)
        }
    }

    func testAPathStaysPlainUntilAModeOrStartIsChosen() throws {
        var folder = try step("loopLoad", "old/")
        StoryFlowPassthroughValue.setPath("new/", on: &folder)
        XCTAssertEqual(StoryFlowPassthroughValue.text(of: folder), "new/")

        StoryFlowPassthroughValue.setPathOption("wild", to: "shuffle", on: &folder)
        StoryFlowPassthroughValue.setPath("newer/", on: &folder)
        XCTAssertEqual(StoryFlowPassthroughValue.object(of: folder) as NSDictionary,
                       ["path": "newer/", "wild": "shuffle"])
        XCTAssertNil(StoryFlowLoopValue(rawJSON: #"{"path":"a.png","start":-1}"#))
    }

    // MARK: Moodboard weights

    func testNewWeightsHaveEightSlotsAndSavedOnesKeepSix() throws {
        let schema = try XCTUnwrap(StoryFlowItemSchema.schema(for: "moodboardWeights"))
        guard case .object(let fields) = schema.shape else { return XCTFail("not an object") }
        XCTAssertEqual(fields.map(\.key), (0..<8).map { "index_\($0)" })

        let six = Dictionary(uniqueKeysWithValues: (0..<6).map { ("index_\($0)", 0.5) })
        var weights = try step("moodboardWeights", six)
        StoryFlowPassthroughValue.setObjectField("index_2", to: 0.9, on: &weights)
        XCTAssertEqual(StoryFlowPassthroughValue.object(of: weights).count, 6)
        StoryFlowPassthroughValue.setObjectField("index_7", to: 0.4, on: &weights)
        XCTAssertEqual(StoryFlowPassthroughValue.object(of: weights).count, 7)
    }
}
