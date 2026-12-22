//
//  LetteringModels.swift
//  TanqueStudio
//
//  Typed lettering on a page (schema v5, additive): balloons, captions and
//  sound effects stored apart from the art. Every stored property has a
//  default so lightweight migration can add the model to an existing store.
//

import Foundation
import SwiftData

nonisolated enum LetteringKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case speech, thought, caption, soundEffect

    var id: String { rawValue }

    var label: String {
        switch self {
        case .speech: return "Speech"
        case .thought: return "Thought"
        case .caption: return "Caption"
        case .soundEffect: return "Sound effect"
        }
    }

    var symbol: String {
        switch self {
        case .speech: return "bubble.left"
        case .thought: return "cloud"
        case .caption: return "text.alignleft"
        case .soundEffect: return "burst"
        }
    }

    var hasTail: Bool { self == .speech || self == .thought }

    /// Width in points for a new item.
    var defaultWidth: Double {
        switch self {
        case .speech, .thought: return 120
        case .caption: return 140
        case .soundEffect: return 160
        }
    }
}

nonisolated enum LetteringAlignment: String, Codable, CaseIterable, Sendable {
    case leading, center, trailing
}

@Model
final class LetteringItem {
    var id: UUID = UUID()
    /// Permanent key translations hang on. Never changes after creation.
    var textID: UUID = UUID()
    var kindRaw: String = LetteringKind.speech.rawValue
    /// The `PagePanel.id` this sits in; nil = anchored to the page's trim.
    /// The panel's own id, not its slot, so it follows a template swap.
    var anchorPanelID: UUID?

    /// Balloon centre and tail tip, as fractions of the anchor's rectangle.
    /// They may fall outside 0...1: balloons can overlap gutters.
    var centerX: Double = 0.5
    var centerY: Double = 0.25
    var tailX: Double = 0.5
    var tailY: Double = 0.5

    /// Points, so lettering keeps its physical size on every page format.
    var width: Double = 120
    var rotation: Double = 0

    var text: String = ""
    var speaker: String = ""

    // Nil = follow the project's lettering style.
    var fontName: String?
    var fontSize: Double?
    var uppercase: Bool?
    var alignmentRaw: String?
    var fillHex: String?
    var strokeHex: String?
    var textHex: String?
    var outlineWidth: Double?

    /// Drawing order: higher is in front.
    var layerOrder: Int = 0
    /// Place in the page's reading order, separate from drawing order.
    var readingOrder: Int = 0
    /// The script line this was made from, for later script imports.
    var sourceLine: String?
    /// Added from a script and not moved since: shows a marker until it is.
    var needsPlacing: Bool = false

    var page: StoryPage?

    /// One per language, deleted with the balloon.
    @Relationship(deleteRule: .cascade, inverse: \LetteringTranslation.item)
    var translations: [LetteringTranslation] = []

    init(kind: LetteringKind) {
        self.id = UUID()
        self.textID = UUID()
        self.kindRaw = kind.rawValue
        self.width = kind.defaultWidth
    }

    var kind: LetteringKind {
        get { LetteringKind(rawValue: kindRaw) ?? .speech }
        set { kindRaw = newValue.rawValue }
    }

    var alignment: LetteringAlignment? {
        get { alignmentRaw.flatMap(LetteringAlignment.init(rawValue:)) }
        set { alignmentRaw = newValue?.rawValue }
    }
}

/// A project's lettering defaults, stored as JSON on `StoryProject`.
nonisolated struct LetteringStyle: Codable, Equatable, Sendable {
    var dialogueFont = "ComicNeue-Bold"
    var soundEffectFont = "Bangers-Regular"
    var fontSize: Double = 9
    var soundEffectSize: Double = 30
    var uppercase = true
    var balloonFill = "#FFFFFF"
    var captionFill = "#FFF6D6"
    var soundEffectFill = "#FFD400"
    var stroke = "#000000"
    var text = "#000000"
    var outlineWidth: Double = 1

    init() {}

    // Tolerant decoding: a missing or bad key falls back to the default.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let v = try? c.decode(String.self, forKey: .dialogueFont) { dialogueFont = v }
        if let v = try? c.decode(String.self, forKey: .soundEffectFont) { soundEffectFont = v }
        if let v = try? c.decode(Double.self, forKey: .fontSize), v > 0 { fontSize = v }
        if let v = try? c.decode(Double.self, forKey: .soundEffectSize), v > 0 { soundEffectSize = v }
        if let v = try? c.decode(Bool.self, forKey: .uppercase) { uppercase = v }
        if let v = try? c.decode(String.self, forKey: .balloonFill) { balloonFill = v }
        if let v = try? c.decode(String.self, forKey: .captionFill) { captionFill = v }
        if let v = try? c.decode(String.self, forKey: .soundEffectFill) { soundEffectFill = v }
        if let v = try? c.decode(String.self, forKey: .stroke) { stroke = v }
        if let v = try? c.decode(String.self, forKey: .text) { text = v }
        if let v = try? c.decode(Double.self, forKey: .outlineWidth), v >= 0 { outlineWidth = v }
    }

    static func decode(_ json: String?) -> LetteringStyle {
        guard let json, let style = try? JSONDecoder().decode(LetteringStyle.self, from: Data(json.utf8))
        else { return LetteringStyle() }
        return style
    }

    var json: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    func font(for kind: LetteringKind) -> String { kind == .soundEffect ? soundEffectFont : dialogueFont }
    func size(for kind: LetteringKind) -> Double { kind == .soundEffect ? soundEffectSize : fontSize }
    func alignment(for kind: LetteringKind) -> LetteringAlignment { kind == .caption ? .leading : .center }

    func fill(for kind: LetteringKind) -> String {
        switch kind {
        case .speech, .thought: return balloonFill
        case .caption: return captionFill
        case .soundEffect: return soundEffectFill
        }
    }
}
