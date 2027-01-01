import Foundation
import SwiftData

/// ⌘K's "Letter This Page": finds the page to letter and carries the request down to the
/// page editor, which Story Studio may still have to open.
@Observable
final class LetterShortcut {
    static let shared = LetterShortcut()

    struct Target: Equatable {
        let projectID: UUID
        let chapterID: UUID
        /// Nil when the chapter has no pages yet: the editor opens on Add Page….
        let pageID: UUID?
        /// The page is the last one shown in the page editor, not a stand-in.
        let isLastShown: Bool
        /// "Book · Chapter One · Page 3"
        let label: String
    }

    /// Set by the command; cleared by the page editor once it shows the target.
    var request: Target?

    private static let lastPageKey = "tanqueStudio.letter.lastPageID"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func noteShown(_ pageID: UUID) {
        defaults.set(pageID.uuidString, forKey: Self.lastPageKey)
    }

    /// The last page shown in the page editor. Failing that, the first page of the most
    /// recently changed project that has one; failing that, a chapter to add a page to.
    func target(in context: ModelContext) -> Target? {
        if let id = defaults.string(forKey: Self.lastPageKey).flatMap(UUID.init(uuidString:)),
           let page = try? context.fetch(FetchDescriptor<StoryPage>(predicate: #Predicate { $0.id == id })).first,
           let chapter = page.chapter, let project = chapter.project {
            return Self.target(project, chapter, page, isLastShown: true)
        }
        let projects = (try? context.fetch(FetchDescriptor<StoryProject>(
            sortBy: [SortDescriptor(\.modifiedAt, order: .reverse)]))) ?? []
        for project in projects {
            for chapter in project.sortedChapters {
                if let page = chapter.sortedPages.first {
                    return Self.target(project, chapter, page, isLastShown: false)
                }
            }
        }
        for project in projects {
            if let chapter = project.sortedChapters.first {
                return Self.target(project, chapter, nil, isLastShown: false)
            }
        }
        return nil
    }

    private static func target(_ project: StoryProject, _ chapter: StoryChapter, _ page: StoryPage?,
                               isLastShown: Bool) -> Target {
        var parts = [project.name, chapter.title].map { $0.isEmpty ? "Untitled" : $0 }
        if let page, let range = PageLayoutController.pageNumbers(chapter.sortedPages)[page.id] {
            parts.append(range.count > 1 ? "Pages \(range.lowerBound)–\(range.upperBound)" : "Page \(range.lowerBound)")
        }
        return Target(projectID: project.id, chapterID: chapter.id, pageID: page?.id,
                      isLastShown: isLastShown, label: parts.joined(separator: " · "))
    }
}
