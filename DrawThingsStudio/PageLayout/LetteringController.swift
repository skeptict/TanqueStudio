//
//  LetteringController.swift
//  TanqueStudio
//
//  The operations behind Letter mode: adding, moving and ordering balloons,
//  and turning stored items into the snapshots the renderer draws.
//

import Foundation
import SwiftData

@MainActor
enum LetteringController {

    /// Pixels per point on a vertical scroll: 9 pt dialogue draws at 26 px in
    /// the 1080 px column.
    static let scrollPixelsPerPoint: CGFloat = 26.0 / 9.0

    static func unitsPerPoint(_ geometry: PageGeometry) -> CGFloat {
        geometry.isScroll ? scrollPixelsPerPoint : 1 / 72
    }

    // MARK: Geometry

    static func anchorRect(_ item: LetteringItem, on page: StoryPage, geometry: PageGeometry) -> CGRect {
        guard let slot = slot(of: item, on: page),
              let found = geometry.panelRects.first(where: { $0.panel.id == slot }) else { return geometry.trimRect }
        return found.rect
    }

    static func slot(of item: LetteringItem, on page: StoryPage) -> String? {
        guard let id = item.anchorPanelID else { return nil }
        return page.panels.first { $0.id == id }?.slotID
    }

    static func point(_ x: Double, _ y: Double, in rect: CGRect) -> CGPoint {
        CGPoint(x: rect.minX + CGFloat(x) * rect.width, y: rect.minY + CGFloat(y) * rect.height)
    }

    private static func fraction(_ p: CGPoint, in rect: CGRect) -> (x: Double, y: Double) {
        (Double((p.x - rect.minX) / max(rect.width, 1e-9)), Double((p.y - rect.minY) / max(rect.height, 1e-9)))
    }

    // MARK: Snapshots

    /// The page's lettering, back to front. `panelName` maps a slot to the
    /// export's panel name. Balloons painted into the art are left out unless
    /// `includePainted`.
    static func compose(_ page: StoryPage, geometry: PageGeometry, style: LetteringStyle,
                        language: LetteringLanguage? = nil, includePainted: Bool = false,
                        panelName: (String) -> String = { $0 }) -> [ComposedLettering] {
        page.lettering
            .filter { includePainted || PaintedTakes.painting($0, on: page, language: language) == nil }
            .sorted { ($0.layerOrder, $0.readingOrder) < ($1.layerOrder, $1.readingOrder) }
            .map { compose($0, on: page, geometry: geometry, style: style, language: language, panelName: panelName) }
    }

    /// `language` nil = the source language.
    static func compose(_ item: LetteringItem, on page: StoryPage, geometry: PageGeometry, style: LetteringStyle,
                        language: LetteringLanguage? = nil,
                        panelName: (String) -> String = { $0 }) -> ComposedLettering {
        let kind = item.kind
        let rect = anchorRect(item, on: page, geometry: geometry)
        let sourceLanguage = LetteringLanguage(code: page.chapter?.project?.letteringSourceLanguage ?? "en")
        let upper = item.uppercase ?? style.uppercase
        let source = ComposedLettering(
            id: item.id, kind: kind,
            text: upper ? item.text.uppercased(with: sourceLanguage.locale) : item.text,
            fontName: item.fontName ?? style.font(for: kind),
            fontSize: CGFloat(item.fontSize ?? style.size(for: kind)),
            alignment: item.alignment ?? style.alignment(for: kind),
            fillHex: item.fillHex ?? style.fill(for: kind),
            strokeHex: item.strokeHex ?? style.stroke,
            textHex: item.textHex ?? style.text,
            outlineWidth: CGFloat(item.outlineWidth ?? style.outlineWidth),
            width: CGFloat(item.width), rotation: CGFloat(item.rotation),
            center: point(item.centerX, item.centerY, in: rect),
            tail: point(item.tailX, item.tailY, in: rect),
            unitsPerPoint: unitsPerPoint(geometry),
            panelName: slot(of: item, on: page).map(panelName),
            language: sourceLanguage.code, fallbackFonts: sourceLanguage.fallbackFonts,
            rightToLeft: sourceLanguage.isRightToLeft)
        guard let language, language.code != sourceLanguage.code else { return source }

        guard let translation = item.translation(language.code) else {
            var out = source
            out.status = .untranslated
            return out
        }
        var out = source
        out.text = upper ? translation.text.uppercased(with: language.locale) : translation.text
        out.language = language.code
        out.fallbackFonts = language.fallbackFonts
        out.rightToLeft = language.isRightToLeft
        if item.fontName == nil, let font = language.font { out.fontName = font }
        if translation.isOutOfDate { out.status = .outOfDate }
        // A hand-set size is taken as it is.
        if translation.width != nil || translation.fontSize != nil {
            if let width = translation.width { out.width = CGFloat(width) }
            if let size = translation.fontSize { out.fontSize = CGFloat(size) }
            if LetteringRenderer.layout(out).breaksWord { out.status.insert(.doesNotFit) }
            return out
        }
        return LetteringRenderer.fit(out, to: source, anchor: rect)
    }

    /// The body runs past its anchor's edge (or the trim, for a page item).
    static func overflows(_ composed: ComposedLettering, anchor: CGRect) -> Bool {
        let slack = 0.5 * composed.unitsPerPoint
        return !anchor.insetBy(dx: -slack, dy: -slack).contains(LetteringRenderer.bodyRect(composed))
    }

    // MARK: Editing

    @discardableResult
    static func add(_ kind: LetteringKind, to page: StoryPage, panel: PagePanel?, geometry: PageGeometry,
                    context: ModelContext) -> LetteringItem {
        let item = LetteringItem(kind: kind)
        item.anchorPanelID = panel?.id
        item.text = kind == .soundEffect ? "Boom!" : "New \(kind.label.lowercased())"
        // Step down for each item already there, so a new one never hides another.
        let siblings = page.lettering.filter { $0.anchorPanelID == panel?.id }.count
        item.centerY = 0.2 + 0.12 * Double(siblings % 5)
        item.tailX = 0.5
        item.tailY = min(0.95, max(0.5, item.centerY + 0.25))
        append(item, to: page, geometry: geometry, context: context)
        return item
    }

    /// In front of everything, and read after everything the page reads before it.
    static func append(_ item: LetteringItem, to page: StoryPage, geometry: PageGeometry, context: ModelContext) {
        item.layerOrder = (page.lettering.map(\.layerOrder).max() ?? -1) + 1
        item.readingOrder = page.lettering.count
        insert(item, on: page, context: context)
        let mine = positionKey(item, on: page, geometry: geometry)
        var order = page.readingLettering.filter { $0.id != item.id }
        let index = order.firstIndex { mine < positionKey($0, on: page, geometry: geometry) } ?? order.count
        order.insert(item, at: index)
        number(order)
    }

    @discardableResult
    static func duplicate(_ item: LetteringItem, on page: StoryPage, geometry: PageGeometry,
                          context: ModelContext) -> LetteringItem {
        let copy = LetteringItem(kind: item.kind)
        copy.anchorPanelID = item.anchorPanelID
        copy.centerX = item.centerX
        copy.centerY = item.centerY
        copy.tailX = item.tailX
        copy.tailY = item.tailY
        copy.width = item.width
        copy.rotation = item.rotation
        copy.text = item.text
        copy.speaker = item.speaker
        copy.fontName = item.fontName
        copy.fontSize = item.fontSize
        copy.uppercase = item.uppercase
        copy.alignmentRaw = item.alignmentRaw
        copy.fillHex = item.fillHex
        copy.strokeHex = item.strokeHex
        copy.textHex = item.textHex
        copy.outlineWidth = item.outlineWidth
        for t in item.translations {
            let translation = LetteringTranslation(language: t.language, text: t.text, origin: t.origin, madeFrom: t.madeFrom)
            translation.reviewed = t.reviewed
            translation.width = t.width
            translation.fontSize = t.fontSize
            context.insert(translation)
            translation.item = copy
        }
        copy.layerOrder = (page.lettering.map(\.layerOrder).max() ?? -1) + 1
        insert(copy, on: page, context: context)
        var order = page.readingLettering.filter { $0.id != copy.id }
        order.insert(copy, at: (order.firstIndex { $0.id == item.id } ?? order.count - 1) + 1)
        number(order)
        let step = 10 * unitsPerPoint(geometry)
        moveBody(copy, by: CGSize(width: step, height: step), on: page, geometry: geometry)
        return copy
    }

    static func delete(_ item: LetteringItem, from page: StoryPage, context: ModelContext) {
        page.lettering.removeAll { $0.id == item.id }
        context.delete(item)
        number(page.readingLettering)
        touch(page)
    }

    private static func insert(_ item: LetteringItem, on page: StoryPage, context: ModelContext) {
        context.insert(item)
        item.page = page
        if !page.lettering.contains(where: { $0.id == item.id }) { page.lettering.append(item) }
        touch(page)
    }

    /// Move the balloon and its tail together, by canvas units.
    static func moveBody(_ item: LetteringItem, by delta: CGSize, on page: StoryPage, geometry: PageGeometry) {
        let rect = anchorRect(item, on: page, geometry: geometry)
        let dx = Double(delta.width / max(rect.width, 1e-9)), dy = Double(delta.height / max(rect.height, 1e-9))
        item.centerX += dx
        item.centerY += dy
        item.tailX += dx
        item.tailY += dy
        item.needsPlacing = false
        touch(page)
    }

    static func moveTail(_ item: LetteringItem, by delta: CGSize, on page: StoryPage, geometry: PageGeometry) {
        let rect = anchorRect(item, on: page, geometry: geometry)
        item.tailX += Double(delta.width / max(rect.width, 1e-9))
        item.tailY += Double(delta.height / max(rect.height, 1e-9))
        item.needsPlacing = false
        touch(page)
    }

    /// Anchor to another panel (nil = the page) without moving it on the page.
    static func setAnchor(_ panel: PagePanel?, for item: LetteringItem, on page: StoryPage, geometry: PageGeometry) {
        let old = anchorRect(item, on: page, geometry: geometry)
        let center = point(item.centerX, item.centerY, in: old)
        let tail = point(item.tailX, item.tailY, in: old)
        item.anchorPanelID = panel?.id
        let new = anchorRect(item, on: page, geometry: geometry)
        (item.centerX, item.centerY) = fraction(center, in: new)
        (item.tailX, item.tailY) = fraction(tail, in: new)
        touch(page)
    }

    // MARK: Order

    static func moveLayer(_ item: LetteringItem, by offset: Int, on page: StoryPage) {
        var order = page.lettering.sorted { ($0.layerOrder, $0.readingOrder) < ($1.layerOrder, $1.readingOrder) }
        guard let i = order.firstIndex(where: { $0.id == item.id }), order.indices.contains(i + offset) else { return }
        order.swapAt(i, i + offset)
        for (n, o) in order.enumerated() { o.layerOrder = n }
        touch(page)
    }

    static func moveReading(_ item: LetteringItem, by offset: Int, on page: StoryPage) {
        var order = page.readingLettering
        guard let i = order.firstIndex(where: { $0.id == item.id }), order.indices.contains(i + offset) else { return }
        order.swapAt(i, i + offset)
        number(order)
        touch(page)
    }

    /// Panels in template order, then top to bottom.
    static func sortReading(_ page: StoryPage, geometry: PageGeometry) {
        number(page.readingLettering.sorted {
            positionKey($0, on: page, geometry: geometry) < positionKey($1, on: page, geometry: geometry)
        })
        touch(page)
    }

    /// Page items read with the panel their centre falls in, or the next one down.
    private static func positionKey(_ item: LetteringItem, on page: StoryPage, geometry: PageGeometry) -> (Int, CGFloat) {
        let rects = geometry.panelRects
        let center = point(item.centerX, item.centerY, in: anchorRect(item, on: page, geometry: geometry))
        let slot = slot(of: item, on: page)
        let index = rects.firstIndex { $0.panel.id == slot }
            ?? rects.firstIndex { $0.rect.contains(center) }
            ?? rects.firstIndex { $0.rect.minY > center.y }
            ?? rects.count
        return (index, center.y)
    }

    private static func number(_ items: [LetteringItem]) {
        for (n, item) in items.enumerated() { item.readingOrder = n }
    }

    // MARK: Template swaps

    /// Before a swap drops panels, hand their lettering to the page in place,
    /// so nothing typed is lost with the panel.
    static func releaseLettering(on page: StoryPage, keepingFirst count: Int, geometry: PageGeometry) {
        let dropped = geometry.template.panels.dropFirst(count).compactMap { page.panel(forSlot: $0.id)?.id }
        for item in page.lettering where item.anchorPanelID.map(dropped.contains) == true {
            setAnchor(nil, for: item, on: page, geometry: geometry)
        }
    }

    static func touch(_ page: StoryPage) {
        page.chapter?.project?.modifiedAt = Date()
    }
}
