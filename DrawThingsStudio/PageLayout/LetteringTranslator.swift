//
//  LetteringTranslator.swift
//  TanqueStudio
//
//  Sends lettering to the LLM set up in Settings, in reading order with speaker
//  names, and stores what comes back as unreviewed machine translations.
//

import Foundation
import SwiftData

@MainActor
@Observable
final class LetteringTranslator {
    typealias Ask = @MainActor (_ system: String, _ input: String) async throws -> String

    /// Lines per request: small enough for a local model to answer in one go.
    static let batchSize = 25
    static let requestTimeout: TimeInterval = 300

    private(set) var isRunning = false
    private(set) var progress = ""
    private(set) var message: String?

    private var task: Task<Void, Never>?
    private let ask: Ask

    init(ask: Ask? = nil) { self.ask = ask ?? Self.askConfiguredModel }

    /// Lines worth sending: without a translation or with an old one, plus
    /// unreviewed machine lines when `redo`. Never one you wrote or reviewed.
    static func pending(_ lines: [LetteringStrings.Line], language: String, redo: Bool) -> [LetteringStrings.Line] {
        lines.filter { line in
            guard let old = line.item.translation(language) else { return true }
            return !old.isProtected && (old.isOutOfDate || (redo && old.origin == .machine))
        }
    }

    func start(_ lines: [LetteringStrings.Line], to language: LetteringLanguage, from source: LetteringLanguage,
               context: ModelContext) {
        guard !isRunning, !lines.isEmpty else { return }
        task = Task { await run(lines, to: language, from: source, context: context) }
    }

    func stop() { task?.cancel() }

    func run(_ lines: [LetteringStrings.Line], to language: LetteringLanguage, from source: LetteringLanguage,
             context: ModelContext) async {
        isRunning = true
        message = nil
        defer { isRunning = false; progress = "" }
        var done = 0, missed = 0
        for start in stride(from: 0, to: lines.count, by: Self.batchSize) {
            let batch = Array(lines[start..<min(start + Self.batchSize, lines.count)])
            progress = "Translating \(start + 1)–\(start + batch.count) of \(lines.count)…"
            let sent = batch.map(\.item.text)
            do {
                let reply = try await ask(Self.system(from: source, to: language), Self.input(batch))
                try Task.checkCancellation()
                let answers = Self.parse(reply)
                for (index, line) in batch.enumerated() {
                    guard line.item.modelContext != nil, let text = answers["L\(index + 1)"] else { missed += 1; continue }
                    // It may have been written or reviewed while the model worked.
                    guard line.item.translation(language.code)?.isProtected != true else { continue }
                    LetteringTranslations.set(text, language: language.code, origin: .machine, madeFrom: sent[index],
                                              for: line.item, context: context)
                    done += 1
                }
            } catch {
                let kept = done > 0 ? " \(done) translated before that." : ""
                message = Task.isCancelled ? "Stopped.\(kept)" : "The model didn’t answer: \(error.localizedDescription).\(kept)"
                return
            }
        }
        message = "\(done) translated."
            + (missed > 0 ? " \(missed) didn’t come back; press Translate to send \(missed == 1 ? "it" : "them") again." : "")
    }

    // MARK: Request and reply

    static func system(from source: LetteringLanguage, to language: LetteringLanguage) -> String {
        """
        You translate comic book lettering from \(source.name) to \(language.name).
        The user sends a JSON array of lines in reading order. Each has a key, the kind of lettering, the speaker if there is one, and the text.
        Keep the meaning and each character's own voice. Use natural spoken \(language.name), not word-for-word translation.
        The words must fit in the same balloon: keep each line no more than about 20% longer than the original.
        For a sound effect, use the sound a \(language.name) comic would print.
        Keep names as they are unless they have a usual \(language.name) form. Do not write everything in capitals.
        Reply with only a JSON object that maps every key to its translated text, like {"L1": "…", "L2": "…"}.
        """
    }

    static func input(_ lines: [LetteringStrings.Line]) -> String {
        let rows = lines.enumerated().map { index, line -> [String: String] in
            var row = ["key": "L\(index + 1)", "kind": line.item.kind.label.lowercased(), "text": line.item.text]
            if !line.item.speaker.isEmpty { row["speaker"] = line.item.speaker }
            return row
        }
        let data = try? JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }

    /// Key to text. Also takes the object wrapped in another, or `{"text": …}` values.
    static func parse(_ reply: String) -> [String: String] {
        guard let object = StudioTalk.extractJSON(reply) else { return [:] }
        let inner = object.values.count == 1 ? object.values.first as? [String: Any] : nil
        let rows = object.keys.contains("L1") ? object : inner ?? object
        return rows.compactMapValues { value in
            let text = (value as? String) ?? (value as? [String: Any])?["text"] as? String
            let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }
    }

    static let askConfiguredModel: Ask = { system, input in
        let settings = AppSettings.shared
        return try await LLMService.runOperation(
            systemPrompt: system, input: input, model: settings.llmModelName, baseURL: settings.llmEffectiveBaseURL,
            provider: settings.llmProvider, apiKey: settings.llmAPIKey, timeout: requestTimeout)
    }
}
