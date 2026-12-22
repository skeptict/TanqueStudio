//
//  ConfigPickerSheet.swift
//  TanqueStudio
//
//  "Recipes" — the sheet behind Parameters ▸ Choose Recipe…. The searchable version of
//  the recipe drawer's lists, in the same three groups: your recipes, your Draw Things
//  configs, and Draw Things' presets. It is also where `custom_configs.json` is picked.
//
//  Loads go through the same projection and Replace as the drawer's, so a recipe does the
//  same thing wherever it's picked.
//

import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ConfigPickerSheet: View {
    @Bindable var vm: GenerateViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var saved: [RecipeEntry] = []
    @State private var custom: [RecipeEntry] = []
    @State private var searchText = ""
    @State private var errorMessage: String?
    /// A load waiting on its diff. Shown in place of the list, so no sheet stacks on this
    /// one; Cancel goes back to the list.
    @State private var pending: RecipeSession.Proposal?

    private var presets: [RecipeEntry] {
        RecipeLibrary.entries(from: DrawThingsPresets.shared.configs, kind: .drawThingsPreset)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Recipes")
                    .font(.headline)
                Spacer()
                Button("Pick custom_configs.json…") { pickFile() }
                    .font(.callout)
                    .help("Lists the configs you saved in Draw Things. They stay in Draw Things\u{2019} file, and are read again each time.")
                Button("Done") { dismiss() }
                    .padding(.leading, 8)
            }
            .padding()

            Divider()

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding()
            }

            if let pending {
                LoadDiffView(title: pending.title, rows: pending.rows,
                             onCancel: { self.pending = nil },
                             onReplace: {
                                 RecipeSession.shared.replace(with: pending, vm: vm)
                                 dismiss()
                             })
                    .padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                list
            }
        }
        .frame(minWidth: 460, minHeight: 560)
        .onAppear {
            saved = RecipeLibrary.savedEntries(from: StoryFlowStorage.shared.loadVariables())
            loadCustom()
        }
    }

    @ViewBuilder
    private var list: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search recipes", text: $searchText)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)

        if !DTPlusCatalog.shared.files.isEmpty {
            Text("Recipes marked On DT+ need Bridge Mode turned on in Draw Things.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)
                .padding(.bottom, 8)
        }

        Divider()

        let groups = [(RecipeLibrary.savedTitle, saved), (RecipeLibrary.customTitle, custom),
                      (RecipeLibrary.presetsTitle, presets)]
            .map { (title: $0.0, entries: RecipeLibrary.filter($0.1, by: searchText)) }
            .filter { !$0.entries.isEmpty }
        if groups.isEmpty {
            ContentUnavailableView.search(text: searchText)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(groups, id: \.title) { group in
                    Section {
                        ForEach(group.entries) { row($0) }
                    } header: {
                        HStack {
                            Text(group.title)
                            Spacer()
                            if group.title == RecipeLibrary.presetsTitle { Text(presetsAge) }
                        }
                    }
                }
            }
        }
    }

    private var presetsAge: String {
        guard let date = DrawThingsPresets.shared.lastRefresh else { return "came with this version" }
        return "updated \(date.formatted(.relative(presentation: .named)))"
    }

    private func row(_ entry: RecipeEntry) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name).font(.callout)
                let summary = RecipeLibrary.summary(of: entry)
                if !summary.isEmpty {
                    Text(summary).font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let label = entry.place.label {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(entry.place.isDoubtful ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    .help(entry.place.help)
            }
            Button("Load") { load(entry) }
                .font(.callout)
                .accessibilityLabel("Load \(entry.name)")
                .accessibilityHint("Shows which settings it replaces first")
        }
    }

    /// Shows what loading `entry` would change. With nothing to change, says so and closes.
    private func load(_ entry: RecipeEntry) {
        let current = RecipeSession.state(of: vm)
        guard let proposed = RecipeLibrary.proposal(fromJSON: entry.json, current: current) else {
            errorMessage = "\u{201C}\(entry.name)\u{201D} isn\u{2019}t a config Tanque can read."
            return
        }
        errorMessage = nil
        let proposal = RecipeSession.Proposal(title: "Load \(entry.name)", proposed: proposed,
                                              rows: RecipeDiff.changes(from: current, to: proposed),
                                              provenance: entry.provenance)
        guard !proposal.rows.isEmpty else {
            RecipeSession.shared.propose(proposal, vm: vm)
            dismiss()
            return
        }
        pending = proposal
    }

    // MARK: — custom_configs.json

    private func pickFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.message = "Select your Draw Things custom_configs.json"
        panel.prompt = "Select"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        AppSettings.shared.dtConfigsBookmark = try? url.bookmarkData(
            options: .withSecurityScope,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        loadCustom()
        errorMessage = custom.isEmpty
            ? "No configs found — check the file is a valid custom_configs.json." : nil
    }

    private func loadCustom() {
        custom = RecipeLibrary.entries(from: DTConfigImporter.customRawFromBookmark(), kind: .drawThingsCustom)
    }
}
