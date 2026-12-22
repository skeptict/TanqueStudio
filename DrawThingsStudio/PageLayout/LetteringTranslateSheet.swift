//
//  LetteringTranslateSheet.swift
//  TanqueStudio
//
//  A page's or chapter's lettering beside its translation: fill it in with the
//  local model, correct it, and mark it reviewed.
//

import SwiftUI
import SwiftData

struct LetteringTranslateSheet: View {
    @Bindable var project: StoryProject
    let chapter: StoryChapter
    let page: StoryPage?
    @State var code: String

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var wholeChapter = false
    @State private var redo = false
    @State private var translator = LetteringTranslator()

    var body: some View {
        let language = project.letteringLanguages.first { $0.code == code } ?? LetteringLanguage(code: code)
        let source = LetteringLanguage(code: project.letteringSourceLanguage)
        let lines = LetteringStrings.lines(project, chapter: chapter, page: wholeChapter ? nil : page)
        let pending = LetteringTranslator.pending(lines, language: code, redo: redo)
        let unreviewed = lines.compactMap { $0.item.translation(code) }.filter { !$0.reviewed }

        VStack(alignment: .leading, spacing: TanqueDS.Spacing.lg) {
            HStack(spacing: 8) {
                Image(systemName: "globe").foregroundStyle(TanqueDS.Color.brass)
                Text("Translate Lettering").tanqueSectionLabel()
                Spacer()
                Picker("Language", selection: $code) {
                    ForEach(project.letteringLanguages) { Text($0.name).tag($0.code) }
                }
                .labelsHidden()
                .fixedSize()
                .disabled(translator.isRunning)
                if page != nil {
                    TanqueSegmented(selection: $wholeChapter, options: [(false, "Page"), (true, "Chapter")])
                        .disabled(translator.isRunning)
                }
            }

            HStack(spacing: 10) {
                Text(source.name).frame(maxWidth: .infinity, alignment: .leading)
                Text(language.name).frame(maxWidth: .infinity, alignment: .leading)
                Text("Reviewed").frame(width: 62)
            }
            .font(TanqueDS.Font.bodySmall)
            .foregroundStyle(TanqueDS.Color.textSecondary)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if lines.isEmpty {
                        Text("There’s no lettering here yet.").foregroundStyle(TanqueDS.Color.textSecondary)
                    }
                    ForEach(lines) { LetteringTranslateRow(line: $0, language: language) }
                }
                .font(TanqueDS.Font.bodySmall)
            }

            HStack {
                Toggle("Redo unreviewed machine lines too", isOn: $redo)
                    .toggleStyle(.checkbox)
                    .disabled(translator.isRunning)
                Spacer()
                Button("Mark All Reviewed") { unreviewed.forEach { $0.reviewed = true } }
                    .buttonStyle(.borderless)
                    .foregroundStyle(unreviewed.isEmpty ? TanqueDS.Color.textMuted : TanqueDS.Color.brass)
                    .disabled(unreviewed.isEmpty)
            }
            .font(TanqueDS.Font.bodySmall)

            HStack {
                if translator.isRunning {
                    ProgressView().controlSize(.small)
                    Text(translator.progress)
                } else {
                    Text(translator.message ?? modelNote)
                        .foregroundStyle(translator.message == nil ? TanqueDS.Color.textSecondary : TanqueDS.Color.brass)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                Spacer()
                if translator.isRunning { Button("Stop") { translator.stop() } }
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(pending.isEmpty ? "Translate" : "Translate \(pending.count)") {
                    translator.start(pending, to: language, from: source, context: modelContext)
                }
                .tint(TanqueDS.Color.brass)
                .disabled(pending.isEmpty || translator.isRunning || AppSettings.shared.llmModelName.isEmpty)
            }
            .font(TanqueDS.Font.bodySmall)
        }
        .padding(TanqueDS.Spacing.lg)
        .frame(width: 760, height: 580)
        .background(TanqueDS.Color.surface1)
        // Painted dark, so system controls must draw for a dark background.
        .environment(\.colorScheme, .dark)
        .onDisappear { translator.stop() }
    }

    private var modelNote: String {
        let settings = AppSettings.shared
        guard !settings.llmModelName.isEmpty else { return "Choose an LLM model in Settings to translate here." }
        return "Uses \(settings.llmModelName) on \(settings.activeLLMPreset?.name ?? settings.llmProvider.displayName)."
    }
}

private struct LetteringTranslateRow: View {
    let line: LetteringStrings.Line
    let language: LetteringLanguage

    @Environment(\.modelContext) private var modelContext

    var body: some View {
        let translation = line.item.translation(language.code)
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(line.item.text)
                    .foregroundStyle(TanqueDS.Color.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(line.note).foregroundStyle(TanqueDS.Color.textMuted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                TextField("Not translated", text: LetteringTranslations.binding(line.item, language.code, modelContext),
                          axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .environment(\.layoutDirection, language.isRightToLeft ? .rightToLeft : .leftToRight)
                    .accessibilityLabel("\(language.name) for \(line.item.text)")
                if let translation {
                    Text(translation.isOutOfDate ? "\(translation.originLabel), out of date" : translation.originLabel)
                        .foregroundStyle(translation.isOutOfDate ? TanqueDS.Color.brass : TanqueDS.Color.textMuted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Toggle("Reviewed", isOn: Binding(get: { translation?.reviewed ?? false }, set: { translation?.reviewed = $0 }))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(translation == nil)
                .frame(width: 62)
        }
    }
}

extension LetteringTranslations {
    /// Typing makes the line yours; the text it was made from is the balloon's text now.
    static func binding(_ item: LetteringItem, _ language: String, _ context: ModelContext) -> Binding<String> {
        Binding(get: { item.translation(language)?.text ?? "" }, set: { text in
            let old = item.translation(language)
            guard text != old?.text ?? "" else { return }
            set(text, language: language, origin: .written, reviewed: old?.reviewed ?? false, for: item, context: context)
        })
    }
}
