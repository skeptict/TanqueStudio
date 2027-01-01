import XCTest
import DrawThingsClient
import FlatBuffers
@testable import Tanque_Studio

/// Unit coverage for the tiling group (gRPC config parity Batch D).
///
/// The whole point of these tests is the **unit boundary**, because tiling is the
/// one field group where the units differ per layer and getting it wrong is silent
/// rather than loud — a 1024 stored as ÷64 units means 16 pixels, and nothing
/// crashes.
///
///   Tanque Studio config, DT config JSON, DT metadata, StoryFlow projects → pixels
///   client wrapper                                                        → pixels
///   FlatBuffer wire                                                       → ÷64 units
final class TilingConfigTests: XCTestCase {

    // MARK: - Defaults

    /// The defaults must equal what the client was already applying implicitly, or
    /// surfacing these fields would silently change existing renders: 16/16/2 and
    /// 10/10/2 in the wire's units of 64.
    func testDefaultsMatchTheClientsOwnImplicitValues() {
        let config = DrawThingsGenerationConfig()

        XCTAssertFalse(config.tiledDiffusion)
        XCTAssertEqual(config.diffusionTileWidth, 16 * 64)    // 1024
        XCTAssertEqual(config.diffusionTileHeight, 16 * 64)   // 1024
        XCTAssertEqual(config.diffusionTileOverlap, 2 * 64)   // 128

        XCTAssertFalse(config.tiledDecoding)
        XCTAssertEqual(config.decodingTileWidth, 10 * 64)     // 640
        XCTAssertEqual(config.decodingTileHeight, 10 * 64)    // 640
        XCTAssertEqual(config.decodingTileOverlap, 2 * 64)    // 128
    }

    /// A config JSON with no tiling keys must decode to those same defaults rather
    /// than to zeros — a zero tile would encode as "no tile" on the wire. This is the
    /// metadata-written-by-an-older-build case the decoder's tolerance exists for.
    /// (The non-tiling keys here are the ones the decoder requires outright; only
    /// post-v0.7.0 fields use `decodeIfPresent`.)
    func testDecodingAConfigWithoutTilingKeysYieldsDefaults() throws {
        let json = """
        {"width":1024,"height":1024,"steps":8,"guidanceScale":1.0,"seed":42,
         "seedMode":"Scale Alike","sampler":"UniPC Trailing","model":"x.ckpt",
         "shift":3.0,"strength":1.0}
        """.data(using: .utf8)!
        let config = try JSONDecoder().decode(DrawThingsGenerationConfig.self, from: json)

        XCTAssertEqual(config.diffusionTileWidth, 1024)
        XCTAssertEqual(config.decodingTileWidth, 640)
        XCTAssertEqual(config.decodingTileOverlap, 128)
    }

    // MARK: - On the wire

    /// What Draw Things actually receives, in its units of 64. The conversion is split
    /// between this app and the client library, so checking either half alone proves
    /// nothing: in 0.9.69 both divided by 64, every tile went out as 0, and a tiled
    /// render came back as a small blurry preview while the tests here stayed green.
    @MainActor
    private func wire(_ config: DrawThingsGenerationConfig) throws -> GenerationConfiguration {
        let client = DrawThingsGRPCClient(host: "127.0.0.1", port: 7859)
        var buffer = ByteBuffer(data: try client.convertConfig(config).toFlatBufferData())
        return getRoot(byteBuffer: &buffer)
    }

    @MainActor
    func testTileSizesArriveInUnitsOf64() throws {
        var config = DrawThingsGenerationConfig()
        config.tiledDecoding = true
        config.decodingTileWidth = 256; config.decodingTileHeight = 704; config.decodingTileOverlap = 64
        config.tiledDiffusion = true
        config.diffusionTileWidth = 1920; config.diffusionTileHeight = 768; config.diffusionTileOverlap = 192

        let sent = try wire(config)
        XCTAssertTrue(sent.tiledDecoding)
        XCTAssertEqual([sent.decodingTileWidth, sent.decodingTileHeight, sent.decodingTileOverlap], [4, 11, 1])
        XCTAssertTrue(sent.tiledDiffusion)
        XCTAssertEqual([sent.diffusionTileWidth, sent.diffusionTileHeight, sent.diffusionTileOverlap], [30, 12, 3])
    }

    /// 640/640/128 and 1024/1024/128, which are also Draw Things' own defaults.
    @MainActor
    func testDefaultTileSizesArriveAsDrawThingsDefaults() throws {
        let sent = try wire(DrawThingsGenerationConfig())
        XCTAssertEqual([sent.decodingTileWidth, sent.decodingTileHeight, sent.decodingTileOverlap], [10, 10, 2])
        XCTAssertEqual([sent.diffusionTileWidth, sent.diffusionTileHeight, sent.diffusionTileOverlap], [16, 16, 2])
    }

    /// No value may reach Draw Things as a zero-size tile.
    @MainActor
    func testTinyTileSizesNeverArriveAsZero() throws {
        for pixels in [63, 1, 0, -64] {
            var config = DrawThingsGenerationConfig()
            config.decodingTileWidth = pixels; config.decodingTileHeight = pixels; config.decodingTileOverlap = pixels
            config.diffusionTileWidth = pixels; config.diffusionTileHeight = pixels; config.diffusionTileOverlap = pixels
            let sent = try wire(config)
            XCTAssertEqual([sent.decodingTileWidth, sent.decodingTileHeight, sent.decodingTileOverlap,
                            sent.diffusionTileWidth, sent.diffusionTileHeight, sent.diffusionTileOverlap],
                           [1, 1, 1, 1, 1, 1], "\(pixels) px")
        }
    }

    // MARK: - DT config import/export

    /// The values from Ned's real character-sheet StoryFlow project, which is what
    /// made this batch concrete. They are pixels in the source JSON and must stay
    /// pixels through import.
    func testImportsRealTilingValuesAsPixels() throws {
        let json = """
        {"model":"krea.ckpt","tiledDecoding":true,"decodingTileWidth":1920,
         "decodingTileHeight":704,"decodingTileOverlap":128,
         "tiledDiffusion":false,"diffusionTileWidth":1024,
         "diffusionTileHeight":1024,"diffusionTileOverlap":128}
        """
        var config = DrawThingsGenerationConfig()
        DTConfigExporter.mergeDTClipboard(json, into: &config)

        XCTAssertTrue(config.tiledDecoding)
        XCTAssertEqual(config.decodingTileWidth, 1920)
        XCTAssertEqual(config.decodingTileHeight, 704)
        XCTAssertEqual(config.decodingTileOverlap, 128)
        XCTAssertFalse(config.tiledDiffusion)
        XCTAssertEqual(config.diffusionTileWidth, 1024)
    }

    /// Export emits only the enabled group, matching the rule Hires Fix already
    /// follows and DT's own metadata (ImageConverter.swift only writes the keys
    /// when the flag is on).
    func testExportEmitsOnlyTheEnabledGroup() throws {
        var config = DrawThingsGenerationConfig()
        config.tiledDecoding = true
        config.decodingTileWidth = 1920
        config.decodingTileHeight = 704
        config.decodingTileOverlap = 128

        let dict = try exportedDictionary(config)

        XCTAssertEqual(dict["tiledDecoding"] as? Bool, true)
        XCTAssertEqual(dict["decodingTileWidth"] as? Int, 1920)
        XCTAssertEqual(dict["decodingTileHeight"] as? Int, 704)
        XCTAssertEqual(dict["decodingTileOverlap"] as? Int, 128)
        XCTAssertNil(dict["tiledDiffusion"], "disabled group must not be emitted")
        XCTAssertNil(dict["diffusionTileWidth"])
    }

    func testTilingSurvivesAnExportImportRoundTrip() throws {
        var original = DrawThingsGenerationConfig()
        original.tiledDiffusion = true
        original.diffusionTileWidth = 1536
        original.diffusionTileHeight = 1024
        original.diffusionTileOverlap = 192

        let exported = try XCTUnwrap(DTConfigExporter.encodeDTClipboard(config: original))
        var restored = DrawThingsGenerationConfig()
        DTConfigExporter.mergeDTClipboard(exported, into: &restored)

        XCTAssertTrue(restored.tiledDiffusion)
        XCTAssertEqual(restored.diffusionTileWidth, 1536)
        XCTAssertEqual(restored.diffusionTileHeight, 1024)
        XCTAssertEqual(restored.diffusionTileOverlap, 192)
    }

    // MARK: - Helpers

    private func exportedDictionary(_ config: DrawThingsGenerationConfig) throws -> [String: Any] {
        let json = try XCTUnwrap(DTConfigExporter.encodeDTClipboard(config: config))
        let data = try XCTUnwrap(json.data(using: .utf8))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
