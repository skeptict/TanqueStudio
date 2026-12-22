import XCTest
@testable import Tanque_Studio

/// The "Generated" toast goes by `lastRunDelivered`, not by whether an image is showing:
/// cancelling with an earlier image on the canvas used to announce it as finished.
@MainActor
final class GeneratedToastTests: XCTestCase {
    func testCancellingIsNotADelivery() {
        let vm = GenerateViewModel()
        vm.generatedImage = NSImage(size: NSSize(width: 8, height: 8))
        XCTAssertFalse(vm.lastRunDelivered, "an image on the canvas isn't a finished run")

        // Even when an earlier image of the same multi-image run had arrived.
        vm.isGenerating = true
        vm.lastRunDelivered = true
        vm.cancelGeneration()
        XCTAssertFalse(vm.isGenerating)
        XCTAssertFalse(vm.lastRunDelivered)
    }
}
