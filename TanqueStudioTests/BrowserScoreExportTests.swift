//
//  BrowserScoreExportTests.swift
//  TanqueStudioTests
//
//  Score this clip, phase 3: the Project Browser's pieces around the shared
//  score sheet. The fitting and mixing are covered by ScoreFitterTests.
//

import SQLite3
import XCTest
@testable import Tanque_Studio

final class BrowserScoreExportTests: XCTestCase {

    func testPromptSlugMatchesTheSeriesSlugRules() {
        XCTAssertEqual(GenerateViewModel.promptSlug("A cat, riding a bike!"), "a-cat-riding-a-bike")
        XCTAssertEqual(GenerateViewModel.promptSlug("  --  "), "video")
        XCTAssertLessThanOrEqual(GenerateViewModel.promptSlug(String(repeating: "word ", count: 30)).count, 40)
    }

    /// A clip with no soundtrack, or no usable length, gives no Draw Things
    /// audio: the sheet then hides its slider instead of mixing in silence.
    func testClipAudioIsNilWithoutATrack() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("score-browser-\(UUID().uuidString).sqlite3")
        defer { try? FileManager.default.removeItem(at: url) }
        var raw: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &raw), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(raw, "CREATE TABLE tensors (name TEXT, type INTEGER, format INTEGER, datatype INTEGER, dim BLOB, data BLOB, PRIMARY KEY (name))", nil, nil, nil), SQLITE_OK)
        sqlite3_close(raw)

        let db = try XCTUnwrap(DTProjectDatabase(fileURL: url))
        XCTAssertNil(DTProjectBrowserViewModel.clipAudio(db: db, audioId: nil, frameCount: 49, fps: 25))
        XCTAssertNil(DTProjectBrowserViewModel.clipAudio(db: db, audioId: 0, frameCount: 49, fps: 25))
        XCTAssertNil(DTProjectBrowserViewModel.clipAudio(db: db, audioId: 7, frameCount: 49, fps: 25))
        XCTAssertNil(DTProjectBrowserViewModel.clipAudio(db: db, audioId: 7, frameCount: 49, fps: 0))
    }
}
