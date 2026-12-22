//
//  LetterFromScriptSheet.swift
//  TanqueStudio
//
//  Paste a Lettering block, or use the scenes' Dialogue and Narrator, and tick
//  the lines to add to the page.
//

import SwiftUI
import SwiftData

struct LetterFromScriptSheet: View {
    let page: StoryPage
    let project: StoryProject
    let geometry: PageGeometry
    var onAdded: ([LetteringItem]) -> Void

    private enum Source: Hashable { case paste, scenes }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var source = Source.paste
    @State private var script = ""
    @State private var skipped: Set<String> = []
    @State private var panelChoice: [String: Int] = [:]

    private var parsed: LetteringScript.Parsed {
        switch source {
        case .paste: return LetteringScript.parse(script)
        case .scenes: return .init(lines: LetteringScriptPlacer.sceneLines(page: page, project: project, geometry: geometry))
        }
    }

    var body: some View {
        let parsed = parsed
        let entries = LetteringScriptPlacer.entries(parsed.lines, page: page, panelCount: geometry.panelRects.count)
            .map { entry in
                var entry = entry
                if let choice = panelChoice[entry.id], geometry.panelRects.indices.contains(choice) {
                    entry.panelIndex = choice
                    entry.missingPanel = nil
                }
                return entry
            }
        let chosen = entries.filter { !$0.isPlaced && !skipped.contains($0.id) }

        VStack(alignment: .leading, spacing: TanqueDS.Spacing.lg) {
            HStack(spacing: 8) {
                Image(systemName: "text.badge.plus").foregroundStyle(TanqueDS.Color.brass)
                Text("Letter from Script").tanqueSectionLabel()
                Spacer()
                TanqueSegmented(selection: $source, options: [(.paste, "Paste"), (.scenes, "Scenes")])
            }

            if source == .paste {
                TextEditor(text: $script)
                    .font(TanqueDS.Font.body)
                    .scrollContentBackground(.hidden)
                    .padding(4)
                    .frame(height: 130)
                    .background(TanqueDS.Color.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: TanqueDS.Layout.inputCornerRadius))
                    .overlay(RoundedRectangle(cornerRadius: TanqueDS.Layout.inputCornerRadius)
                        .strokeBorder(TanqueDS.Color.surfaceBorder, lineWidth: 1))
                    .accessibilityLabel("Script")
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if entries.isEmpty && parsed.unread.isEmpty {
                        Text(emptyText)
                            .foregroundStyle(TanqueDS.Color.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    ForEach(entries) { row($0) }
                    if !parsed.unread.isEmpty {
                        Label("Not used: these lines don’t match the format.", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(TanqueDS.Color.brass)
                            .padding(.top, entries.isEmpty ? 0 : 6)
                        ForEach(Array(parsed.unread.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .foregroundStyle(TanqueDS.Color.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .font(TanqueDS.Font.bodySmall)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack {
                Text(status(entries, chosen: chosen.count))
                    .font(TanqueDS.Font.bodySmall)
                    .foregroundStyle(TanqueDS.Color.textSecondary)
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(chosen.isEmpty ? "Add" : "Add \(chosen.count)") {
                    onAdded(LetteringScriptPlacer.place(chosen, on: page, geometry: geometry,
                                                        style: .decode(project.letteringStyleJSON), context: modelContext))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .tint(TanqueDS.Color.brass)
                .disabled(chosen.isEmpty)
            }
        }
        .padding(TanqueDS.Spacing.lg)
        .frame(width: 620, height: 540)
        .background(TanqueDS.Color.surface1)
        // Painted dark, so system controls must draw for a dark background.
        .environment(\.colorScheme, .dark)
    }

    private var emptyText: String {
        switch source {
        case .paste:
            return """
            Paste a page’s Lettering block, one balloon per line:

            - **Caption:** The harbour, midnight.
            - **Caption (panel 2):** Meanwhile…
            - **Hob:** Nobody gets out tonight.
            - **Hob (thought):** I hope.
            - **Sound effect:** Boom!
            """
        case .scenes:
            return "The scenes on this page have no Dialogue or Narrator text."
        }
    }

    private func status(_ entries: [LetteringScriptPlacer.Entry], chosen: Int) -> String {
        let placed = entries.filter(\.isPlaced).count
        return placed == 0 ? "" : "\(placed) already on the page"
    }

    private func row(_ entry: LetteringScriptPlacer.Entry) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Toggle(isOn: Binding(
                get: { !entry.isPlaced && !skipped.contains(entry.id) },
                set: { if $0 { skipped.remove(entry.id) } else { skipped.insert(entry.id) } }
            )) { Text("Add \(entry.line.label): \(entry.line.text)") }
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(entry.isPlaced)
            Image(systemName: entry.line.kind.symbol)
                .foregroundStyle(TanqueDS.Color.brass)
                .frame(width: 16)
                .help(entry.line.kind.label)
            Text(entry.line.label)
                .foregroundStyle(TanqueDS.Color.textSecondary)
                .lineLimit(2)
                .frame(width: 96, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.line.text)
                    .foregroundStyle(TanqueDS.Color.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if let missing = entry.missingPanel {
                    Text("This page has no panel \(missing).").foregroundStyle(TanqueDS.Color.brass)
                }
            }
            Spacer(minLength: 0)
            if entry.isPlaced {
                Text("On the page").foregroundStyle(TanqueDS.Color.textMuted)
            } else if geometry.panelRects.count > 1 {
                Picker("Panel", selection: Binding(get: { entry.panelIndex }, set: { panelChoice[entry.id] = $0 })) {
                    ForEach(geometry.panelRects.indices, id: \.self) { index in
                        Text("Panel \(geometry.panelRects[index].panel.id)").tag(index)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
            }
        }
        .opacity(entry.isPlaced ? 0.55 : 1)
    }
}
