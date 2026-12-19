//
//  RenderQueueAxisText.swift
//  TanqueStudio
//
//  How an axis's text box becomes its values, and back.
//
//  One value per line, as before. A Prompt or Negative Prompt box that contains a
//  line of just `---` switches to splitting on those lines instead, so a prompt
//  written in paragraphs stays one prompt. A box without one reads exactly as it
//  always did, so no saved axis changes meaning.
//

import Foundation

enum RenderQueueAxisText {
    nonisolated static let separator = "---"

    /// Only prompts are long enough to want line breaks of their own.
    static func allowsSeparator(_ kind: RenderQueueAxisKind) -> Bool {
        kind == .prompt || kind == .negativePrompt
    }

    nonisolated static func isSeparatorLine(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces) == separator
    }

    /// True when `text` is in `---` mode for `kind`.
    static func usesSeparator(_ text: String, kind: RenderQueueAxisKind) -> Bool {
        allowsSeparator(kind) && text.components(separatedBy: .newlines).contains(where: isSeparatorLine)
    }

    static func values(from text: String, kind: RenderQueueAxisKind) -> [String] {
        let lines = text.components(separatedBy: .newlines)
        // A LoRA set's blank line means "no LoRAs", so it keeps every line.
        if kind == .loraSet { return lines }

        guard usesSeparator(text, kind: kind) else {
            return lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        var values: [String] = []
        var current: [String] = []
        func close() {
            let value = current.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { values.append(value) }
            current = []
        }
        for line in lines {
            if isSeparatorLine(line) { close() } else { current.append(line) }
        }
        close()
        return values
    }

    /// The text for a box showing `values`: `---` between them once any holds a line break.
    static func text(from values: [String], kind: RenderQueueAxisKind) -> String {
        if allowsSeparator(kind), values.contains(where: { $0.contains(where: \.isNewline) }) {
            return values.joined(separator: "\n\(separator)\n")
        }
        return values.joined(separator: "\n")
    }

    /// Adds generated ideas to a box, in whichever mode it's already in.
    static func appending(_ ideas: [String], to text: String, kind: RenderQueueAxisKind) -> String {
        let glue = usesSeparator(text, kind: kind) ? "\n\(separator)\n" : "\n"
        let joined = ideas.joined(separator: glue)
        return text.isEmpty ? joined : text + glue + joined
    }
}
