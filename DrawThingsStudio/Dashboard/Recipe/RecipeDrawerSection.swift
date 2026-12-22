//
//  RecipeDrawerSection.swift
//  Tanque Studio
//
//  The Generate drawer's RECIPE section: what differs from Draw Things' recommended
//  settings for this model, as chips, plus loading and saving recipes.
//
//  A second way in, never a replacement: every chip's popover ends in "Open ‹section›",
//  which expands that section of the drawer and scrolls to it.
//

import SwiftUI

struct RecipeDrawerSection: View {
    @Bindable var vm: GenerateViewModel
    /// Expands a drawer section and scrolls to it.
    let reveal: (RecipeSection) -> Void

    @State private var session = RecipeSession.shared
    @State private var showMatching = false
    @State private var showSaved = false
    @State private var openChipID: String?
    /// Both chip lists as they were when a popover opened. Held while it's open, so a
    /// chip whose value crosses the recommended one mid-edit doesn't move lists and
    /// vanish from under its own popover.
    @State private var frozen: (differing: [String], matching: [String])?
    @State private var showingSave = false
    @State private var showingPaste = false
    @State private var savedVariables: [WorkflowVariable] = []
    @State private var pendingDelete: RecipeEntry?
    @State private var errorMessage: String?

    private var current: RecipeState { RecipeSession.state(of: vm) }
    private var baseline: RecipeBaseline { RecipeBaselineResolver.resolve(for: current) }

    var body: some View {
        let current = current
        let baseline = baseline
        let differing = frozen.map { Self.items($0.differing) }
            ?? RecipeDiff.differences(current, from: baseline.state)
        let matching = frozen.map { Self.items($0.matching) }
            ?? RecipeDiff.matching(current, to: baseline.state)

        VStack(alignment: .leading, spacing: 10) {
            header(baseline: baseline, current: current)

            if differing.isEmpty {
                Text("Everything is at the recommended settings.")
                    .font(TanqueDS.Font.mono(11))
                    .foregroundStyle(DashboardDS.muted2)
            } else {
                ChipFlowLayout {
                    ForEach(differing) { item in
                        chip(item, current: current, baseline: baseline, emphasized: true)
                    }
                }
            }

            if !matching.isEmpty {
                Button {
                    showMatching.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: showMatching ? "chevron.down" : "chevron.right")
                            .font(.system(size: 8, weight: .semibold))
                        Text("\(matching.count) at recommended")
                    }
                    .font(TanqueDS.Font.mono(10.5))
                    .foregroundStyle(DashboardDS.muted)
                    .padding(.vertical, 2)
                }
                .buttonStyle(.dashboardPlain)
                .accessibilityLabel("\(matching.count) settings at recommended")
                .accessibilityValue(showMatching ? "shown" : "hidden")

                if showMatching {
                    ChipFlowLayout {
                        ForEach(matching) { item in
                            chip(item, current: current, baseline: baseline, emphasized: false)
                        }
                    }
                }
            }

            ParameterSearchField(caption: { searchCaption($0, current: current) },
                                 onPick: { pickParameter($0, current: current, baseline: baseline) })

            Rectangle().fill(DashboardDS.border).frame(height: 1).padding(.vertical, 2)

            recipesRow
            if showSaved { savedList }
        }
        .onAppear { reloadSaved() }
        .confirmationDialog(
            "Delete \u{201C}\(pendingDelete?.name ?? "")\u{201D}?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete Recipe", role: .destructive) { deletePending() }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("It also leaves the \u{201C}Use a recipe\u{2026}\u{201D} menus in the Render Queue and Story Studio. This can\u{2019}t be undone.")
        }
        .alert("Couldn\u{2019}t change recipes", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: Header

    private func header(baseline: RecipeBaseline, current: RecipeState) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(baseline.preset == nil ? "vs Draw Things defaults (no preset for this model)" : baseline.label)
                .font(TanqueDS.Font.mono(10.5))
                .foregroundStyle(DashboardDS.muted)
                .lineLimit(2)
                .help(baseline.explanation)
                .accessibilityLabel(baseline.explanation)
            if let provenance = provenanceLine(current: current) {
                Text(provenance)
                    .font(TanqueDS.Font.mono(10.5))
                    .foregroundStyle(DashboardDS.muted2)
                    .lineLimit(2)
            }
        }
    }

    private static func items(_ ids: [String]) -> [RecipeItem] {
        RecipeCatalog.allItems.filter { ids.contains($0.id) }
    }

    /// Where the settings came from, for the loads the drawer handles. Once they've
    /// been changed since, it stops claiming a source they no longer match.
    private func provenanceLine(current: RecipeState) -> String? {
        guard let load = session.lastLoad else { return nil }
        return RecipeDiff.changes(from: load.state, to: current).isEmpty ? load.provenance : "Edited in Generate"
    }

    // MARK: Chips

    private func chip(_ item: RecipeItem, current: RecipeState, baseline: RecipeBaseline,
                      emphasized: Bool) -> some View {
        let isOpen = Binding(
            get: { openChipID == item.id },
            set: { open in
                if open {
                    openChip(item.id, current: current, baseline: baseline)
                } else if openChipID == item.id {
                    openChipID = nil
                    frozen = nil
                    dropEmptyText(item)
                }
            })
        // Talk to the studio changed it, and it still holds that value.
        let talked = TalkMarks.shared.isMarked(item.id, in: current)
        return Button {
            isOpen.wrappedValue = true
        } label: {
            Text(item.chip(current))
                .font(emphasized ? TanqueDS.Font.monoMedium(11) : TanqueDS.Font.mono(11))
                .foregroundStyle(emphasized ? DashboardDS.brass : DashboardDS.muted2)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(emphasized ? DashboardDS.brassSubtle : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(talked ? DashboardDS.orange
                                  : emphasized ? DashboardDS.brassDim : DashboardDS.border2,
                                  lineWidth: talked ? 1.5 : 1))
                .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .help("\(item.label): \(item.value(current)). Recommended: \(item.value(baseline.state))"
              + (talked ? ". Changed by Talk." : ""))
        .accessibilityLabel("\(item.label), \(item.value(current))")
        .accessibilityValue((emphasized ? "differs from recommended \(item.value(baseline.state))" : "at recommended")
                            + (talked ? ", changed by Talk" : ""))
        .accessibilityHint(item.section.map {
            "Shows the recommended value, a quick edit, and a way to the \($0.title) section"
        } ?? "Shows the recommended value, a quick edit, and Remove")
        .popover(isPresented: isOpen, arrowEdge: .bottom) {
            RecipeChipPopover(vm: vm, item: item, baseline: baseline,
                              open: {
                                  isOpen.wrappedValue = false
                                  if let section = item.section { reveal(section) }
                              },
                              close: { isOpen.wrappedValue = false })
        }
    }

    /// Opens a chip's popover, holding both lists as they are so it stays put.
    private func openChip(_ id: String, current: RecipeState, baseline: RecipeBaseline) {
        frozen = (RecipeDiff.differences(current, from: baseline.state).map(\.id),
                  RecipeDiff.matching(current, to: baseline.state).map(\.id))
        openChipID = id
    }

    /// A text extra added and left empty sends nothing; take it back out of the recipe.
    private func dropEmptyText(_ item: RecipeItem) {
        guard let key = item.extra?.key,
              let text = vm.config.extras[key]?.stringValue,
              text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return }
        vm.config.extras[key] = nil
    }

    // MARK: + Parameter

    private func searchCaption(_ row: DTConfigKey, current: RecipeState) -> String {
        if let section = row.section { return "in \(section.title)" }
        return current.config.extras[row.key] == nil ? "add" : "set"
    }

    /// A setting with a section opens it. An extra not yet set is added at its
    /// recommended value; either way its chip's popover opens for the edit.
    private func pickParameter(_ row: DTConfigKey, current: RecipeState, baseline: RecipeBaseline) {
        if let section = row.section {
            reveal(section)
            return
        }
        let id = "extra.\(row.key)"
        if vm.config.extras[row.key] == nil {
            vm.config.extras[row.key] = baseline.state.config.sentValue(forExtra: row.key) ?? .string("")
        }
        let state = RecipeSession.state(of: vm)
        if !RecipeDiff.differences(state, from: baseline.state).contains(where: { $0.id == id }) {
            showMatching = true
        }
        // After the chip it opens on has been laid out.
        DispatchQueue.main.async {
            openChip(id, current: state, baseline: baseline)
        }
    }

    // MARK: Recipes

    private var recipesRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                showSaved.toggle()
                if showSaved { reloadSaved() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: showSaved ? "chevron.down" : "chevron.right")
                        .font(.system(size: 8, weight: .semibold))
                    Text("Your recipes (\(savedEntries.count))")
                }
                .font(TanqueDS.Font.monoSemiBold(10.5))
                .foregroundStyle(DashboardDS.muted2)
                .padding(.vertical, 2)
            }
            .buttonStyle(.dashboardPlain)
            .accessibilityLabel("Your recipes, \(savedEntries.count)")
            .accessibilityValue(showSaved ? "shown" : "hidden")

            HStack(spacing: 8) {
                Button("Save\u{2026}") { showingSave = true }
                    .buttonStyle(DashboardGhostButtonStyle())
                    .fixedSize()
                    .help("Save the current settings as a recipe. It also appears in \u{201C}Use a recipe\u{2026}\u{201D} in the Render Queue and Story Studio.")
                    .accessibilityLabel("Save current settings as a recipe")
                    .popover(isPresented: $showingSave, arrowEdge: .bottom) {
                        RecipeSavePopover(vm: vm, existingNames: Set(savedVariables.map(\.name)),
                                          onSaved: { reloadSaved(); showSaved = true })
                    }

                Button("Paste as Recipe\u{2026}") { showingPaste = true }
                    .buttonStyle(DashboardGhostButtonStyle())
                    .fixedSize()
                    .help("Save a config copied in Draw Things as a recipe. Generate\u{2019}s settings stay as they are.")
                    .popover(isPresented: $showingPaste, arrowEdge: .bottom) {
                        RecipePastePopover(existingNames: Set(savedVariables.map(\.name)),
                                           onSaved: { reloadSaved(); showSaved = true })
                    }

                Spacer(minLength: 0)

                moreMenu
            }
        }
    }

    /// Read-only sources: your Draw Things configs and Draw Things' presets. A borderless
    /// menu with no outline — an AppKit-backed Menu only takes clicks on its title.
    private var moreMenu: some View {
        Menu {
            let custom = DTConfigImporter.customRawFromBookmark()
            Section(RecipeLibrary.customTitle) {
                if custom.isEmpty {
                    Button("Pick custom_configs.json\u{2026}") { vm.showConfigPicker = true }
                } else {
                    Menu("\(custom.count) config\(custom.count == 1 ? "" : "s")") {
                        RecipePlaceGroups(entries: RecipeLibrary.entries(from: custom, kind: .drawThingsCustom),
                                          choose: load)
                    }
                }
            }
            Menu(RecipeLibrary.presetsTitle) {
                RecipePlaceGroups(entries: RecipeLibrary.entries(from: DrawThingsPresets.shared.configs,
                                                                 kind: .drawThingsPreset), choose: load)
            }
        } label: {
            Text("More")
                .font(TanqueDS.Font.monoSemiBold(11))
                .foregroundStyle(DashboardDS.brass)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Load one of your Draw Things configs or a Draw Things preset. Shows what changes first.")
        .accessibilityLabel("More recipes")
    }

    private var savedEntries: [RecipeEntry] { RecipeLibrary.savedEntries(from: savedVariables) }

    private var savedList: some View {
        VStack(alignment: .leading, spacing: 0) {
            if savedEntries.isEmpty {
                Text("No saved recipes yet. Save\u{2026} keeps the current settings.")
                    .font(TanqueDS.Font.mono(10.5))
                    .foregroundStyle(DashboardDS.muted)
                    .padding(.vertical, 4)
            }
            ForEach(savedEntries) { entry in
                Button { load(entry) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(entry.name)
                                .font(TanqueDS.Font.mono(11))
                                .foregroundStyle(DashboardDS.text)
                                .lineLimit(1)
                            if case .saved(_, true) = entry.kind {
                                Text("built-in")
                                    .font(TanqueDS.Font.mono(9.5))
                                    .foregroundStyle(DashboardDS.muted)
                            }
                            Spacer(minLength: 0)
                            if let label = entry.place.label {
                                Text(label)
                                    .font(TanqueDS.Font.mono(9.5))
                                    .foregroundStyle(entry.place.isDoubtful ? DashboardDS.orange : DashboardDS.muted)
                                    .fixedSize()
                            }
                        }
                        if let note = entry.notes?.split(separator: "\n").first {
                            Text(String(note))
                                .font(TanqueDS.Font.mono(9.5))
                                .foregroundStyle(DashboardDS.muted)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                    .padding(.horizontal, 4)
                }
                .buttonStyle(.dashboardPlain)
                .help("Load \u{201C}\(entry.name)\u{201D}. Shows what changes first. \(entry.place.help)")
                .accessibilityLabel(["Load recipe \(entry.name)", entry.place.label].compactMap { $0 }.joined(separator: ", "))
                .accessibilityHint(entry.isDeletable ? "Shows what changes first. Delete is in the context menu." : "Shows what changes first.")
                .contextMenu {
                    Button("Load") { load(entry) }
                    if entry.isDeletable {
                        Divider()
                        Button("Delete\u{2026}", role: .destructive) { pendingDelete = entry }
                    }
                }
            }
        }
    }

    // MARK: Actions

    private func load(_ entry: RecipeEntry) {
        guard let proposed = RecipeLibrary.proposal(fromJSON: entry.json, current: current) else {
            vm.transientWarning = "\u{201C}\(entry.name)\u{201D} isn\u{2019}t a config Tanque can read."
            return
        }
        session.propose(title: "Load \(entry.name)", proposed: proposed,
                        provenance: entry.provenance, vm: vm)
    }

    private func reloadSaved() {
        savedVariables = StoryFlowStorage.shared.loadVariables()
    }

    private func deletePending() {
        guard let entry = pendingDelete, case .saved(let id, false) = entry.kind else { return }
        pendingDelete = nil
        do {
            try StoryFlowStorage.shared.deleteVariable(id: id)
            session.forgetSource(entry.provenance)
        } catch {
            errorMessage = error.localizedDescription
        }
        reloadSaved()
    }
}

// MARK: - Chip popover

struct RecipeChipPopover: View {
    @Bindable var vm: GenerateViewModel
    let item: RecipeItem
    let baseline: RecipeBaseline
    let open: () -> Void
    let close: () -> Void

    private var current: RecipeState { RecipeSession.state(of: vm) }

    var body: some View {
        let current = current
        let atRecommended = item.value(current) == item.value(baseline.state)
        VStack(alignment: .leading, spacing: 10) {
            Text(item.label.uppercased())
                .font(TanqueDS.Font.monoSemiBold(11))
                .tracking(0.5)
                .foregroundStyle(DashboardDS.text)
                .accessibilityAddTraits(.isHeader)

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 4) {
                GridRow {
                    Text("Now").foregroundStyle(DashboardDS.muted)
                    Text(item.value(current)).foregroundStyle(DashboardDS.text)
                }
                GridRow {
                    Text("Recommended").foregroundStyle(DashboardDS.muted)
                    Text(item.value(baseline.state)).foregroundStyle(DashboardDS.text)
                }
            }
            .font(TanqueDS.Font.mono(11))
            .textSelection(.enabled)

            if item.isAuto(current) {
                Text("Left to Tanque, which decides by model.")
                    .font(TanqueDS.Font.mono(10))
                    .foregroundStyle(DashboardDS.muted)
            }
            if let row = item.extra {
                Text(extraCaption(row))
                    .font(TanqueDS.Font.mono(10))
                    .foregroundStyle(DashboardDS.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 260, alignment: .leading)
            }

            editor

            HStack(spacing: 8) {
                Button("Reset to recommended") {
                    var state = current
                    item.copy(baseline.state, &state)
                    vm.config = state.config
                    vm.randomizeSeed = state.randomizeSeed
                }
                .buttonStyle(DashboardGhostButtonStyle())
                .fixedSize()
                .disabled(atRecommended)
                // The shared ghost style draws the same whether enabled or not.
                .opacity(atRecommended ? 0.45 : 1)
                .accessibilityHint("Sets \(item.label) to \(item.value(baseline.state))")

                if let section = item.section {
                    Button("Open \(section.title)", action: open)
                        .buttonStyle(.dashboardPlain)
                        .font(TanqueDS.Font.monoSemiBold(11))
                        .foregroundStyle(DashboardDS.brass)
                        .padding(.horizontal, 4)
                        .accessibilityHint("Expands that section of the drawer and scrolls to it")
                } else if let key = item.extra?.key, vm.config.extras[key] != nil {
                    Button("Remove") {
                        // Commit a half-typed value first, so the field can't write it
                        // back after the extra is gone.
                        NSApp.keyWindow?.makeFirstResponder(nil)
                        vm.config.extras[key] = nil
                        close()
                    }
                    .buttonStyle(.dashboardPlain)
                    .font(TanqueDS.Font.monoSemiBold(11))
                    .foregroundStyle(DashboardDS.brass)
                    .padding(.horizontal, 4)
                    .accessibilityHint("Takes \(item.label) out of the recipe; Draw Things\u{2019} default applies")
                }
            }
        }
        .padding(14)
        .frame(minWidth: 240, alignment: .leading)
        .background(DashboardDS.bg)
    }

    /// What an extra is for, and whether its range is Draw Things' or ours.
    private func extraCaption(_ row: DTConfigKey) -> String {
        var parts: [String] = []
        if let usedBy = row.usedBy { parts.append(usedBy + ".") }
        if row.rangeIsOurs, let range = row.range {
            let number: (Double) -> String = {
                $0.formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
            }
            parts.append("The \(number(range.lowerBound))\u{2013}\(number(range.upperBound)) range is Tanque\u{2019}s, not Draw Things\u{2019}.")
        }
        if vm.config.extras[row.key] == nil && !item.isAuto(RecipeSession.state(of: vm)) {
            parts.append("Not set here, so Draw Things\u{2019} default applies.")
        } else if !vm.config.extraTakesEffect(row.key),
                  let parent = row.parent.flatMap({ DTConfigKeyCatalog.row($0)?.label }) {
            parts.append("No effect while \(parent) is off.")
        }
        return parts.joined(separator: " ")
    }

    /// The number and text editors skip a write that changes nothing. A focused field
    /// commits its value as the popover closes: after Remove, that would put the extra
    /// it just took out straight back (at the default it shows).
    @ViewBuilder private var editor: some View {
        switch item.editor {
        case .stepper(let get, let set, let step, let range):
            RecipeStepper(label: item.label, value: Binding(
                get: { get(vm.config) },
                set: { new in
                    let clamped = min(max(new, range.lowerBound), range.upperBound)
                    if clamped != get(vm.config) { set(&vm.config, clamped) }
                }),
                step: step, range: range)
        case .toggle(let get, let set):
            Toggle(isOn: Binding(get: { get(vm.config) }, set: { set(&vm.config, $0) })) {
                Text("On")
                    .font(TanqueDS.Font.mono(11))
                    .foregroundStyle(DashboardDS.muted2)
            }
            .toggleStyle(.dashboardCheckbox)
            .accessibilityLabel(item.label)
        case .choice(let options, let get, let set):
            Picker(item.label, selection: Binding(get: { get(vm.config) }, set: { set(&vm.config, $0) })) {
                ForEach(options, id: \.self) { Text($0).tag($0) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
            .accessibilityLabel(item.label)
        case .text(let suggestions, let get, let set):
            HStack(spacing: 6) {
                TextField(item.label, text: Binding(
                    get: { get(vm.config) },
                    set: { new in if new != get(vm.config) { set(&vm.config, new) } }),
                          prompt: Text(suggestions.isEmpty ? "Text" : "File name"))
                    .textFieldStyle(.roundedBorder)
                    .font(TanqueDS.Font.mono(11))
                    .frame(width: 200)
                    .accessibilityLabel(item.label)
                if !suggestions.isEmpty {
                    Menu {
                        ForEach(suggestions, id: \.self) { file in
                            Button(file) { set(&vm.config, file) }
                        }
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel("Draw Things \(item.label.lowercased()) files")
                }
            }
        case .randomize:
            Picker("Seed", selection: Binding(
                get: { vm.randomizeSeed },
                set: { randomize in
                    vm.randomizeSeed = randomize
                    if !randomize && vm.config.seed < 0 {
                        vm.config.seed = Int(UInt32.random(in: 0...UInt32.max))
                    }
                })) {
                Text("Randomize").tag(true)
                Text("Lock").tag(false)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 180)
            .accessibilityLabel("Seed")
        case nil:
            EmptyView()
        }
    }
}

/// −  value  + with the drawer slider's own step and range.
private struct RecipeStepper: View {
    let label: String
    @Binding var value: Double
    let step: Double
    let range: ClosedRange<Double>

    private var places: Int {
        step >= 1 ? 0 : (step >= 0.1 ? 1 : 2)
    }

    var body: some View {
        HStack(spacing: 6) {
            stepButton("minus", delta: -step)
                .accessibilityLabel("Decrease \(label)")
            TextField(label, value: $value, format: .number.precision(.fractionLength(places)))
                .textFieldStyle(.roundedBorder)
                .font(TanqueDS.Font.mono(11))
                .multilineTextAlignment(.center)
                .frame(width: 70)
                .accessibilityLabel(label)
            stepButton("plus", delta: step)
                .accessibilityLabel("Increase \(label)")
        }
    }

    private func stepButton(_ symbol: String, delta: Double) -> some View {
        Button {
            // Snap to the step grid, counted from the range's floor, so 0.30 + 0.01 stays
            // 0.31 (not 0.31000000000000005) and 1…255 by 2 stays on odd numbers.
            let floor = range.lowerBound
            let next = floor + ((value + delta - floor) / step).rounded() * step
            value = min(max(next, range.lowerBound), range.upperBound)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(DashboardDS.muted2)
                .frame(width: 22, height: 22)
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(DashboardDS.border2, lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Save popover

struct RecipeSavePopover: View {
    @Bindable var vm: GenerateViewModel
    let existingNames: Set<String>
    let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var error: String?
    @FocusState private var nameFocused: Bool

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var nameTaken: Bool { existingNames.contains(trimmed) }

    var body: some View {
        let state = RecipeSession.state(of: vm)
        let provenance = RecipeLibrary.provenance(current: state, lastLoad: RecipeSession.shared.lastLoad)
        VStack(alignment: .leading, spacing: 10) {
            Text("SAVE RECIPE")
                .font(TanqueDS.Font.monoSemiBold(11))
                .tracking(0.5)
                .foregroundStyle(DashboardDS.text)
                .accessibilityAddTraits(.isHeader)
            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .font(TanqueDS.Font.mono(11))
                .frame(width: 240)
                .focused($nameFocused)
                .onSubmit(save)
                .accessibilityLabel("Recipe name")
            Text(nameTaken ? "A recipe already has this name." : provenance)
                .font(TanqueDS.Font.mono(10))
                .foregroundStyle(nameTaken ? DashboardDS.red : DashboardDS.muted)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 240, alignment: .leading)
            // String(seed): an Int interpolated into Text's localized key gets digit
            // grouping ("463,841,374"), which the chip and Parameters don't show.
            Text(state.randomizeSeed ? "Saved with a random seed." : "Saved with seed \(String(state.config.seed)) locked.")
                .font(TanqueDS.Font.mono(10))
                .foregroundStyle(DashboardDS.muted)
            if let error {
                Text(error)
                    .font(TanqueDS.Font.mono(10))
                    .foregroundStyle(DashboardDS.red)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(DashboardGhostButtonStyle())
                    .fixedSize()
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .buttonStyle(DashboardPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmed.isEmpty || nameTaken)
            }
        }
        .padding(14)
        .background(DashboardDS.bg)
        .onAppear {
            name = RecipeLibrary.suggestedName(for: state, existing: existingNames)
            DispatchQueue.main.async { nameFocused = true }
        }
    }

    private func save() {
        guard !trimmed.isEmpty, !nameTaken else { return }
        let state = RecipeSession.state(of: vm)
        let provenance = RecipeLibrary.provenance(current: state, lastLoad: RecipeSession.shared.lastLoad)
        guard let variable = RecipeLibrary.makeVariable(name: trimmed, state: state, provenance: provenance) else {
            error = "Couldn\u{2019}t encode the current settings."
            return
        }
        do {
            try StoryFlowStorage.shared.saveVariable(variable)
            onSaved()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Paste popover

/// Saves the config on the clipboard as a recipe, without loading it into Generate.
struct RecipePastePopover: View {
    let existingNames: Set<String>
    let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var pasted: RecipeLibrary.PastedRecipe?
    @State private var name = ""
    @State private var error: String?
    @FocusState private var nameFocused: Bool

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var nameTaken: Bool { existingNames.contains(trimmed) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("PASTE AS RECIPE")
                .font(TanqueDS.Font.monoSemiBold(11))
                .tracking(0.5)
                .foregroundStyle(DashboardDS.text)
                .accessibilityAddTraits(.isHeader)
            if let pasted {
                TextField("Name", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .font(TanqueDS.Font.mono(11))
                    .focused($nameFocused)
                    .onSubmit(save)
                    .accessibilityLabel("Recipe name")
                caption(nameTaken ? "A recipe already has this name." : pasted.summary,
                        color: nameTaken ? DashboardDS.red : DashboardDS.muted)
                caption(pasted.seed.map { "Seed \(String($0)) comes with it, locked." } ?? "Uses a random seed.")
            } else {
                caption("There\u{2019}s no Draw Things config on the clipboard. In Draw Things, copy the configuration, then try again.")
            }
            if let error { caption(error, color: DashboardDS.red) }
            HStack {
                if pasted == nil {
                    Button("Try Again", action: readClipboard)
                        .buttonStyle(DashboardGhostButtonStyle())
                        .fixedSize()
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(DashboardGhostButtonStyle())
                    .fixedSize()
                    .keyboardShortcut(.cancelAction)
                if pasted != nil {
                    Button("Save", action: save)
                        .buttonStyle(DashboardPrimaryButtonStyle())
                        .keyboardShortcut(.defaultAction)
                        .disabled(trimmed.isEmpty || nameTaken)
                }
            }
        }
        .frame(width: 260)
        .padding(14)
        .background(DashboardDS.bg)
        .onAppear(perform: readClipboard)
    }

    private func caption(_ text: String, color: Color = DashboardDS.muted) -> some View {
        Text(text)
            .font(TanqueDS.Font.mono(10))
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func readClipboard() {
        pasted = NSPasteboard.general.string(forType: .string).flatMap(RecipeLibrary.pastedRecipe(from:))
        guard let pasted else { return }
        name = RecipeLibrary.suggestedName(for: pasted, existing: existingNames)
        DispatchQueue.main.async { nameFocused = true }
    }

    private func save() {
        guard let pasted, !trimmed.isEmpty, !nameTaken else { return }
        guard let variable = RecipeLibrary.makeVariable(name: trimmed, pasted: pasted) else {
            error = "Couldn\u{2019}t save this config."
            return
        }
        do {
            try StoryFlowStorage.shared.saveVariable(variable)
            onSaved()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
