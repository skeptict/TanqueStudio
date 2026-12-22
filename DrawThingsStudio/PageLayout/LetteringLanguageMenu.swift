//
//  LetteringLanguageMenu.swift
//  TanqueStudio
//
//  The Pages language menu: which language the balloons show, the project's
//  languages, strings files, and the Translate sheet.
//

import SwiftUI
import SwiftData
import AppKit
import UniformTypeIdentifiers

struct LetteringLanguageMenu: View {
    @Bindable var project: StoryProject
    let chapter: StoryChapter
    let page: StoryPage?
    /// Nil = the source language.
    @Binding var code: String?
    /// The Translate sheet, which the balloon inspector opens too.
    @Binding var translating: Bool

    @Environment(\.modelContext) private var modelContext
    @State private var removing: LetteringLanguage?
    @State private var conflict: LetteringStrings.ImportPlan?
    @State private var notice: String?

    private var source: LetteringLanguage { LetteringLanguage(code: project.letteringSourceLanguage) }

    var body: some View {
        let languages = project.letteringLanguages
        let used = Set(languages.map(\.code) + [source.code])
        let addable = LetteringLanguage.common.filter { !used.contains($0.code) }
        let current = languages.first { $0.code == code }
        Menu {
            Picker("Show Lettering In", selection: $code) {
                Text("\(source.name) (original)").tag(String?.none)
                ForEach(languages) { Text($0.name).tag(String?.some($0.code)) }
            }
            .pickerStyle(.inline)
            Divider()
            Menu("Add Language") {
                ForEach(addable) { language in
                    Button(language.name) {
                        LetteringTranslations.add(language, to: project)
                        code = language.code
                        // Adding a language translates nothing by itself, so offer it now.
                        translating = !LetteringStrings.lines(project, chapter: chapter).isEmpty
                    }
                }
            }
            Menu("Original Language") {
                Picker("Original Language", selection: Binding(get: { project.letteringSourceLanguage }, set: {
                    project.letteringSourceLanguage = $0
                    project.modifiedAt = Date()
                })) {
                    ForEach(([source] + addable).sorted { $0.name < $1.name }) { Text($0.name).tag($0.code) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            Divider()
            Button("Translate…") { translating = true }
                .disabled(languages.isEmpty)
            Button("Import Strings…") { importStrings() }
            Menu("Export Strings") {
                ForEach(languages) { language in Button("\(language.name)…") { exportStrings(language) } }
            }
            .disabled(languages.isEmpty)
            if let current {
                Divider()
                Button("Remove \(current.name)…", role: .destructive) { removing = current }
            }
        } label: {
            Label((current ?? source).code.uppercased(), systemImage: "globe")
                .font(TanqueDS.Font.bodySmall)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .foregroundStyle(TanqueDS.Color.brass)
        .accessibilityLabel("Lettering Language: \((current ?? source).name)")
        .help("Lettering language")
        .sheet(isPresented: $translating) {
            LetteringTranslateSheet(project: project, chapter: chapter, page: page,
                                    code: code ?? languages.first?.code ?? source.code)
        }
        .alert("Remove \(removing?.name ?? "Language")?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), presenting: removing) { language in
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) {
                code = nil
                LetteringTranslations.remove(language.code, from: project, context: modelContext)
            }
        } message: { language in
            let count = LetteringTranslations.count(language.code, in: project)
            Text("This deletes \(count) \(language.name) translation\(count == 1 ? "" : "s") from every page of this project. The balloons and other languages are kept. This cannot be undone.")
        }
        .alert("Replace Your Translations?", isPresented: Binding(
            get: { conflict != nil }, set: { if !$0 { conflict = nil } }
        ), presenting: conflict) { plan in
            Button("Keep Mine") { finish(plan, replacing: false) }
            Button("Replace", role: .destructive) { finish(plan, replacing: true) }
            Button("Cancel", role: .cancel) {}
        } message: { plan in
            Text("The file changes \(plan.conflicts.count) \(plan.language.name) line\(plan.conflicts.count == 1 ? "" : "s") you wrote or reviewed. The other \(plan.changes.count) will be imported either way.")
        }
        .background {
            // A view takes one alert reliably, so this one gets its own.
            Color.clear.alert("Lettering Strings", isPresented: Binding(
                get: { notice != nil }, set: { if !$0 { notice = nil } }
            )) { Button("OK") {} } message: { Text(notice ?? "") }
        }
    }

    // MARK: Files

    private func importStrings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, .plainText]
        panel.message = "Choose a strings file to import"
        panel.prompt = "Import"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                do {
                    let plan = try LetteringStrings.plan(Data(contentsOf: url), project: project)
                    if plan.conflicts.isEmpty { finish(plan, replacing: false) } else { conflict = plan }
                } catch { notice = error.localizedDescription }
            }
        }
    }

    private func finish(_ plan: LetteringStrings.ImportPlan, replacing: Bool) {
        let changed = LetteringStrings.apply(plan, replacingConflicts: replacing, to: project, context: modelContext)
        code = plan.language.code
        notice = LetteringStrings.summary(plan, changed: changed, kept: replacing ? 0 : plan.conflicts.count)
    }

    private func exportStrings(_ language: LetteringLanguage) {
        let lines = LetteringStrings.lines(project)
        guard let data = LetteringStrings.file(language, project: project, lines: lines).data else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "\(project.name.isEmpty ? "Lettering" : project.name)-\(language.code).json"
            .replacingOccurrences(of: "/", with: "-")
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                do { try data.write(to: url) } catch { notice = error.localizedDescription }
            }
        }
    }
}
