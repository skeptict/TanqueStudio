//
//  LetteringStrings.swift
//  TanqueStudio
//
//  Strings files: one JSON file per language, the way translations go out to a
//  translator and come back. Entries are keyed by text ID, in reading order.
//

import Foundation
import SwiftData

nonisolated struct LetteringStringsFile: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        var id: String
        /// Empty = not translated yet.
        var text: String
        /// The line this was translated from.
        var source: String?
        var note: String?
        var reviewed: Bool?
    }

    var format: String? = "tanque-lettering-strings"
    var version: Int? = 1
    var project: String?
    var language: String
    var sourceLanguage: String?
    /// PostScript name of a font to use for this language.
    var font: String?
    var strings: [Entry]

    var data: Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try? encoder.encode(self)
    }

    /// Reads a file even with prose or a code fence around the JSON, which is how
    /// another model often hands one over.
    static func decode(_ data: Data) throws -> LetteringStringsFile {
        let decoder = JSONDecoder()
        do { return try decoder.decode(LetteringStringsFile.self, from: data) } catch {
            let text = String(decoding: data, as: UTF8.self)
            guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
                  let file = try? decoder.decode(LetteringStringsFile.self, from: Data(text[start...end].utf8))
            else { throw error }
            return file
        }
    }
}

@MainActor
enum LetteringStrings {

    /// One balloon's line, with where it is.
    struct Line: Identifiable {
        let item: LetteringItem
        let place: String
        var id: UUID { item.textID }

        var note: String {
            let who = item.speaker.isEmpty ? item.kind.label : "\(item.kind.label), \(item.speaker)"
            return "\(who). \(place)"
        }
    }

    /// Lines in reading order. `chapter` nil = the whole book; `page` narrows to one page.
    static func lines(_ project: StoryProject, chapter: StoryChapter? = nil, page: StoryPage? = nil) -> [Line] {
        project.sortedChapters.enumerated().flatMap { index, ch -> [Line] in
            guard chapter == nil || chapter?.id == ch.id else { return [] }
            let numbers = PageLayoutController.pageNumbers(ch.sortedPages)
            return ch.sortedPages.filter { page == nil || page?.id == $0.id }.flatMap { p in
                p.readingLettering
                    .filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                    .map { item in
                        let slot = LetteringController.slot(of: item, on: p).map { ", panel \($0)" } ?? ""
                        return Line(item: item, place: "Chapter \(index + 1), page \(numbers[p.id]?.lowerBound ?? 1)\(slot)")
                    }
            }
        }
    }

    static func file(_ language: LetteringLanguage, project: StoryProject, lines: [Line]) -> LetteringStringsFile {
        let isSource = language.code == project.letteringSourceLanguage
        return LetteringStringsFile(
            project: project.name, language: language.code, sourceLanguage: project.letteringSourceLanguage,
            font: language.font, strings: lines.map { line in
                let translation = line.item.translation(language.code)
                // An out-of-date line goes out with the text it was made from, so
                // importing the file again doesn't pass it off as current.
                return .init(id: line.item.textID.uuidString, text: isSource ? line.item.text : translation?.text ?? "",
                             source: translation?.madeFrom ?? line.item.text, note: line.note,
                             reviewed: translation?.reviewed == true ? true : nil)
            })
    }

    // MARK: Import

    struct Change {
        let item: LetteringItem
        let entry: LetteringStringsFile.Entry
    }

    /// What a file would do, worked out before anything changes.
    struct ImportPlan {
        let language: LetteringLanguage
        var changes: [Change] = []
        /// Changes to lines you wrote or reviewed; these need a yes.
        var conflicts: [Change] = []
        var unchanged = 0
        var empty = 0
        /// Text IDs this project doesn't have.
        var unknown = 0
    }

    enum ImportError: LocalizedError {
        case notStrings, badLanguage(String), sourceLanguage(String)

        var errorDescription: String? {
            switch self {
            case .notStrings: return "This isn’t a lettering strings file."
            case .badLanguage(let code): return "“\(code)” isn’t a language code. Use one like “de” or “pt-BR”."
            case .sourceLanguage(let name):
                return "This file is in \(name), the language the balloons are written in. Edit those on the page."
            }
        }
    }

    static func plan(_ data: Data, project: StoryProject) throws -> ImportPlan {
        guard let file = try? LetteringStringsFile.decode(data) else { throw ImportError.notStrings }
        guard let code = LetteringLanguage.normalized(file.language) else { throw ImportError.badLanguage(file.language) }
        let language = LetteringLanguage(code: code, font: file.font.flatMap { $0.isEmpty ? nil : $0 })
        guard code != project.letteringSourceLanguage else { throw ImportError.sourceLanguage(language.name) }

        let items = Dictionary(project.allLettering.map { ($0.textID, $0) }, uniquingKeysWith: { first, _ in first })
        var plan = ImportPlan(language: language)
        for entry in file.strings {
            guard let id = UUID(uuidString: entry.id), let item = items[id] else { plan.unknown += 1; continue }
            guard !entry.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { plan.empty += 1; continue }
            let change = Change(item: item, entry: entry)
            guard let old = item.translation(code) else { plan.changes.append(change); continue }
            if old.text == entry.text, old.madeFrom == entry.source ?? item.text, old.reviewed || entry.reviewed != true {
                plan.unchanged += 1
            } else if old.isProtected, old.text != entry.text {
                plan.conflicts.append(change)
            } else {
                plan.changes.append(change)
            }
        }
        return plan
    }

    /// Returns how many lines changed.
    @discardableResult
    static func apply(_ plan: ImportPlan, replacingConflicts: Bool, to project: StoryProject, context: ModelContext) -> Int {
        LetteringTranslations.add(plan.language, to: project)
        let changes = plan.changes + (replacingConflicts ? plan.conflicts : [])
        for change in changes {
            let old = change.item.translation(plan.language.code)
            let sameText = old?.text == change.entry.text
            LetteringTranslations.set(change.entry.text, language: plan.language.code,
                                      origin: sameText ? old?.origin ?? .imported : .imported,
                                      madeFrom: change.entry.source,
                                      reviewed: change.entry.reviewed == true || (sameText && old?.reviewed == true),
                                      for: change.item, context: context)
        }
        return changes.count
    }

    static func summary(_ plan: ImportPlan, changed: Int, kept: Int) -> String {
        var parts = ["\(changed) line\(changed == 1 ? "" : "s") imported"]
        if kept > 0 { parts.append("\(kept) of yours kept") }
        if plan.unchanged > 0 { parts.append("\(plan.unchanged) already the same") }
        if plan.empty > 0 { parts.append("\(plan.empty) still empty") }
        if plan.unknown > 0 { parts.append("\(plan.unknown) not in this project") }
        return "\(plan.language.name): " + parts.joined(separator: ", ") + "."
    }
}
