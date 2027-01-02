import XCTest
@testable import Tanque_Studio

/// Projects from a StoryFlow Editor newer than Tanque Studio must open, stay editable and
/// save with nothing lost. The unknown field names here are made up on purpose: these tests
/// are about keeping what isn't recognised, not about any real Editor's format.
final class StoryFlowNewerProjectTests: XCTestCase {

    private let newer = #"""
    {
      "projectName": "Newer",
      "madeUpTop": {"a": [1, 2.5, null, true, "x"]},
      "items": [
        {"type": "note", "value": "hello", "madeUpFlag": false},
        {"type": "prompt", "value": "@hero at dusk", "madeUpID": 7},
        {"type": "config", "value": {"steps": 8}},
        {"type": "canvasClear", "value": true},
        {"type": "canvasSave", "value": {"madeUpPath": "a.png"}},
        {"type": "moveScale", "value": "{\"position_X\":4,\"position_Y\":5,\"canvas_scale\":1.5,\"madeUp\":1}"},
        {"type": "loop", "value": "{\"loop\":3}", "madeUpName": "outer"},
        {"type": "loopSave", "value": {"madeUpPath": "out/"}},
        {"type": "frames", "value": {"madeUpCount": 124}},
        {"type": "concat", "value": ["a", "b"]},
        {"type": "loopEnd", "value": true},
        {"type": "madeUpContainer", "madeUpChildren": [{"type": "prompt", "value": "inner"}]},
        {"type": "madeUpNull", "value": null}
      ],
      "promptTriggers": {"@hero": "a knight"},
      "configShortcuts": {"#base": "{\"steps\":4}", "#odd": {"steps": 9}},
      "poseJSONShortcuts": {}
    }
    """#

    private func project(_ json: String) throws -> StoryFlowProject {
        try JSONDecoder().decode(StoryFlowProject.self, from: Data(json.utf8))
    }

    private func object(_ project: StoryFlowProject) throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(project)) as? NSDictionary)
    }

    /// The file as it should be saved: identical, plus the one list it left out.
    private func expectedNewer() throws -> NSDictionary {
        let dict = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(newer.utf8)) as? NSDictionary)
        let mutable = try XCTUnwrap(dict.mutableCopy() as? NSMutableDictionary)
        mutable["wildcardShortcuts"] = [String: String]()
        return mutable
    }

    private func relaunched(_ workflow: Workflow) throws -> Workflow {
        try JSONDecoder().decode(Workflow.self, from: JSONEncoder().encode(workflow))
    }

    private func write(_ text: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        try Data(text.utf8).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    // MARK: Nothing lost

    func testEverythingSurvivesLoadRelaunchAndSave() throws {
        let (workflow, variables, _) = StoryFlowProjectCodec.toWorkflow(try project(newer))
        let saved = StoryFlowProjectCodec.toProject(workflow: try relaunched(workflow), variables: variables)
        XCTAssertEqual(try object(saved), try expectedNewer())
    }

    func testExtraFieldsFollowTheirStepWhenReordered() throws {
        var (workflow, variables, _) = StoryFlowProjectCodec.toWorkflow(try project(newer))
        workflow.steps.append(workflow.steps.removeFirst())
        let saved = StoryFlowProjectCodec.toProject(workflow: workflow, variables: variables)
        XCTAssertEqual(saved.items.last?.type, "note")
        XCTAssertEqual(saved.items.last?.extra["madeUpFlag"], .bool(false))
    }

    func testEditingAStepChangesOnlyThatValue() throws {
        var (workflow, variables, _) = StoryFlowProjectCodec.toWorkflow(try project(newer))
        let loop = try XCTUnwrap(workflow.steps.firstIndex { $0.type == .loop })
        workflow.steps[loop].parameters["count"] = "5"
        let move = try XCTUnwrap(workflow.steps.firstIndex { $0.type == .moveScale })
        workflow.steps[move].parameters["positionX"] = "9"
        let saved = StoryFlowProjectCodec.toProject(workflow: workflow, variables: variables)

        let loopItem = try XCTUnwrap(saved.items.first { $0.type == "loop" })
        XCTAssertEqual(loopItem.extra["madeUpName"], .string("outer"))
        XCTAssertEqual(loopItem.value.objectValue as NSDictionary?, ["loop": 5])
        let moveItem = try XCTUnwrap(saved.items.first { $0.type == "moveScale" })
        XCTAssertEqual(moveItem.value.objectValue as NSDictionary?,
                       ["position_X": 9, "position_Y": 5, "canvas_scale": 1.5, "madeUp": 1])
    }

    func testUnreadableShapesStayPassthrough() throws {
        let (workflow, _, unsupported) = StoryFlowProjectCodec.toWorkflow(try project(newer))
        let kept = workflow.steps.filter { $0.type == .passthrough }.compactMap { $0.parameters["itemType"] }
        XCTAssertTrue(kept.contains("canvasSave"))
        XCTAssertTrue(kept.contains("config"))
        XCTAssertTrue(unsupported.contains("canvasSave"))
    }

    func testPipelineExportCarriesNewValuesThrough() throws {
        let array = StoryFlowProjectCodec.toPipelineArray(try project(newer))
        XCTAssertTrue(JSONSerialization.isValidJSONObject(array))
        XCTAssertEqual(array.first { $0["frames"] != nil }?["frames"] as? NSDictionary, ["madeUpCount": 124])
    }

    // MARK: Each workflow keeps its own file

    func testAnotherProjectsShortcutsDontLeakIn() throws {
        let a = try project(newer)
        let b = try project(#"{"projectName":"B","items":[{"type":"note","value":"b"}]}"#)
        let (_, variablesA, _) = StoryFlowProjectCodec.toWorkflow(a)
        let (workflowB, _, _) = StoryFlowProjectCodec.toWorkflow(b)
        let saved = StoryFlowProjectCodec.toProject(workflow: workflowB, variables: variablesA)
        XCTAssertTrue(saved.extra.isEmpty)
        XCTAssertTrue(saved.promptTriggers.isEmpty)
        XCTAssertTrue(saved.configShortcuts.isEmpty)
    }

    func testAShortcutUsedByANewStepIsSaved() throws {
        var (workflow, _, _) = StoryFlowProjectCodec.toWorkflow(
            try project(#"{"projectName":"B","items":[{"type":"note","value":"b"}]}"#))
        var step = WorkflowStep(type: .promptInstruction)
        step.parameters["text"] = "@hero at dawn"
        workflow.steps.append(step)
        var hero = WorkflowVariable(name: "hero", type: .prompt)
        hero.promptValue = "a knight"
        let saved = StoryFlowProjectCodec.toProject(workflow: workflow, variables: [hero])
        XCTAssertEqual(saved.promptTriggers, ["@hero": "a knight"])
    }

    func testTheFilesShortcutIsKeptUntilTheLibraryOneIsEdited() throws {
        let file = try project(newer)
        var (workflow, _, _) = StoryFlowProjectCodec.toWorkflow(file)
        var hero = WorkflowVariable(name: "hero", type: .prompt)
        hero.promptValue = "a pirate"
        workflow.libraryValuesAtLoad = StoryFlowProjectCodec.libraryDifferences(from: file, variables: [hero])
        XCTAssertEqual(workflow.libraryValuesAtLoad, ["@hero": "a pirate"])
        XCTAssertEqual(StoryFlowProjectCodec.toProject(workflow: workflow, variables: [hero]).promptTriggers["@hero"], "a knight")
        hero.promptValue = "a wizard"
        XCTAssertEqual(StoryFlowProjectCodec.toProject(workflow: workflow, variables: [hero]).promptTriggers["@hero"], "a wizard")
    }

    // MARK: Older saved workflows

    func testAWorkflowSavedBeforeThisStillOpens() throws {
        let json = #"""
        {"id":"6F1B1F0E-0000-4000-8000-000000000001","name":"Old","createdAt":0,"updatedAt":0,
         "steps":[{"id":"6F1B1F0E-0000-4000-8000-000000000002","type":"note","label":"Note",
                   "parameters":{"text":"hi"},"isExpanded":true}]}
        """#
        let workflow = try JSONDecoder().decode(Workflow.self, from: Data(json.utf8))
        XCTAssertNil(workflow.sourceProject)
        let saved = StoryFlowProjectCodec.toProject(workflow: workflow, variables: [])
        XCTAssertEqual(saved.items, [StoryFlowItem(type: "note", value: .string("hi"))])
    }

    // MARK: Files that won't open

    func testMissingListsOpenAsEmpty() throws {
        let url = try write(#"{"projectName":"P","items":[]}"#)
        XCTAssertTrue(try StoryFlowProjectCodec.load(from: url).configShortcuts.isEmpty)
    }

    func testEachFailureSaysWhy() throws {
        let cases: [(String, StoryFlowProjectFileError)] = [
            ("not json", .notJSON),
            (#"[{"prompt":"x"},{"end":true}]"#, .pipelineExport),
            (#"{"projectName":"P"}"#, .noSteps),
            (#"{"projectName":"P","items":[{"type":"note","value":"a"},{"value":"b"}]}"#, .badStep(2)),
            (#"{"projectName":5,"items":[]}"#, .badProject),
        ]
        for (text, expected) in cases {
            let url = try write(text)
            XCTAssertThrowsError(try StoryFlowProjectCodec.load(from: url)) {
                XCTAssertEqual($0 as? StoryFlowProjectFileError, expected, text)
            }
        }
    }

    // MARK: Run warnings

    private func workflow(_ items: String) throws -> Workflow {
        StoryFlowProjectCodec.toWorkflow(try project(#"{"projectName":"P","items":[\#(items)]}"#)).workflow
    }

    func testStepsInAnUnreadableFormAreReportedAsSkipped() throws {
        for value in [#"{"madeUpPath":"out/"}"#, #""{\"madeUpPath\":\"out/\"}""#] {
            let preflight = StoryFlowRunPreflight(workflow: try workflow(
                #"{"type":"prompt","value":"x"},{"type":"loopSave","value":\#(value)}"#))
            XCTAssertEqual(preflight.groups.map(\.itemType), ["loopSave"], value)
        }
    }

    func testAnUnreadablePromptStepDoesntCountAsAPrompt() throws {
        let preflight = StoryFlowRunPreflight(workflow: try workflow(
            #"{"type":"concat","value":["a"]},{"type":"generate","value":true}"#))
        XCTAssertEqual(preflight.blankRenders, 1)
    }

    func testMenuAndComboboxModesAreReported() throws {
        let preflight = StoryFlowRunPreflight(workflow: try workflow(#"""
            {"type":"wildcard","value":"{\"wild\":\"menu\",\"cards\":[\"a\"]}"},
            {"type":"sweep","value":"{\"wild\":\"combobox\",\"paramName\":\"steps\",\"cards\":[\"4\"]}"},
            {"type":"generate","value":true}
            """#))
        XCTAssertEqual(preflight.choiceStepCount, 2)
        XCTAssertTrue(preflight.message.contains("combobox or menu"))
        XCTAssertFalse(preflight.requiresConfirmation)
    }

    // MARK: Off steps, groups and Selectors (the 261223 Editor's saved form)

    private func plan(_ items: String) throws -> [WorkflowStep] {
        StoryFlowRunPlan.steps(for: try workflow(items).steps)
    }

    private func texts(_ steps: [WorkflowStep]) -> [String] {
        steps.map { $0.type == .passthrough
            ? StoryFlowEngine.passthroughString($0.parameters["rawValueJSON"] ?? "") : $0.type.rawValue }
    }

    func testAnOffPromptAlsoSkipsItsRender() throws {
        let items = #"{"type":"prompt","value":"a","enabled":false},{"type":"prompt","value":"b","enabled":true}"#
        XCTAssertEqual(try plan(items).map(\.type), [.promptInstruction, .generate])
        let steps = try workflow(items).steps
        XCTAssertEqual(StoryFlowRunPlan.offStepIDs(in: steps), Set(steps.prefix(2).map(\.id)))
    }

    func testAnOffLoopRunsItsStepsOnce() throws {
        let items = #"""
            {"type":"loop","value":"{\"loop\":2}","enabled":true},
            {"type":"loop","value":"{\"loop\":9}","enabled":false},
            {"type":"concat","value":"x"},{"type":"loopEnd","value":true},{"type":"loopEnd","value":true}
            """#
        XCTAssertEqual(try plan(items).map(\.type), [.loop, .passthrough, .endLoop])
        let steps = try workflow(items).steps
        XCTAssertEqual(StoryFlowRunPlan.offStepIDs(in: steps), [steps[1].id, steps[3].id])
    }

    func testGroupsRunInPlaceAndOffGroupsDont() throws {
        let steps = try plan(#"""
            {"type":"concat","value":"1"},
            {"type":"group","name":"G","enabled":true,"children":[
                {"type":"concat","value":"2"},{"type":"concat","value":"off","enabled":false},
                {"type":"group","enabled":true,"children":[{"type":"concat","value":"3"}]}]},
            {"type":"group","enabled":false,"children":[{"type":"loop","value":"{\"loop\":2}"},{"type":"concat","value":"no"}]},
            {"type":"concat","value":"4"}
            """#)
        XCTAssertEqual(texts(steps), ["1", "2", "3", "4"])
    }

    func testASelectorIsSkippedAndReported() throws {
        let items = #"""
            {"type":"concat","value":"x"},
            {"type":"selector","value":"{\"wild\":\"menu\",\"name\":\"Mood\"}","options":[
                {"type":"item","itemType":"concat","value":"A"},{"type":"item","itemType":"concat","value":"B"}]},
            {"type":"generate","value":true}
            """#
        XCTAssertEqual(try plan(items).count, 3, "its options must not become steps")
        let preflight = StoryFlowRunPreflight(workflow: try workflow(items))
        XCTAssertEqual(preflight.groups.map(\.itemType), ["selector"])
        XCTAssertEqual(preflight.summaryLines.count, 1)
        XCTAssertTrue(preflight.message.contains("1 Selector will be skipped with all its options"))
        XCTAssertTrue(preflight.requiresConfirmation)
    }

    func testOffStepsArentReported() throws {
        let preflight = StoryFlowRunPreflight(workflow: try workflow(
            #"{"type":"prompt","value":"x"},{"type":"madeUp","value":true,"enabled":false}"#))
        XCTAssertTrue(preflight.isEmpty)
    }

    func testAnUnreadableGroupIsKeptAndReported() throws {
        let items = #"{"type":"prompt","value":"x"},{"type":"group","children":{"madeUp":1}}"#
        XCTAssertEqual(StoryFlowRunPreflight(workflow: try workflow(items)).groups.map(\.itemType), ["group"])
    }

    func testWildcardListsOpenFromEitherForm() {
        XCTAssertEqual(StoryFlowProjectCodec.wildcardOptions(from: "a beach\na forest"), ["a beach", "a forest"])
        XCTAssertEqual(StoryFlowProjectCodec.wildcardOptions(from: "red|green"), ["red", "green"])
    }

    // MARK: A real project

    private func real(_ name: String) throws -> Data {
        guard let url = Bundle(for: Self.self).url(forResource: name, withExtension: "json") else {
            throw XCTSkip("\(name) isn't bundled")
        }
        return try Data(contentsOf: url)
    }

    func testARealProjectSavesUnchanged() throws {
        let data = try real("storyflow-261223-all-features")
        let (workflow, variables, _) = StoryFlowProjectCodec.toWorkflow(
            try JSONDecoder().decode(StoryFlowProject.self, from: data))
        let saved = StoryFlowProjectCodec.toProject(workflow: try relaunched(workflow), variables: variables)
        XCTAssertEqual(try object(saved), try JSONSerialization.jsonObject(with: data) as? NSDictionary)
    }

    /// Matches the Editor's own export. The one intended difference: loops also carry
    /// `start: 0`, which older Pipeline scripts need and the current one ignores.
    func testARealProjectExportsAsTheEditorDoes() throws {
        let project = try JSONDecoder().decode(StoryFlowProject.self, from: real("storyflow-261223-all-features"))
        let expected = try XCTUnwrap(JSONSerialization.jsonObject(
            with: real("storyflow-261223-all-features.pipeline")) as? [[String: Any]])
        let exported = StoryFlowProjectCodec.toPipelineArray(project).map { instruction -> [String: Any] in
            guard var loop = instruction["loop"] as? [String: Any] else { return instruction }
            XCTAssertEqual(loop.removeValue(forKey: "start") as? Int, 0)
            return ["loop": loop]
        }
        XCTAssertEqual(exported.count, expected.count)
        for (ours, theirs) in zip(exported, expected) {
            XCTAssertEqual(ours as NSDictionary, theirs as NSDictionary)
        }
    }
}
