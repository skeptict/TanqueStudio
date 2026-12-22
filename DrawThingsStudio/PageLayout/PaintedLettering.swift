//
//  PaintedLettering.swift
//  TanqueStudio
//
//  Which takes have typed balloons painted into them, by which language, and
//  so which take a page shows and which balloons it leaves undrawn.
//

import Foundation

/// A take with typed balloons painted in. The original take is never changed.
nonisolated struct PaintedLettering: Codable, Equatable, Sendable {
    var takeID: UUID
    /// The take without this lettering. Every painting on it is the same size,
    /// so they share a panel's crop.
    var baseID: UUID
    /// BCP 47.
    var language: String
    /// The words as painted, by `LetteringItem.id`.
    var texts: [UUID: String]
    /// When it was last put on a page. Nil = made, but never chosen.
    var usedAt: Date?
}

extension StoryScene {
    var paintedLettering: [PaintedLettering] {
        get {
            guard let json = paintedLetteringJSON else { return [] }
            return (try? JSONDecoder().decode([PaintedLettering].self, from: Data(json.utf8))) ?? []
        }
        set {
            paintedLetteringJSON = (try? JSONEncoder().encode(newValue)).map { String(decoding: $0, as: UTF8.self) }
        }
    }
}

@MainActor
enum PaintedTakes {

    static func record(_ takeID: UUID?, in scene: StoryScene) -> PaintedLettering? {
        scene.paintedLettering.first { $0.takeID == takeID }
    }

    /// The painting a page in `language` shows. The placed take decides: a clean
    /// take means typed balloons everywhere; a painted one means painted
    /// lettering in each language that has one chosen.
    static func shown(_ scene: StoryScene, language: String) -> PaintedLettering? {
        guard scene.paintedLetteringJSON != nil else { return nil }
        let all = scene.paintedLettering
        let placed = PageLayoutController.takeID(for: scene)
        guard let current = all.first(where: { $0.takeID == placed }) else { return nil }
        if current.language == language { return current }
        return all.filter {
            $0.baseID == current.baseID && $0.language == language && $0.usedAt != nil
                && scene.variantImageIDs.contains($0.takeID)
        }
        .max { ($0.usedAt ?? .distantPast) < ($1.usedAt ?? .distantPast) }
    }

    /// The placed take without painted balloons.
    static func cleanTakeID(_ scene: StoryScene) -> UUID? {
        let placed = PageLayoutController.takeID(for: scene)
        return record(placed, in: scene)?.baseID ?? placed
    }

    static func shownTakeID(_ scene: StoryScene, language: String) -> UUID? {
        shown(scene, language: language)?.takeID ?? cleanTakeID(scene)
    }

    /// Both are the same art, painted or not, so one crop fits both.
    static func sameArt(_ a: UUID?, _ b: UUID?, in scene: StoryScene?) -> Bool {
        guard let a, let b else { return false }
        if a == b { return true }
        guard let scene, scene.paintedLetteringJSON != nil else { return false }
        return (record(a, in: scene)?.baseID ?? a) == (record(b, in: scene)?.baseID ?? b)
    }

    /// The painting that already shows `item`'s words, so the balloon isn't drawn on top.
    static func painting(_ item: LetteringItem, on page: StoryPage, language: LetteringLanguage?) -> PaintedLettering? {
        guard let project = page.chapter?.project else { return nil }
        let code = language?.code ?? project.letteringSourceLanguage
        for panel in page.panels where item.anchorPanelID == nil || item.anchorPanelID == panel.id {
            if let scene = PageLayoutController.scene(panel.sceneID, in: project),
               let shown = shown(scene, language: code), shown.texts[item.id] != nil { return shown }
        }
        return nil
    }

    static func markUsed(_ takeID: UUID, in scene: StoryScene) {
        var all = scene.paintedLettering
        guard let i = all.firstIndex(where: { $0.takeID == takeID }) else { return }
        all[i].usedAt = Date()
        scene.paintedLettering = all
    }
}
