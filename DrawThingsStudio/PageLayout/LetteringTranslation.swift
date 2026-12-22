//
//  LetteringTranslation.swift
//  TanqueStudio
//
//  A page's lettering in other languages (schema v5, additive). A balloon's own
//  text is the source language; each translation hangs on its balloon, and
//  strings files reach it through the balloon's permanent text ID.
//

import Foundation
import SwiftData

/// A language the lettering is drawn in.
nonisolated struct LetteringLanguage: Codable, Hashable, Identifiable, Sendable {
    /// BCP 47, e.g. "de", "pt-BR", "zh-Hans".
    var code: String
    /// PostScript name to use instead of the project's fonts; nil = keep them.
    var font: String?

    init(code: String, font: String? = nil) {
        self.code = code
        self.font = font
    }

    var id: String { code }
    var locale: Locale { Locale(identifier: code) }
    var name: String { Locale(identifier: "en").localizedString(forIdentifier: code) ?? code }
    var isRightToLeft: Bool { Locale.Language(identifier: code).characterDirection == .rightToLeft }

    /// Comic Neue and Bangers are Latin only; these fill in the rest.
    var fallbackFonts: [String] {
        let full = Locale.Language(identifier: Locale.Language(identifier: code).maximalIdentifier)
        let script: String?
        switch full.script?.identifier {
        case "Jpan": script = "HiraginoSans-W6"
        case "Hans": script = "PingFangSC-Semibold"
        case "Hant": script = "PingFangTC-Semibold"
        case "Kore": script = "AppleSDGothicNeo-Bold"
        case "Arab": script = "GeezaPro-Bold"
        case "Hebr": script = "ArialHebrew-Bold"
        case "Thai": script = "Thonburi-Bold"
        case "Deva": script = "KohinoorDevanagari-Semibold"
        default: script = nil
        }
        // Chalkboard has Cyrillic, Greek and Vietnamese.
        return [script, "ChalkboardSE-Bold"].compactMap { $0 }
    }

    /// Codes are compared after this, so "pt_br" from a file matches "pt-BR".
    /// Nil for anything that isn't a language.
    static func normalized(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "_", with: "-")
        // Components keep what the code says; `Locale.Language` would add the usual
        // script and turn "de" into "de-Latn".
        let language = Locale.Language.Components(identifier: trimmed)
        guard let base = language.languageCode, base.isISOLanguage else { return nil }
        return ([base.identifier, language.script?.identifier, language.region?.identifier] as [String?])
            .compactMap { $0 }.joined(separator: "-")
    }

    /// Offered in the menus; a strings file can bring any other.
    static let common = ["ar", "zh-Hans", "zh-Hant", "nl", "en", "fr", "de", "el", "he", "hi", "id", "it", "ja", "ko",
                         "pl", "pt-BR", "ru", "es", "sv", "th", "tr", "uk", "vi"].map { LetteringLanguage(code: $0) }
        .sorted { $0.name < $1.name }
}

@Model
final class LetteringTranslation {
    enum Origin: String { case written, imported, machine }

    var id: UUID = UUID()
    /// BCP 47.
    var language: String = ""
    var text: String = ""
    var originRaw: String = Origin.written.rawValue
    var reviewed: Bool = false
    /// The source text this was translated from. Different from the balloon's
    /// text now = out of date.
    var madeFrom: String = ""
    /// Points, set by hand for this language only; nil = fitted.
    var width: Double?
    var fontSize: Double?

    var item: LetteringItem?

    init(language: String, text: String, origin: Origin, madeFrom: String) {
        self.id = UUID()
        self.language = language
        self.text = text
        self.originRaw = origin.rawValue
        self.madeFrom = madeFrom
    }

    var origin: Origin { Origin(rawValue: originRaw) ?? .written }
    var isOutOfDate: Bool { item.map { LetteringTranslations.differs($0.text, madeFrom) } ?? false }
    /// Yours: a machine translation never replaces it.
    var isProtected: Bool { reviewed || origin == .written }

    var originLabel: String {
        switch origin {
        case .written: return "Written by hand"
        case .imported: return "Imported"
        case .machine: return "Machine-translated"
        }
    }
}

extension LetteringItem {
    func translation(_ language: String) -> LetteringTranslation? {
        translations.first { $0.language == language && !$0.text.isEmpty }
    }
}

extension StoryProject {
    var letteringLanguages: [LetteringLanguage] {
        get {
            letteringLanguagesJSON.flatMap { try? JSONDecoder().decode([LetteringLanguage].self, from: Data($0.utf8)) } ?? []
        }
        set { letteringLanguagesJSON = (try? JSONEncoder().encode(newValue)).map { String(decoding: $0, as: UTF8.self) } }
    }

    var allLettering: [LetteringItem] { sortedChapters.flatMap(\.sortedPages).flatMap(\.readingLettering) }
}

@MainActor
enum LetteringTranslations {

    nonisolated static func differs(_ a: String, _ b: String) -> Bool {
        a.trimmingCharacters(in: .whitespacesAndNewlines) != b.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Store `text` for a balloon, replacing what it had. Empty text removes it.
    /// `madeFrom` nil = the balloon's text now.
    static func set(_ text: String, language: String, origin: LetteringTranslation.Origin, madeFrom: String? = nil,
                    reviewed: Bool = false, for item: LetteringItem, context: ModelContext) {
        let existing = item.translations.first { $0.language == language }
        if text.isEmpty {
            // A hand-set size outlives clearing the box to retype.
            if let existing {
                existing.text = ""
                existing.reviewed = false
            }
        } else if let existing {
            existing.text = text
            existing.originRaw = origin.rawValue
            existing.madeFrom = madeFrom ?? item.text
            existing.reviewed = reviewed
        } else {
            let new = LetteringTranslation(language: language, text: text, origin: origin, madeFrom: madeFrom ?? item.text)
            new.reviewed = reviewed
            context.insert(new)
            new.item = item
            if !item.translations.contains(where: { $0.id == new.id }) { item.translations.append(new) }
        }
        if let page = item.page { LetteringController.touch(page) }
    }

    /// Add `language` if the project lacks it, or update its font.
    static func add(_ language: LetteringLanguage, to project: StoryProject) {
        guard language.code != project.letteringSourceLanguage else { return }
        var all = project.letteringLanguages
        if let i = all.firstIndex(where: { $0.code == language.code }) {
            guard let font = language.font, font != all[i].font else { return }
            all[i].font = font
        } else {
            all.append(language)
            all.sort { $0.name < $1.name }
        }
        project.letteringLanguages = all
        project.modifiedAt = Date()
    }

    static func count(_ code: String, in project: StoryProject) -> Int {
        project.allLettering.filter { $0.translation(code) != nil }.count
    }

    /// Drop the language and every translation in it.
    static func remove(_ code: String, from project: StoryProject, context: ModelContext) {
        project.letteringLanguages.removeAll { $0.code == code }
        for item in project.allLettering {
            for translation in item.translations.filter({ $0.language == code }) {
                item.translations.removeAll { $0.id == translation.id }
                context.delete(translation)
            }
        }
        project.modifiedAt = Date()
    }
}
