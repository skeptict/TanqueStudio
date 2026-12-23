import Foundation

// MARK: - Compare board: the layout rule
//
// One rule for every source (Docs/compare-board-spec.md): work out what differs between the
// images, using the recipe catalog plus the prompt, and lay them out by it.
//
// - Two settings differ and every combination is there once: a grid. The setting with more
//   values runs across; on a tie, seed runs down, otherwise catalog order decides.
// - One setting differs: one row, in value order.
// - Anything else: a free grid, about square, in the order the images came.
//
// Each image is labelled with only what differs; `common` is what's the same for all.

/// One image on the board, as the layout sees it.
struct CompareEntry: Identifiable {
    let id: UUID
    let state: RecipeState
    let prompt: String
    var tag: CompareTag?
}

/// Something an image's own settings don't say, given by where it came from.
struct CompareTag: Equatable {
    /// "Style" or "Source image".
    let kind: String
    /// "Watercolor", "source 2".
    let value: String
}

struct CompareLayout: Equatable {
    enum Shape: Equatable {
        case grid(columnKey: String, rowKey: String)
        case row(key: String)
        case free
    }

    let shape: Shape
    let columns: Int
    /// Entry ids in reading order, row by row.
    let order: [UUID]
    /// Grid and row: the value of the setting that runs across, per column. Free: empty.
    let columnHeads: [String]
    /// Grid: the value of the setting that runs down, per row. Otherwise empty.
    let rowHeads: [String]
    /// Per image: only what differs, e.g. "strength 0.85 · seed 48".
    let labels: [UUID: String]
    /// The names of the settings that differ, e.g. ["Strength", "Seed"].
    let varying: [String]
    /// What is the same for every image, as chips, e.g. ["krea_2_turbo", "1024×1024"].
    let common: [String]

    var rows: Int { columns == 0 ? 0 : (order.count + columns - 1) / columns }

    /// Settings left out of the comparison: how many images a render asked for says nothing
    /// about how one of them looks.
    static let ignored: Set<String> = ["batchCount", "batchSize"]

    /// A setting as the comparison reads it, the prompt included.
    private struct Axis {
        let id: String
        let label: String
        let value: (CompareEntry) -> String
        /// Nil when the setting is off for that image: the label leaves it out.
        let chip: (CompareEntry) -> String?
    }

    private static func axes(for entries: [CompareEntry]) -> [Axis] {
        var prompts: [String] = []
        for e in entries where !prompts.contains(e.prompt) { prompts.append(e.prompt) }
        let promptAxis = Axis(
            id: "prompt", label: "Prompt",
            value: { $0.prompt },
            chip: { e in "prompt \((prompts.firstIndex(of: e.prompt) ?? 0) + 1)" })
        let recipeAxes = RecipeCatalog.allItems
            .filter { !ignored.contains($0.id) }
            .map { item in
                // The recipe's seed says "locked" against Generate's Randomize; every image
                // on the board has a fixed seed, so it's just the number here.
                item.id == "seed"
                    ? Axis(id: "seed", label: item.label,
                           value: { String($0.state.config.seed) },
                           chip: { "seed \($0.state.config.seed)" })
                    : Axis(id: item.id, label: item.label,
                     value: { item.isActive($0.state) ? item.value($0.state) : "off" },
                     chip: { item.isActive($0.state) ? item.chip($0.state) : nil })
            }
        // First, so a style stands for the prompt it brings: an axis that splits the images
        // the same way as an earlier one is dropped.
        let tagAxis = entries.lazy.compactMap(\.tag).first.map { tag in
            Axis(id: "tag", label: tag.kind, value: { $0.tag?.value ?? "" }, chip: { $0.tag?.value })
        }
        return [tagAxis].compactMap { $0 } + [promptAxis] + recipeAxes
    }

    /// Distinct values in a sensible order: numerically when they're all numbers, otherwise
    /// in the order the images came.
    private static func ordered(_ values: [String]) -> [String] {
        var seen: [String] = []
        for v in values where !seen.contains(v) { seen.append(v) }
        let numbers = seen.compactMap { Double($0) }
        guard numbers.count == seen.count else { return seen }
        return seen.sorted { Double($0)! < Double($1)! }
    }

    /// Which images share a value, as each image's first-seen group number:
    /// ["a", "b", "a"] and ["x", "y", "x"] are both [0, 1, 0].
    private static func partition(_ values: [String]) -> [Int] {
        var groups: [String: Int] = [:]
        return values.map { v in
            if let g = groups[v] { return g }
            groups[v] = groups.count
            return groups.count - 1
        }
    }

    init(_ entries: [CompareEntry]) {
        let all = Self.axes(for: entries)
        // A setting that splits the images exactly as an earlier one does says nothing new
        // (original and target size follow size; a model's shift follows the model), so
        // only the first of them counts.
        var varyingAxes: [Axis] = []
        var partitions: [[Int]] = []
        for axis in all where Set(entries.map(axis.value)).count > 1 {
            let partition = Self.partition(entries.map(axis.value))
            guard !partitions.contains(partition) else { continue }
            partitions.append(partition)
            varyingAxes.append(axis)
        }
        let commonAxes = all.filter { axis in
            // Not just "isn't in varyingAxes": one dropped above for changing in step with
            // another setting still differs.
            Set(entries.map(axis.value)).count == 1
                && (axis.id == "prompt" || axis.id == "model" || axis.id == "size" || axis.id == "steps")
        }

        varying = varyingAxes.map(\.label)
        common = entries.first.map { first in
            commonAxes.compactMap { $0.id == "prompt" ? "same prompt" : $0.chip(first) }
        } ?? []
        labels = Dictionary(uniqueKeysWithValues: entries.map { e in
            (e.id, varyingAxes.compactMap { $0.chip(e) }.joined(separator: " \u{00B7} "))
        })

        // One setting: a row, in value order (stable for repeats).
        if varyingAxes.count == 1, let axis = varyingAxes.first {
            let values = Self.ordered(entries.map(axis.value))
            let sorted = entries.enumerated().sorted { a, b in
                let ia = values.firstIndex(of: axis.value(a.element))!, ib = values.firstIndex(of: axis.value(b.element))!
                return ia != ib ? ia < ib : a.offset < b.offset
            }.map(\.element)
            shape = .row(key: axis.id)
            columns = sorted.count
            order = sorted.map(\.id)
            columnHeads = sorted.map { axis.chip($0) ?? "off" }
            rowHeads = []
            return
        }

        // Two settings, every combination exactly once: a grid.
        if varyingAxes.count == 2 {
            var a = varyingAxes[0], b = varyingAxes[1]
            let aValues = Self.ordered(entries.map(a.value)), bValues = Self.ordered(entries.map(b.value))
            let pairs = Set(entries.map { "\(a.value($0))\u{1F}\(b.value($0))" })
            if aValues.count * bValues.count == entries.count, pairs.count == entries.count {
                // Across: more values; on a tie, seed runs down.
                var across = aValues, down = bValues
                if bValues.count > aValues.count || (bValues.count == aValues.count && a.id == "seed") {
                    swap(&a, &b); swap(&across, &down)
                }
                var byPair: [String: CompareEntry] = [:]
                for e in entries { byPair["\(a.value(e))\u{1F}\(b.value(e))"] = e }
                var ids: [UUID] = []
                for d in down { for c in across { if let e = byPair["\(c)\u{1F}\(d)"] { ids.append(e.id) } } }
                let sample = { (axis: Axis, value: String) in
                    entries.first { axis.value($0) == value }.flatMap(axis.chip) ?? "off"
                }
                shape = .grid(columnKey: a.id, rowKey: b.id)
                columns = across.count
                order = ids
                columnHeads = across.map { sample(a, $0) }
                rowHeads = down.map { sample(b, $0) }
                return
            }
        }

        // Anything else: about square, in the order they came.
        shape = .free
        columns = entries.isEmpty ? 0 : Int(Double(entries.count).squareRoot().rounded(.up))
        order = entries.map(\.id)
        columnHeads = []
        rowHeads = []
    }
}
