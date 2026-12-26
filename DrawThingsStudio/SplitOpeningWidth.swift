import AppKit
import SwiftUI

extension View {
    /// Opens the first column of an `HSplitView` at `width`; it can still be dragged
    /// up to its own maximum. Needed because `HSplitView` ignores `idealWidth` and
    /// shares the space evenly between its columns, up to each one's maximum.
    func opensSplit(at width: CGFloat) -> some View {
        background(SplitOpeningWidth(width: width))
    }
}

private struct SplitOpeningWidth: NSViewRepresentable {
    let width: CGFloat

    func makeNSView(context: Context) -> OpenerView { OpenerView(width: width) }
    func updateNSView(_ view: OpenerView, context: Context) {}

    final class OpenerView: NSView {
        private let width: CGFloat
        private var isDone = false

        init(width: CGFloat) {
            self.width = width
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func layout() {
            super.layout()
            guard !isDone else { return }
            // Once this layout pass is over: moving the divider starts another.
            DispatchQueue.main.async { [weak self] in self?.moveDivider() }
        }

        private func moveDivider() {
            guard !isDone, window != nil else { return }
            var ancestor = superview
            while let view = ancestor, !(view is NSSplitView) { ancestor = view.superview }
            guard let split = ancestor as? NSSplitView, split.bounds.width > 0 else { return }
            isDone = true
            split.setPosition(width, ofDividerAt: 0)
        }
    }
}
