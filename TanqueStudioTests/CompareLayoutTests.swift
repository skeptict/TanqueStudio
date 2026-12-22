import XCTest
@testable import Tanque_Studio

/// The Compare board's layout rule (Docs/compare-board-spec.md).
final class CompareLayoutTests: XCTestCase {

    private func entry(prompt: String = "a lighthouse at dusk",
                       _ edit: (inout DrawThingsGenerationConfig) -> Void = { _ in }) -> CompareEntry {
        var config = DrawThingsGenerationConfig()
        config.model = "krea_2_turbo_q6p.ckpt"
        config.width = 1024
        config.height = 1024
        config.steps = 8
        config.seed = 7
        config.strength = 1
        edit(&config)
        return CompareEntry(id: UUID(), state: RecipeState(config: config, randomizeSeed: false), prompt: prompt)
    }

    /// A 3 × 3 sweep of strength by seed, sent shuffled: a grid, strength across (tie, so
    /// seed runs down), values in numeric order.
    func testAFullSweepOfTwoSettingsIsAGrid() {
        var entries: [CompareEntry] = []
        for seed in [301, 12, 48] {
            for strength in [0.9, 0.8, 0.85] {
                entries.append(entry { $0.seed = seed; $0.strength = strength })
            }
        }
        let layout = CompareLayout(entries.shuffled())
        XCTAssertEqual(layout.shape, .grid(columnKey: "strength", rowKey: "seed"))
        XCTAssertEqual(layout.columns, 3)
        XCTAssertEqual(layout.rows, 3)
        XCTAssertEqual(Set(layout.order), Set(entries.map(\.id)))
        XCTAssertEqual(layout.varying.sorted(), ["Seed", "Strength"])

        // Reading order: seed 12 then 48 then 301, each with strength 0.8, 0.85, 0.9.
        let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0.state.config) })
        let read = layout.order.map { (byID[$0]!.seed, byID[$0]!.strength) }
        XCTAssertEqual(read.map(\.0), [12, 12, 12, 48, 48, 48, 301, 301, 301])
        XCTAssertEqual(read.map(\.1), [0.8, 0.85, 0.9, 0.8, 0.85, 0.9, 0.8, 0.85, 0.9])
        XCTAssertEqual(layout.columnHeads, ["strength 0.80", "strength 0.85", "strength 0.90"])
        XCTAssertEqual(layout.rowHeads, ["seed 12", "seed 48", "seed 301"])
    }

    /// The setting with more values runs across, whichever it is.
    func testTheSettingWithMoreValuesRunsAcross() {
        var entries: [CompareEntry] = []
        for seed in [1, 2, 3, 4] { for steps in [8, 20] { entries.append(entry { $0.seed = seed; $0.steps = steps }) } }
        let layout = CompareLayout(entries)
        XCTAssertEqual(layout.shape, .grid(columnKey: "seed", rowKey: "steps"))
        XCTAssertEqual(layout.columns, 4)
    }

    func testOneSettingIsARowInValueOrder() {
        let entries = [20, 8, 12].map { s in entry { $0.steps = s } }
        let layout = CompareLayout(entries)
        XCTAssertEqual(layout.shape, .row(key: "steps"))
        XCTAssertEqual(layout.columns, 3)
        XCTAssertEqual(layout.order, [entries[1].id, entries[2].id, entries[0].id])
        XCTAssertEqual(layout.varying, ["Steps"])
    }

    /// A partial grid (one combination missing) isn't forced into rows and columns.
    func testAPartialGridIsFree() {
        var entries: [CompareEntry] = []
        for seed in [1, 2] { for strength in [0.8, 0.9] { entries.append(entry { $0.seed = seed; $0.strength = strength }) } }
        entries.removeLast()
        let layout = CompareLayout(entries)
        XCTAssertEqual(layout.shape, .free)
        XCTAssertEqual(layout.columns, 2)
        XCTAssertEqual(layout.order, entries.map(\.id))
    }

    /// Several things differ: free, and each label names only what differs.
    func testLabelsNameOnlyWhatDiffers() {
        let a = entry { $0.model = "flux_2_klein_9b_q8p.ckpt" }
        let b = entry { $0.seed = 99 }
        let c = entry(prompt: "a lighthouse at noon")
        let layout = CompareLayout([a, b, c])
        XCTAssertEqual(layout.shape, .free)
        XCTAssertEqual(Set(layout.varying), ["Prompt", "Model", "Seed"])
        for e in [a, b, c] {
            let label = layout.labels[e.id] ?? ""
            XCTAssertFalse(label.contains("1024"), "size is the same for all, so it isn't in \(label)")
            XCTAssertTrue(label.contains("prompt"), label)
        }
        XCTAssertNotEqual(layout.labels[a.id], layout.labels[b.id])
    }

    /// What's the same for all is reported once, and the prompt only as "same prompt".
    func testCommonListsSharedModelSizeStepsAndPrompt() {
        let layout = CompareLayout([1, 2].map { s in entry { $0.seed = s } })
        XCTAssertTrue(layout.common.contains("same prompt"), "\(layout.common)")
        XCTAssertEqual(layout.common.count, 4, "\(layout.common)")
        XCTAssertFalse(layout.varying.contains("Steps"))
    }

    /// A setting that changes exactly with another (here Shift with the model) isn't a
    /// second axis: two models side by side are one row, labelled by the model.
    func testASettingThatFollowsAnotherIsNotCountedTwice() {
        let a = entry { $0.model = "krea_2_turbo_q6p.ckpt"; $0.shift = 1 }
        let b = entry { $0.model = "flux_2_klein_9b_q8p.ckpt"; $0.shift = 3 }
        let layout = CompareLayout([a, b])
        XCTAssertEqual(layout.varying, ["Model"])
        XCTAssertEqual(layout.shape, .row(key: "model"))
    }

    /// How many renders an image was made with says nothing about how it looks.
    func testBatchSettingsAreIgnored() {
        let layout = CompareLayout([1, 4].map { n in entry { $0.batchCount = n } })
        XCTAssertEqual(layout.varying, [])
        XCTAssertEqual(layout.shape, .free)
    }
}
