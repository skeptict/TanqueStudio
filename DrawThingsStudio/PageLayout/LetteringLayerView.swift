//
//  LetteringLayerView.swift
//  TanqueStudio
//
//  The page's lettering on the Pages canvas. One Canvas draws every balloon
//  with the export renderer; in Letter mode, clear shapes on top of it take
//  the clicks and drags.
//

import SwiftUI
import SwiftData

struct LetteringLayerView: View {
    let page: StoryPage
    let geometry: PageGeometry
    /// Canvas units to view points, and where the trim's corner sits.
    let scale: CGFloat
    let origin: CGPoint
    /// Nil outside Letter mode: draw only.
    var selection: Binding<UUID?>?
    /// Nil = the source language.
    var language: LetteringLanguage?
    /// Mark balloons that need a translator's attention.
    var showsStatus = false
    var onDelete: (LetteringItem) -> Void = { _ in }

    private enum Handle { case body, tail, width }
    private struct Drag { var id: UUID; var handle: Handle; var translation: CGSize }

    @State private var drag: Drag?
    @FocusState private var focused: UUID?

    private var style: LetteringStyle { .decode(page.chapter?.project?.letteringStyleJSON) }

    var body: some View {
        let items = LetteringController.compose(page, geometry: geometry, style: style, language: language).map(dragged)
        // Painted balloons are in the art already, but can still be picked and edited.
        let handled = selection == nil ? items
            : LetteringController.compose(page, geometry: geometry, style: style, language: language, includePainted: true).map(dragged)
        ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                context.withCGContext { cg in
                    cg.translateBy(x: origin.x, y: origin.y)
                    cg.scaleBy(x: scale, y: scale)
                    LetteringRenderer.draw(items, in: cg)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)

            if let selection {
                ForEach(handled, id: \.id) { composed in
                    bodyHandle(composed, painted: !items.contains { $0.id == composed.id }, selection: selection)
                }
                if let composed = handled.first(where: { $0.id == selection.wrappedValue }) {
                    selectionHandles(composed)
                }
            }
            if showsStatus {
                ForEach(items.filter { !$0.status.isEmpty }, id: \.id) { composed in
                    let size = viewSize(composed), center = view(composed.center)
                    let left = center.x - size.width / 2
                    // Beside the balloon, not on its first letter, unless that is off the canvas.
                    Color.clear.frame(width: 0, height: 0)
                        .overlay(alignment: left > 44 ? .trailing : .leading) { statusBadge(composed.status) }
                        .position(x: left - (left > 44 ? 1 : 0), y: center.y - size.height / 2 + 8)
                }
            }
        }
    }

    // MARK: Translation status

    private func statusBadge(_ status: ComposedLettering.Status) -> some View {
        HStack(spacing: 2) {
            if status.contains(.untranslated) { Image(systemName: "globe") }
            if status.contains(.outOfDate) { Image(systemName: "clock.arrow.circlepath") }
            if status.contains(.doesNotFit) { Image(systemName: "textformat.size") }
        }
        .font(.system(size: 9, weight: .semibold))
        .foregroundStyle(.black)
        .padding(3)
        .background(TanqueDS.Color.brass)
        .fixedSize()
        // The balloon under it takes the click, and its label says the same.
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func statusText(_ status: ComposedLettering.Status) -> String {
        (status.contains(.untranslated) ? ", not translated" : "")
            + (status.contains(.outOfDate) ? ", translation out of date" : "")
            + (status.contains(.doesNotFit) ? ", too long for its balloon" : "")
    }

    // MARK: Handles

    private func bodyHandle(_ composed: ComposedLettering, painted: Bool, selection: Binding<UUID?>) -> some View {
        let size = viewSize(composed)
        let center = view(composed.center)
        let item = page.lettering.first { $0.id == composed.id }
        let selected = selection.wrappedValue == composed.id
        let overflows = item.map {
            LetteringController.overflows(composed, anchor: LetteringController.anchorRect($0, on: page, geometry: geometry))
        } ?? false
        return Rectangle()
            .fill(Color.clear)
            .overlay {
                if selected { Rectangle().strokeBorder(TanqueDS.Color.brass, lineWidth: 1.5) }
            }
            .overlay(alignment: .topTrailing) {
                if overflows {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.black)
                        .padding(3)
                        .background(TanqueDS.Color.brass)
                        .help("This runs past the edge of its panel.")
                }
            }
            .overlay {
                if painted, !selected {
                    Rectangle().strokeBorder(TanqueDS.Color.brass.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                        .help("Painted into the art.")
                }
            }
            .overlay {
                if item?.needsPlacing == true, !selected {
                    Rectangle().strokeBorder(TanqueDS.Color.brass, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        .help("New from the script: drag it into place.")
                }
            }
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
            .rotationEffect(.degrees(Double(composed.rotation)))
            .gesture(dragGesture(composed.id, .body) { selection.wrappedValue = composed.id; focused = composed.id })
            .simultaneousGesture(TapGesture().onEnded { selection.wrappedValue = composed.id; focused = composed.id })
            // Focus sits on each balloon, not the layer: a focusable layer is an
            // accessibility element over the whole canvas and hides the panels.
            .modifier(LetteringKeys(id: composed.id, focused: $focused,
                                    onMove: { if let item { nudge(item, $0) } },
                                    onDelete: { if let item { onDelete(item) } }))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(composed.kind.label): \(composed.text)\(overflows ? ", runs past its panel" : "")\(item?.needsPlacing == true ? ", to place" : "")\(painted ? ", painted into the art" : "")\(statusText(composed.status))")
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { selection.wrappedValue = composed.id }
            .position(center)
    }

    @ViewBuilder
    private func selectionHandles(_ composed: ComposedLettering) -> some View {
        let angle = composed.rotation * .pi / 180
        let half = viewSize(composed).width / 2
        let center = view(composed.center)
        knob("arrow.left.and.right")
            .gesture(dragGesture(composed.id, .width))
            .accessibilityLabel("Width")
            .position(x: center.x + cos(angle) * half, y: center.y + sin(angle) * half)
        if composed.kind.hasTail {
            knob("scope")
                .gesture(dragGesture(composed.id, .tail))
                .accessibilityLabel("Tail")
                .position(view(composed.tail))
        }
    }

    private func knob(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 7, weight: .bold))
            .foregroundStyle(.black)
            .frame(width: 14, height: 14)
            .background(Circle().fill(TanqueDS.Color.brass))
            .overlay(Circle().strokeBorder(Color.black.opacity(0.6), lineWidth: 1))
            .padding(4)
            .contentShape(Circle())
    }

    // MARK: Dragging

    /// The model changes once, when the drag ends; until then only the drawing moves.
    private func dragGesture(_ id: UUID, _ handle: Handle, onStart: @escaping () -> Void = {}) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { value in
                if drag == nil { onStart() }
                drag = Drag(id: id, handle: handle, translation: value.translation)
            }
            .onEnded { value in
                drag = nil
                commit(Drag(id: id, handle: handle, translation: value.translation))
            }
    }

    private func dragged(_ item: ComposedLettering) -> ComposedLettering {
        guard let drag, drag.id == item.id else { return item }
        let delta = units(drag.translation)
        switch drag.handle {
        case .body: return item.offsetBy(dx: delta.width, dy: delta.height)
        case .tail:
            var out = item
            out.tail.x += delta.width
            out.tail.y += delta.height
            return out
        case .width:
            var out = item
            out.width = CGFloat(newWidth(Double(item.width), rotation: Double(item.rotation), delta))
            return out
        }
    }

    private func commit(_ drag: Drag) {
        guard let item = page.lettering.first(where: { $0.id == drag.id }) else { return }
        let delta = units(drag.translation)
        switch drag.handle {
        case .body: LetteringController.moveBody(item, by: delta, on: page, geometry: geometry)
        case .tail: LetteringController.moveTail(item, by: delta, on: page, geometry: geometry)
        case .width:
            let shown = LetteringController.compose(item, on: page, geometry: geometry, style: style, language: language)
            let width = newWidth(Double(shown.width), rotation: item.rotation, delta)
            if let language, let translation = item.translation(language.code) {
                translation.width = width
            } else {
                item.width = width
            }
            LetteringController.touch(page)
        }
    }

    /// The centre stays put, so the edge under the pointer moves half as far as the width.
    private func newWidth(_ width: Double, rotation: Double, _ delta: CGSize) -> Double {
        let angle = rotation * .pi / 180
        let along = Double(delta.width) * cos(angle) + Double(delta.height) * sin(angle)
        return max(30, width + 2 * along / Double(LetteringController.unitsPerPoint(geometry)))
    }

    private func nudge(_ item: LetteringItem, _ points: CGSize) {
        let u = LetteringController.unitsPerPoint(geometry)
        LetteringController.moveBody(item, by: CGSize(width: points.width * u, height: points.height * u),
                                     on: page, geometry: geometry)
    }

    // MARK: Mapping

    private func view(_ p: CGPoint) -> CGPoint { CGPoint(x: origin.x + p.x * scale, y: origin.y + p.y * scale) }
    private func units(_ s: CGSize) -> CGSize { CGSize(width: s.width / scale, height: s.height / scale) }

    private func viewSize(_ composed: ComposedLettering) -> CGSize {
        let size = LetteringRenderer.layout(composed).size
        let s = composed.unitsPerPoint * scale
        return CGSize(width: size.width * s, height: size.height * s)
    }
}

/// Arrow keys nudge a point (ten with Shift); Delete removes.
private struct LetteringKeys: ViewModifier {
    let id: UUID
    var focused: FocusState<UUID?>.Binding
    let onMove: (CGSize) -> Void
    let onDelete: () -> Void

    func body(content: Content) -> some View {
        content
            .focusable()
            .focusEffectDisabled()
            .focused(focused, equals: id)
            .onKeyPress(phases: [.down, .repeat]) { press in
                let step: CGFloat = press.modifiers.contains(.shift) ? 10 : 1
                switch press.key {
                case .leftArrow: onMove(CGSize(width: -step, height: 0))
                case .rightArrow: onMove(CGSize(width: step, height: 0))
                case .upArrow: onMove(CGSize(width: 0, height: -step))
                case .downArrow: onMove(CGSize(width: 0, height: step))
                // The Delete key arrives as U+007F, which isn't `.delete` (U+0008).
                case .delete, .deleteForward, KeyEquivalent("\u{7F}"): onDelete()
                default: return .ignored
                }
                return .handled
            }
    }
}
