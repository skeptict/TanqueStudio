//
//  CanvasErrorBannerTests.swift
//  TanqueStudioTests
//
//  The main window takes its minimum size from its content (`.contentMinSize`), so a
//  view on the canvas whose height grows as its offered width shrinks can push the
//  window past the screen. That happened on an Intel iMac: clicking a deleted image's
//  thumbnail showed "Image file not found at: <path>", and the window grew below the
//  bottom of the display. These tests measure heights the way a minimum-size pass can:
//  at a near-zero width.
//

import XCTest
import SwiftUI
import AppKit
@testable import Tanque_Studio

@MainActor
final class CanvasErrorBannerTests: XCTestCase {

    /// A real missing-file message: a long path with no spaces to break at.
    private let message = "Image file not found at: /Users/someone/Library/Containers/tanque.org.TanqueStudio/Data/Library/Application Support/TanqueStudio/Images/2026-12-20/generated_1797807116212_seed2705146814.png"

    private func height<V: View>(_ view: V, width: CGFloat) -> CGFloat {
        NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: width, height: 0)).height
    }

    func testTheBannerIsNoTallerWhenOfferedAlmostNoWidth() {
        let banner = CanvasErrorBanner(message: message, onDismiss: {})
        let narrow = height(banner, width: 0)
        let normal = height(banner, width: 452)   // 420 + the banner's outer padding
        XCTAssertLessThan(narrow, 200, "at zero width the banner is \(narrow) pt tall; the window would grow to fit it")
        XCTAssertEqual(narrow, normal, accuracy: 30, "the banner's height should not depend on its width")
    }

    /// The Focus Room canvas's guard: even text that grows vertically, placed on the
    /// canvas, must not give the canvas (and so the window) a minimum height.
    func testTheCanvasReportsNoMinimumHeightWhateverItHolds() {
        let canvas = ZStack {
            Text(message)
                .font(TanqueDS.Font.mono(11.5))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 420)
        }
        .canvasDoesNotSizeWindow()
        XCTAssertLessThan(height(canvas, width: 0), 1)
    }

    /// Control: the same message as text that grows vertically, as the banner had it,
    /// measured the same way. If this stops coming out tall, the measurement above no
    /// longer exercises the failure, and the test needs another way to reach it.
    func testTheMeasurementStillCatchesTextThatGrowsVertically() {
        let grows = Text(message)
            .font(TanqueDS.Font.mono(11.5))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 420)
        XCTAssertGreaterThan(height(grows, width: 0), 1000)
    }
}
