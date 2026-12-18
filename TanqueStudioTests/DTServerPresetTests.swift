import XCTest
@testable import Tanque_Studio

/// Pure tests only — nothing here touches `AppSettings.shared` or
/// `UserDefaults.standard`, which in this app-hosted process are the user's real ones.
final class DTServerPresetTests: XCTestCase {

    private let cloud = DTServerPreset(name: "DT+ cloud", host: "localhost", port: 7859)
    private let m4 = DTServerPreset(name: "M4", host: "neds-macbook-pro", port: 7859, sharedSecret: "8EA9N6UM")

    // MARK: matching

    func testMatchesExactConnection() {
        let hit = DTServerPresets.matching(host: "localhost", port: 7859, sharedSecret: "", in: [m4, cloud])
        XCTAssertEqual(hit?.id, cloud.id)
    }

    func testHostMatchIgnoresCaseAndSurroundingSpace() {
        let hit = DTServerPresets.matching(host: "  Neds-MacBook-Pro ", port: 7859, sharedSecret: "8EA9N6UM", in: [cloud, m4])
        XCTAssertEqual(hit?.id, m4.id)
    }

    func testSecretMatchIgnoresSpacesTheWayTheTransportDoes() {
        let hit = DTServerPresets.matching(host: "neds-macbook-pro", port: 7859, sharedSecret: "8EA9 N6UM", in: [m4])
        XCTAssertEqual(hit?.id, m4.id)
    }

    func testDifferentPortIsNotAMatch() {
        XCTAssertNil(DTServerPresets.matching(host: "localhost", port: 7860, sharedSecret: "", in: [cloud]))
    }

    func testDifferentSecretIsNotAMatch() {
        XCTAssertNil(DTServerPresets.matching(host: "neds-macbook-pro", port: 7859, sharedSecret: "WRONG", in: [m4]))
    }

    func testHandEnteredHostMatchesNothing() {
        XCTAssertNil(DTServerPresets.matching(host: "192.168.1.2", port: 7859, sharedSecret: "", in: [cloud, m4]))
    }

    // MARK: saving

    func testSavingNewNameAppends() {
        let result = DTServerPresets.saving(name: " iMac ", host: " skepticts-imac ", port: 7859, sharedSecret: "", into: [cloud])
        XCTAssertEqual(result.presets.count, 2)
        XCTAssertEqual(result.saved.name, "iMac")
        XCTAssertEqual(result.saved.host, "skepticts-imac")
        XCTAssertEqual(result.presets.last, result.saved)
    }

    func testSavingExistingNameUpdatesInPlaceKeepingIdAndPosition() {
        let result = DTServerPresets.saving(name: "dt+ CLOUD", host: "tanque", port: 7860, sharedSecret: "S", into: [cloud, m4])
        XCTAssertEqual(result.presets.count, 2)
        XCTAssertEqual(result.presets[0].id, cloud.id)
        XCTAssertEqual(result.presets[0].name, "DT+ cloud", "the stored name is kept, not the casing typed")
        XCTAssertEqual(result.presets[0].address, "tanque:7860")
        XCTAssertEqual(result.presets[0].sharedSecret, "S")
        XCTAssertEqual(result.presets[1], m4)
    }

    // MARK: persistence

    func testRoundTripsThroughData() {
        let data = DTServerPresets.encode([cloud, m4])
        XCTAssertEqual(DTServerPresets.decode(data), [cloud, m4])
    }

    func testMissingOrCorruptDataDecodesToEmpty() {
        XCTAssertEqual(DTServerPresets.decode(nil), [])
        XCTAssertEqual(DTServerPresets.decode(Data("not json".utf8)), [])
    }
}
