//
//  ParameterSearchField.swift
//  Tanque Studio
//
//  The recipe's "+ Parameter" field: search every Draw Things setting by name, key or a
//  word for it. A setting Generate has a section for opens that section; one it doesn't
//  is added to the recipe as an extra, at its recommended value.
//
//  ↑/↓/Return/Esc go through `CommandBarKeyMonitor`: the field editor takes them as
//  moveUp/moveDown/cancelOperation before SwiftUI's `onKeyPress` sees them.
//

import SwiftUI

struct ParameterSearchField: View {
    /// What a row says it will do: "in Parameters", "set", "add".
    let caption: (DTConfigKey) -> String
    let onPick: (DTConfigKey) -> Void

    @State private var query = ""
    @State private var highlighted = 0
    @State private var keys = CommandBarKeyMonitor()
    @FocusState private var focused: Bool

    /// Eight rows at most: past that the drawer scrolls, and a sharper word is quicker.
    private var results: [DTConfigKey] { Array(DTConfigKeyCatalog.search(query).prefix(8)) }

    var body: some View {
        let results = results
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "plus")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(DashboardDS.muted)
                    .accessibilityHidden(true)
                TextField("Parameter", text: $query,
                          prompt: Text("Parameter\u{2026} clip skip, teacache, fps"))
                    .textFieldStyle(.plain)
                    .font(TanqueDS.Font.mono(11))
                    .focused($focused)
                    .accessibilityLabel("Add a parameter")
                    .accessibilityHint("Searches every Draw Things setting. Up and down arrows choose, Return opens or adds it, Escape clears.")
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(DashboardDS.muted)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear parameter search")
                }
            }
            .padding(6)
            .background(DashboardDS.surf2, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7)
                .strokeBorder(focused ? DashboardDS.brassDim : DashboardDS.border, lineWidth: 1))

            if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                if results.isEmpty {
                    Text("No Draw Things setting matches \u{201C}\(query)\u{201D}")
                        .font(TanqueDS.Font.mono(10.5))
                        .foregroundStyle(DashboardDS.muted)
                        .padding(.vertical, 2)
                } else {
                    VStack(spacing: 1) {
                        ForEach(Array(results.enumerated()), id: \.element.key) { index, row in
                            resultRow(row, isHighlighted: index == min(highlighted, results.count - 1))
                        }
                    }
                }
            }
        }
        .onChange(of: query) { highlighted = 0 }
        .onChange(of: focused) { _, isFocused in
            if isFocused { keys.start(handle) } else { keys.stop() }
        }
        .onDisappear { keys.stop() }
    }

    private func resultRow(_ row: DTConfigKey, isHighlighted: Bool) -> some View {
        let caption = caption(row)
        return Button { pick(row) } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.label)
                        .font(TanqueDS.Font.mono(11))
                        .foregroundStyle(DashboardDS.text)
                        .lineLimit(1)
                    if let usedBy = row.usedBy {
                        Text(usedBy)
                            .font(TanqueDS.Font.mono(9.5))
                            .foregroundStyle(DashboardDS.muted)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                Spacer(minLength: 4)
                Text(caption)
                    .font(TanqueDS.Font.mono(9.5))
                    .foregroundStyle(row.isModelled ? DashboardDS.muted : DashboardDS.brass)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isHighlighted ? DashboardDS.brassSubtle : Color.clear,
                        in: RoundedRectangle(cornerRadius: 5))
            .contentShape(RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(row.label)
        .accessibilityValue(caption)
        .accessibilityHint(row.isModelled ? "Opens its section of the drawer" : "Adds it to the recipe at its recommended value")
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
    }

    /// Keys only while the field has focus, which is when the monitor runs.
    private func handle(_ key: CommandBarKeyMonitor.Key) -> Bool {
        let results = results
        switch key {
        case .down:
            guard !results.isEmpty else { return false }
            highlighted = min(highlighted + 1, results.count - 1)
            return true
        case .up:
            guard !results.isEmpty else { return false }
            highlighted = max(highlighted - 1, 0)
            return true
        case .return:
            guard !results.isEmpty else { return false }
            pick(results[min(highlighted, results.count - 1)])
            return true
        case .escape:
            if query.isEmpty { focused = false } else { query = "" }
            return true
        }
    }

    private func pick(_ row: DTConfigKey) {
        query = ""
        focused = false
        onPick(row)
    }
}
