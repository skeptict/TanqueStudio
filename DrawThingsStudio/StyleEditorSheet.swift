//
//  StyleEditorSheet.swift
//  TanqueStudio
//
//  Add one of your own styles to the Style Browser, or edit any style. Changes go
//  to the overlay (StyleLibraryOverlay), never to the bundled library.
//

import SwiftUI

enum StyleEditorTarget: Identifiable {
    case add
    case edit(StyleEntry)

    var id: String {
        switch self {
        case .add: return "add"
        case .edit(let style): return "edit-\(style.key)"
        }
    }
}

struct StyleEditorSheet: View {
    let target: StyleEditorTarget
    let controller: StyleBrowserController

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var prompt = ""
    @State private var section = ""
    @State private var error: String?
    @FocusState private var nameFocused: Bool

    private var editing: StyleEntry? {
        if case .edit(let style) = target { return style }
        return nil
    }

    private var original: StyleEntry? { editing.flatMap(controller.original(of:)) }

    private var title: String {
        guard let editing else { return "New Style" }
        return editing.isUserAdded ? "Edit Your Style" : "Edit Style"
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: TanqueDS.Spacing.md) {
            Text(title).font(TanqueDS.Font.monoSemiBold(15)).foregroundStyle(DashboardDS.text)

            field("NAME") {
                TextField("", text: $name, prompt: Text("e.g. Risograph Zine").foregroundStyle(DashboardDS.muted))
                    .textFieldStyle(.plain)
                    .font(TanqueDS.Font.body)
                    .foregroundStyle(DashboardDS.text)
                    .focused($nameFocused)
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(DashboardDS.border, lineWidth: 1))
            }

            field("CATEGORY") {
                Picker("", selection: $section) {
                    ForEach(controller.categories, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .help("Which group of the gallery it sits in.")
            }

            field("STYLE PARAGRAPH") {
                TextEditor(text: $prompt)
                    .font(TanqueDS.Font.body)
                    .foregroundStyle(DashboardDS.text)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .frame(minHeight: 150)
                    .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(DashboardDS.border, lineWidth: 1))
                    .tanqueTextActions($prompt, tint: DashboardDS.brass)
                Text("Describe the look — medium, technique, palette, era. Leave the subject out: each set supplies its own. It's sent as \u{201C}Style: name: paragraph. Subject: …\u{201D}.")
                    .font(TanqueDS.Font.bodySmall)
                    .foregroundStyle(DashboardDS.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let original, controller.origin(of: editing!) == .edited {
                Text("Edited from \u{201C}\(original.name)\u{201D}. Revert to original is in the card's right-click menu.")
                    .font(TanqueDS.Font.bodySmall).foregroundStyle(DashboardDS.muted)
            } else if editing.map({ !$0.isUserAdded }) == true {
                Text("Your edit is kept apart from the bundled library, and can be reverted at any time.")
                    .font(TanqueDS.Font.bodySmall).foregroundStyle(DashboardDS.muted)
            }

            if let error {
                Text(error).font(TanqueDS.Font.bodySmall).foregroundStyle(DashboardDS.red)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(DashboardGhostButtonStyle())
                    .fixedSize()
                    .keyboardShortcut(.cancelAction)
                Button(editing == nil ? "Add Style" : "Save") { save() }
                    .buttonStyle(DashboardPrimaryButtonStyle())
                    .fixedSize()
                    .disabled(!canSave)
                    .opacity(canSave ? 1 : 0.45)
            }
        }
        .padding(TanqueDS.Spacing.lg)
        .frame(width: 520)
        .background(DashboardDS.bg)
        .environment(\.colorScheme, .light)
        .onAppear {
            if let editing {
                name = editing.name
                prompt = editing.prompt
                section = editing.section
            } else {
                // The category the grid is showing, if any — that's where you are.
                section = controller.section.flatMap { controller.categories.contains($0) ? $0 : nil }
                    ?? controller.categories.first ?? ""
                nameFocused = true
            }
        }
    }

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(TanqueDS.Font.monoSemiBold(10.5)).foregroundStyle(DashboardDS.muted)
            content()
        }
    }

    private func save() {
        do {
            if let editing {
                try controller.updateStyle(editing.key, name: name, prompt: prompt, section: section)
            } else {
                try controller.addStyle(name: name, prompt: prompt, section: section)
            }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// "MINE", "EDITED" or "HIDDEN" over a card, so your styles stand out from the bundled ones.
struct StyleOriginBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(TanqueDS.Font.monoSemiBold(9))
            .tracking(0.5)
            .foregroundStyle(text == "HIDDEN" ? DashboardDS.muted2 : DashboardDS.onBrass)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(text == "HIDDEN" ? DashboardDS.surf1 : DashboardDS.brass, in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(DashboardDS.border, lineWidth: text == "HIDDEN" ? 1 : 0))
    }
}
