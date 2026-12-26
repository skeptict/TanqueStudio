import XCTest
@testable import Tanque_Studio

/// Coverage for how the Project Browser sidebar tells its folders apart.
///
/// Projects used to be grouped by the folder's label, which for anything outside
/// `/Volumes` is just its last path component. Two folders both called "Projects"
/// therefore shared one group, and each listed the other's files as its own.
@MainActor
final class DTProjectFolderTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DTProjectFolderTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    /// `root/<parent>/Projects`, holding one empty `<project>.sqlite3`. Listing
    /// only looks at the directory, so the file never has to be a real database.
    private func makeFolder(in parent: String, project: String) throws -> DTBookmarkedFolder {
        let url = root.appendingPathComponent(parent, isDirectory: true)
            .appendingPathComponent("Projects", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data().write(to: url.appendingPathComponent("\(project).sqlite3"))
        return DTBookmarkedFolder(id: UUID(), url: url, label: url.lastPathComponent,
                                  isAvailable: true, bookmarkData: nil)
    }

    func testFoldersWithTheSameNameListOnlyTheirOwnProjects() throws {
        let first = try makeFolder(in: "a", project: "one")
        let second = try makeFolder(in: "b", project: "two")
        XCTAssertEqual(first.label, second.label, "The test needs folders whose labels collide")

        let vm = DTProjectBrowserViewModel()
        vm.folders = [first, second]
        vm.reloadAllProjects()

        XCTAssertEqual(vm.projectsByFolder[first.url.path]?.map(\.name), ["one"])
        XCTAssertEqual(vm.projectsByFolder[second.url.path]?.map(\.name), ["two"])
    }

    func testParentDisplayPath() {
        let cases: [(path: String, expected: String?)] = [
            ("/Users/me/Art", "~"),
            ("/Users/me/Art/DT", "~/Art"),
            ("/Volumes/SSD/Art/DT", "SSD/Art"),
            // Shares a prefix with home without being inside it.
            ("/Users/metoo/Art", "/Users/metoo"),
            ("/Volumes/SSD", nil),
        ]
        for (path, expected) in cases {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            XCTAssertEqual(DTBookmarkedFolder.parentDisplayPath(for: url, home: "/Users/me"), expected, path)
        }
    }
}
