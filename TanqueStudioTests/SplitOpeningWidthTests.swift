import AppKit
import SwiftUI
import XCTest
@testable import Tanque_Studio

/// The Project Browser's three columns, with the same limits.
@MainActor
final class SplitOpeningWidthTests: XCTestCase {

    private struct Columns: View {
        var body: some View {
            HSplitView {
                Color.clear
                    .frame(minWidth: 200, idealWidth: 240, maxWidth: 600)
                    .opensSplit(at: 300)
                Color.clear.frame(minWidth: 300, idealWidth: 500)
                Color.clear.frame(minWidth: 280, idealWidth: 340)
            }
        }
    }

    func testOpensAtTheGivenWidthAndKeepsADraggedOne() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1469, height: 800),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = NSHostingView(rootView: Columns())
        window.contentView = host
        settle(host)
        let split = try XCTUnwrap(findSplit(in: host))
        func projectsWidth() -> CGFloat { split.arrangedSubviews[0].frame.width }

        XCTAssertEqual(projectsWidth(), 300, accuracy: 1)

        // A resize there and back must not hand it an even third.
        window.setContentSize(NSSize(width: 1200, height: 800)); settle(host)
        XCTAssertLessThanOrEqual(projectsWidth(), 301)
        window.setContentSize(NSSize(width: 1469, height: 800)); settle(host)
        XCTAssertEqual(projectsWidth(), 300, accuracy: 1)

        // Still draggable to its maximum, and not pulled back to the opening width.
        split.setPosition(900, ofDividerAt: 0); settle(host)
        XCTAssertEqual(projectsWidth(), 600, accuracy: 1)
        split.setPosition(420, ofDividerAt: 0); settle(host)
        XCTAssertEqual(projectsWidth(), 420, accuracy: 1)
    }

    private func settle(_ view: NSView) {
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        view.layoutSubtreeIfNeeded()
    }

    private func findSplit(in view: NSView) -> NSSplitView? {
        if let split = view as? NSSplitView { return split }
        for child in view.subviews { if let split = findSplit(in: child) { return split } }
        return nil
    }
}
