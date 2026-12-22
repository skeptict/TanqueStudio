//
//  LetteringScriptPlacer.swift
//  TanqueStudio
//
//  Decides which panel each script line goes to, which lines the page already
//  has, and stacks the new balloons in their panels.
//

import Foundation
import SwiftData

@MainActor
enum LetteringScriptPlacer {

    struct Entry: Identifiable, Equatable {
        /// Source line plus which repeat of it this is, so ticks survive edits.
        let id: String
        let line: LetteringScriptLine
        /// Index into the template's panels.
        var panelIndex: Int
        let isPlaced: Bool
        /// The script asked for a panel this page doesn't have.
        var missingPanel: Int?
    }

    /// Lines in the order they'll be placed. A line without a panel stays with
    /// the one before it. On a one-panel page the panel number only sets the order.
    static func entries(_ lines: [LetteringScriptLine], page: StoryPage, panelCount: Int) -> [Entry] {
        var hint = 1
        var hinted = lines.map { line -> (line: LetteringScriptLine, panel: Int) in
            if let panel = line.panel { hint = max(1, panel) }
            return (line, hint)
        }
        if panelCount == 1 {
            hinted = hinted.enumerated()
                .sorted { ($0.element.panel, $0.offset) < ($1.element.panel, $1.offset) }.map(\.element)
        }
        var onPage: [String: Int] = [:]
        for source in page.lettering.compactMap(\.sourceLine) { onPage[LetteringScriptLine.key(source), default: 0] += 1 }

        var seen: [String: Int] = [:]
        return hinted.map { line, panel in
            let key = LetteringScriptLine.key(line.source)
            seen[key, default: 0] += 1
            let n = seen[key] ?? 1
            return Entry(id: "\(key)#\(n)", line: line,
                         panelIndex: min(panel, max(1, panelCount)) - 1,
                         isPlaced: n <= onPage[key, default: 0],
                         missingPanel: panelCount > 1 && panel > panelCount ? panel : nil)
        }
    }

    /// The page's scenes, panel by panel.
    static func sceneLines(page: StoryPage, project: StoryProject, geometry: PageGeometry) -> [LetteringScriptLine] {
        geometry.template.panels.enumerated().flatMap { index, slot -> [LetteringScriptLine] in
            guard let scene = PageLayoutController.scene(page.panel(forSlot: slot.id)?.sceneID, in: project) else { return [] }
            return LetteringScript.lines(narrator: scene.narratorText, dialogue: scene.dialogueText, panel: index + 1)
        }
    }

    // MARK: Placing

    @discardableResult
    static func place(_ entries: [Entry], on page: StoryPage, geometry: PageGeometry, style: LetteringStyle,
                      context: ModelContext) -> [LetteringItem] {
        var added: [LetteringItem] = []
        for index in geometry.panelRects.indices {
            let mine = entries.filter { $0.panelIndex == index }
            guard !mine.isEmpty else { continue }
            let slot = geometry.panelRects[index]
            let panel = page.panel(forSlot: slot.panel.id)
            added += stack(mine.map(\.line), in: slot.rect, panel: panel, on: page, geometry: geometry,
                           style: style, context: context)
        }
        return added
    }

    /// Top to bottom, below any lettering already in the panel. When they can't
    /// all fit they share the panel's height and overlap rather than leave it.
    private static func stack(_ lines: [LetteringScriptLine], in rect: CGRect, panel: PagePanel?, on page: StoryPage,
                              geometry: PageGeometry, style: LetteringStyle, context: ModelContext) -> [LetteringItem] {
        let unit = LetteringController.unitsPerPoint(geometry)
        let margin = 10 * unit, gap = 8 * unit
        let existing = page.lettering
            .filter { $0.anchorPanelID == panel?.id }
            .map { LetteringRenderer.bodyRect(LetteringController.compose($0, on: page, geometry: geometry, style: style)).maxY }
            .max()
        var speakers: [String] = []

        let items = lines.map { line -> LetteringItem in
            let item = LetteringItem(kind: line.kind)
            item.text = line.text
            item.speaker = line.speaker
            item.sourceLine = line.source
            item.needsPlacing = true
            item.anchorPanelID = panel?.id
            item.width = max(30, min(item.width, Double((rect.width - 2 * margin) / unit)))
            item.tailX = 0.5
            item.tailY = 0.5
            return item
        }
        let sizes = items.map {
            LetteringRenderer.bodyRect(LetteringController.compose($0, on: page, geometry: geometry, style: style)).size
        }

        let top = max(rect.minY + margin, (existing.map { $0 + gap }) ?? -.infinity)
        let bottom = rect.maxY - margin
        let total = sizes.reduce(0) { $0 + $1.height } + gap * CGFloat(sizes.count - 1)
        var centers: [CGFloat] = []
        if top + total <= bottom {
            var y = top
            for size in sizes { centers.append(y + size.height / 2); y += size.height + gap }
        } else {
            let first = rect.minY + margin + sizes[0].height / 2
            let last = max(first, bottom - sizes[sizes.count - 1].height / 2)
            centers = sizes.indices.map {
                sizes.count == 1 ? last : first + (last - first) * CGFloat($0) / CGFloat(sizes.count - 1)
            }
        }

        for (n, item) in items.enumerated() {
            let left = rect.minX + margin + sizes[n].width / 2, right = rect.maxX - margin - sizes[n].width / 2
            let x: CGFloat
            switch item.kind {
            case .caption: x = left
            case .soundEffect: x = rect.midX
            case .speech, .thought:
                // Speakers take sides, which keeps their tails apart.
                if !speakers.contains(item.speaker) { speakers.append(item.speaker) }
                x = (speakers.firstIndex(of: item.speaker) ?? 0) % 2 == 0 ? left : right
            }
            item.centerX = Double((x - rect.minX) / max(rect.width, 1e-9))
            item.centerY = Double((centers[n] - rect.minY) / max(rect.height, 1e-9))
            LetteringController.append(item, to: page, geometry: geometry, context: context)
        }
        return items
    }
}
