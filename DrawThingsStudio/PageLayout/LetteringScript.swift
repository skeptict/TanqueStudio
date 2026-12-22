//
//  LetteringScript.swift
//  TanqueStudio
//
//  Letter from Script: turns a script's Lettering block, or a scene's Dialogue
//  and Narrator fields, into lines ready to become balloons.
//

import Foundation

/// One line of a script that becomes one balloon.
nonisolated struct LetteringScriptLine: Equatable, Sendable {
    var kind: LetteringKind
    var speaker = ""
    var text: String
    /// The script's `(panel N)`, counted from 1.
    var panel: Int?
    /// What the script called it: Caption, Title, Sound effect or the speaker.
    var label: String

    /// Stored on the balloon. Leaves the panel out, so moving a line to another
    /// panel in the script doesn't make it a new line.
    var source: String { "\(label)\(kind == .thought ? " (thought)" : ""): \(text)" }

    /// Compares source lines whatever their case or spacing.
    static func key(_ source: String) -> String {
        source.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

nonisolated enum LetteringScript {

    struct Parsed: Equatable, Sendable {
        var lines: [LetteringScriptLine] = []
        /// Lines the parser couldn't use, shown to the user as they were typed.
        var unread: [String] = []
    }

    // MARK: Lettering block

    /// Reads `- **Caption (panel 2):** text`, `- **Hob (thought):** text` and the
    /// like. Bullets and bold are optional. If the paste has a Lettering heading,
    /// only that block is read, so a whole page of script can be pasted.
    static func parse(_ script: String) -> Parsed {
        var out = Parsed()
        var open = false            // a line directly above can still be continued
        var rows = script.components(separatedBy: .newlines)
        var blockIndent: Int?

        if let start = rows.firstIndex(where: isBlockStart) {
            blockIndent = bullet(rows[start]) == nil ? nil : indent(rows[start])
            rows = Array(rows[(start + 1)...])
            if let end = rows.firstIndex(where: { endsBlock($0, indent: blockIndent) }) {
                let rest = rows[end...]
                rows = Array(rows[..<end])
                out.unread = rest.filter(isBlockStart).map { "\(trim($0)) (a second block: paste one page at a time)" }
            }
        }
        let extraBlocks = out.unread
        out.unread = []

        for row in rows {
            let raw = trim(row)
            if raw.isEmpty || raw.hasPrefix("#") || raw.allSatisfy({ "-*_=".contains($0) }) {
                open = false
                continue
            }
            let bulleted = bullet(raw)
            let body = bulleted ?? raw
            if let line = line(from: body) {
                out.lines.append(line)
                open = true
            } else if open, bulleted == nil, let last = out.lines.indices.last {
                let more = clean(raw)
                out.lines[last].text = out.lines[last].text.isEmpty ? more : out.lines[last].text + " " + more
            } else if !isNothing(clean(body)) {
                out.unread.append(raw)
                open = false
            }
        }
        out.unread += out.lines.filter(\.text.isEmpty).map { "\($0.label): (no text)" } + extraBlocks
        out.lines = out.lines
            .map { var l = $0; l.text = unquote(l.text); return l }
            .filter { !$0.text.isEmpty && !isNothing($0.text) }
        return out
    }

    // MARK: Scene fields

    /// A caption from Narrator and a balloon per line of Dialogue. A line with no
    /// `Name:` is speech without a speaker.
    static func lines(narrator: String?, dialogue: String?, panel: Int) -> [LetteringScriptLine] {
        var out: [LetteringScriptLine] = []
        let caption = unquote((narrator ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " "))
        if !caption.isEmpty, !isNothing(caption) {
            out.append(LetteringScriptLine(kind: .caption, text: caption, panel: panel, label: "Caption"))
        }
        for row in (dialogue ?? "").components(separatedBy: .newlines) {
            let raw = trim(row)
            guard !raw.isEmpty else { continue }
            let body = bullet(raw) ?? raw
            var found = line(from: body)
                ?? LetteringScriptLine(kind: .speech, text: clean(body), label: "Speech")
            found.text = unquote(found.text)
            found.panel = panel
            if !found.text.isEmpty, !isNothing(found.text) { out.append(found) }
        }
        return out
    }

    // MARK: One line

    private static func line(from body: String) -> LetteringScriptLine? {
        let bold = body.hasPrefix("**") || body.hasPrefix("__")
        let plain = clean(body)
        guard let colon = plain.firstIndex(of: ":") else { return nil }
        let head = trim(String(plain[..<colon]))
        let text = trim(String(plain[plain.index(after: colon)...]))

        let hints = head.matches(of: #/\(([^)]*)\)/#).map { String($0.output.1).lowercased() }
        let name = trim(head.replacing(#/\([^)]*\)/#, with: " "))
        guard isLabel(name, bold: bold) else { return nil }

        let panel = hints.lazy.compactMap { $0.firstMatch(of: #/panel\s*(\d+)/#).flatMap { Int($0.output.1) } }.first
        switch name.lowercased() {
        case "caption", "narrator", "narration":
            return LetteringScriptLine(kind: .caption, text: text, panel: panel, label: "Caption")
        case "title":
            return LetteringScriptLine(kind: .caption, text: text, panel: panel, label: "Title")
        case "sfx", "fx", "sound", "sound effect":
            return LetteringScriptLine(kind: .soundEffect, text: text, panel: panel, label: "Sound effect")
        default:
            let thought = hints.contains { $0.contains(#/\b(thought|thinks|thinking)\b/#) }
            return LetteringScriptLine(kind: thought ? .thought : .speech, speaker: name, text: text,
                                       panel: panel, label: name)
        }
    }

    /// Bold text before a colon is a label. Plain text must look like a name, or
    /// "Remember this: run" would become a speaker. `Panel 2:` is a layout note.
    private static func isLabel(_ name: String, bold: Bool) -> Bool {
        guard let first = name.first, first.isLetter || first.isNumber, name.count <= 60,
              name.wholeMatch(of: #/(?i)panel\s*\d+/#) == nil else { return false }
        if bold { return true }
        return first.isLetter && !first.isLowercase
            && name.split(separator: " ").count <= 4
            && !name.contains(where: { "!?,;\"“”…".contains($0) })
            || ["caption", "narrator", "narration", "title", "sfx", "fx", "sound", "sound effect"].contains(name.lowercased())
    }

    // MARK: Text helpers

    private static func isBlockStart(_ row: String) -> Bool {
        let raw = trim(row)
        guard raw.hasPrefix("#") || raw.contains("**") || raw.hasSuffix(":") else { return false }
        let label = clean(bullet(raw) ?? raw).trimmingCharacters(in: CharacterSet(charactersIn: "#: "))
        return label.lowercased() == "lettering"
    }

    private static func endsBlock(_ row: String, indent limit: Int?) -> Bool {
        let raw = trim(row)
        if raw.hasPrefix("#") || isBlockStart(row) { return true }
        if raw.count >= 3, raw.allSatisfy({ $0 == "-" }) { return true }
        if let limit, bullet(raw) != nil { return indent(row) <= limit }
        return false
    }

    private static func indent(_ row: String) -> Int {
        row.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
    }

    /// The text after a list marker, or nil if there isn't one.
    private static func bullet(_ row: String) -> String? {
        trim(row).firstMatch(of: #/^(?:[-*+•–]|\d+[.)])\s+(.+)$/#).map { String($0.output.1) }
    }

    /// Without Markdown emphasis.
    private static func clean(_ text: String) -> String {
        trim(text.replacing("**", with: "").replacing("__", with: "")
            .replacing(#/\*([^*]+)\*/#) { String($0.output.1) })
    }

    private static func unquote(_ text: String) -> String {
        let t = trim(text)
        guard t.count > 2, let first = t.first, let last = t.last,
              (first == "\"" && last == "\"") || (first == "“" && last == "”") else { return t }
        let inner = t.dropFirst().dropLast()
        return inner.contains(where: { "\"“”".contains($0) }) ? t : trim(String(inner))
    }

    private static func isNothing(_ text: String) -> Bool {
        ["none", "none.", "n/a", "-", "–", "—"].contains(text.lowercased())
    }

    private static func trim(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}
