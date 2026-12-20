//
//  TalkMarks.swift
//  Tanque Studio
//
//  The amber marks a Talk change leaves on the drawer: on each setting it changed, its
//  recipe chip and its section's header. A mark lasts while the setting still holds the
//  value Talk gave it — editing the field clears it — or until the next request starts.
//
//  A drawer-level singleton, like `RecipeSession`, so the canvas bar and the drawer
//  share it without new state on `GenerateViewModel`. Nothing here persists.
//

import Observation

@MainActor
@Observable
final class TalkMarks {
    static let shared = TalkMarks()

    /// Row ids for the prompt boxes, which aren't catalog settings.
    nonisolated static let promptID = "talk.prompt"
    nonisolated static let negativePromptID = "talk.negativePrompt"

    /// Catalog id → the value Talk set, in the catalog's words.
    private(set) var values: [String: String] = [:]

    init() {}

    var isEmpty: Bool { values.isEmpty }

    /// Marks what an applied change set.
    func record(_ rows: [RecipeDiffRow]) {
        values = Dictionary(rows.map { ($0.id, $0.new) }, uniquingKeysWith: { _, new in new })
    }

    func clear() { values = [:] }

    /// Whether a setting still holds the value Talk gave it.
    func isMarked(_ id: String, in state: RecipeState) -> Bool {
        guard let value = values[id], let item = RecipeCatalog.item(id: id) else { return false }
        return item.value(state) == value
    }

    func isPromptMarked(_ text: String) -> Bool { values[Self.promptID] == text }
    func isNegativePromptMarked(_ text: String) -> Bool { values[Self.negativePromptID] == text }

    /// Whether any setting in `section` still carries a mark.
    func isMarked(section: RecipeSection, in state: RecipeState) -> Bool {
        values.keys.contains { id in
            RecipeCatalog.item(id: id)?.section == section && isMarked(id, in: state)
        }
    }

    /// Whether anything at all still carries a mark (the Recipe section's header).
    func anyMarked(in state: RecipeState, prompt: String, negativePrompt: String) -> Bool {
        isPromptMarked(prompt) || isNegativePromptMarked(negativePrompt)
            || values.keys.contains { isMarked($0, in: state) }
    }
}
