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
                    Button(entry.name) { apply(entry.json) }
                }
            }
        }
        Section("Draw Things") {
            let custom = DTConfigImporter.customRawFromBookmark()
            if custom.isEmpty {
                Text("Your Draw Things configs: pick custom_configs.json with Choose Recipe\u{2026} in Generate")
            } else {
                Menu(RecipeLibrary.customTitle) {
                    ForEach(custom) { config in
                        Button(config.name) { apply(config.json) }
                    }
                }
            }
            Menu(RecipeLibrary.presetsTitle) {
                ForEach(DrawThingsPresets.shared.configs) { config in
                    Button(config.name) { apply(config.json) }
                }
            }
        }
    }
}
