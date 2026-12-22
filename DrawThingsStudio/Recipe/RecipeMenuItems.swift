//
//  RecipeMenuItems.swift
//  Tanque Studio
//

import SwiftUI

/// Every recipe there is, as menu items in the same three groups everywhere: your
/// recipes, your Draw Things configs, and Draw Things' presets. Used by "Use a recipe…"
/// (Story Studio, Render Queue) and Cast & Staging's Assign….
struct RecipeMenuItems: View {
    /// Receives the chosen recipe's Draw Things JSON.
    let apply: (String) -> Void

    var body: some View {
        let saved = RecipeLibrary.savedEntries(from: StoryFlowStorage.shared.loadVariables())
        Section(RecipeLibrary.savedTitle) {
            if saved.isEmpty {
                Text("No saved recipes yet")
            } else {
                ForEach(saved) { entry in
                    RecipeMenuItem(entry: entry, label: entry.place.label) { apply(entry.json) }
                }
            }
        }
        Section("Draw Things") {
            let custom = DTConfigImporter.customRawFromBookmark()
            if custom.isEmpty {
                Text("Your Draw Things configs: pick custom_configs.json with Choose Recipe\u{2026} in Generate")
            } else {
                Menu(RecipeLibrary.customTitle) {
                    RecipePlaceGroups(entries: RecipeLibrary.entries(from: custom, kind: .drawThingsCustom)) {
                        apply($0.json)
                    }
                }
            }
            Menu(RecipeLibrary.presetsTitle) {
                RecipePlaceGroups(entries: RecipeLibrary.entries(from: DrawThingsPresets.shared.configs,
                                                                 kind: .drawThingsPreset)) {
                    apply($0.json)
                }
            }
        }
    }
}

/// Recipes as menu items under "On this server", "On DT+ (needs Bridge Mode)" and "Not
/// found on this server or DT+": a menu item has no tooltip, so the group says it.
struct RecipePlaceGroups: View {
    let entries: [RecipeEntry]
    var place: (RecipeEntry) -> ModelAvailability.Place = \.place
    let choose: (RecipeEntry) -> Void

    var body: some View {
        ForEach(RecipeLibrary.groupedByPlace(entries, place: place), id: \.title) { group in
            Section(group.title ?? "") {
                ForEach(group.entries) { entry in
                    Button(entry.name) { choose(entry) }
                }
            }
        }
    }
}

/// One saved recipe, with where its model is as the menu item's second line.
struct RecipeMenuItem: View {
    let entry: RecipeEntry
    let label: String?
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            Text(entry.name)
            if let label { Text(label) }
        }
    }
}
