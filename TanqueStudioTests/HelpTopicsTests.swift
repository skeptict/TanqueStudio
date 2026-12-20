import XCTest
@testable import Tanque_Studio

/// The bundled Help topics. `HelpLibrary` drops a topic whose file isn't in the bundle
/// without a word, and sorts the sidebar by each file's `order:`, so a missing file or a
/// clashing number would only show up as a quietly wrong Help window.
@MainActor
final class HelpTopicsTests: XCTestCase {

    func testEveryListedTopicIsBundled() {
        let loaded = Set(HelpLibrary.topics.map(\.id))
        let missing = HelpLibrary.topicSlugs.filter { !loaded.contains($0) }
        XCTAssertEqual(missing, [], "listed in topicSlugs but not found in the app bundle")
    }

    func testSidebarFollowsTopicSlugs() {
        // Front-matter `order:` decides the sidebar; it should agree with the list.
        XCTAssertEqual(HelpLibrary.topics.map(\.id), HelpLibrary.topicSlugs)
    }

    func testOrdersAreUnique() {
        let orders = HelpLibrary.topics.map(\.order)
        XCTAssertEqual(orders.count, Set(orders).count, "two topics share an order:")
    }

    func testEveryTopicHasATitleAndABody() {
        for topic in HelpLibrary.topics {
            XCTAssertNotEqual(topic.title, topic.id, "\(topic.id) has no title: front matter")
            XCTAssertFalse(topic.markdown.isEmpty, "\(topic.id) is empty")
            XCTAssertFalse(topic.markdown.hasPrefix("---"), "\(topic.id)'s front matter wasn't stripped")
        }
    }
}
