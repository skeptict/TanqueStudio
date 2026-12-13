import AppKit
import Foundation
import Observation

/// Assist for the Writing Desk: the same LLM operations as Generate's Assist,
/// run on what's written on the sheet, plus somewhere to keep the prompts that
/// come out of it.
///
/// It has its own `AssistController`, so a run here never disturbs Generate's
/// Assist and the other way round. Shared, because the Labs page is rebuilt on
/// every visit and a run has to survive a trip to another tab.
@MainActor
@Observable
final class WritingDeskAssist {
    static let shared = WritingDeskAssist()

    /// Two ways to use it, kept side by side so they can be compared.
    enum Mode: String, CaseIterable {
        /// Picker and Run in the toolbar; the answer types itself onto the sheet.
        case machine
        /// A panel beside the desk, like Generate's Assist.
        case panel

        var label: String { self == .machine ? "On the machine" : "Side panel" }
    }

    /// What a run reads from the sheet.
    enum InputScope: String, CaseIterable {
        case lastParagraph
        case wholeSheet

        var label: String { self == .lastParagraph ? "Last paragraph" : "Whole sheet" }
    }

    enum Keys {
        static let mode = "writingDesk.assistMode"
        static let inputScope = "writingDesk.assistInputScope"
        static let promptsFolderBookmark = "writingDesk.promptsFolderBookmark"
    }

    let controller: AssistController
    private let defaults: UserDefaults

    var mode: Mode { didSet { defaults.set(mode.rawValue, forKey: Keys.mode) } }
    var inputScope: InputScope { didSet { defaults.set(inputScope.rawValue, forKey: Keys.inputScope) } }
    /// The folder prompts are saved into, for display. Nil until one is chosen.
    private(set) var promptsFolderName: String?
    /// The last answer printed on the sheet. While the sheet still ends with it,
    /// it is "the prompt" even if it runs to several paragraphs.
    var lastPrinted: String?

    init(controller: AssistController? = nil, defaults: UserDefaults = .standard) {
        self.controller = controller ?? AssistController()
        self.defaults = defaults
        mode = Mode(rawValue: defaults.string(forKey: Keys.mode) ?? "") ?? .machine
        inputScope = InputScope(rawValue: defaults.string(forKey: Keys.inputScope) ?? "") ?? .lastParagraph
        promptsFolderName = resolvePromptsFolder()?.url.lastPathComponent
    }

    // MARK: - Operations

    /// Writing has no picture, so the image operations are left out.
    var operations: [LLMOperation] { controller.operations.filter { !$0.usesImage } }

    var currentOperation: LLMOperation? {
        operations.first { $0.id == controller.selectedOperationID } ?? operations.first
    }

    func loadOperations() {
        controller.loadOperationsIfNeeded()
        if currentOperation?.id != controller.selectedOperationID {
            controller.selectedOperationID = currentOperation?.id
        }
    }

    /// Starts a run on `input`. Returns why it didn't, or nil when it started.
    func run(input: String) -> String? {
        guard !controller.isProcessing else { return "Assist is already running" }
        guard let op = currentOperation else { return "No text operations found" }
        let input = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return "Write something on the sheet first" }
        let settings = AppSettings.shared
        let model = settings.llmModelName.trimmingCharacters(in: .whitespaces)
        guard !model.isEmpty else { return "Pick an LLM model in Settings first" }
        controller.inputText = input
        controller.run(.init(
            systemPrompt: op.systemPrompt,
            input: input,
            model: model,
            baseURL: settings.llmEffectiveBaseURL,
            provider: settings.llmProvider,
            apiKey: settings.llmAPIKey,
            images: []))
        return nil
    }

    // MARK: - Reading the sheet

    /// What a run reads from the sheet.
    nonisolated static func input(from sheet: String, scope: InputScope) -> String {
        switch scope {
        case .wholeSheet: return sheet.trimmingCharacters(in: .whitespacesAndNewlines)
        case .lastParagraph: return lastParagraph(of: sheet)
        }
    }

    /// The text after the last blank line, trimmed.
    nonisolated static func lastParagraph(of sheet: String) -> String {
        let lines = sheet.components(separatedBy: "\n")
        var paragraph: [String] = []
        for line in lines.reversed() {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                if paragraph.isEmpty { continue } // blank lines at the very end
                break
            }
            paragraph.insert(line, at: 0)
        }
        return paragraph.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The prompt that Save and Send act on: the answer just printed, while the
    /// sheet still ends with it, otherwise the last paragraph.
    func currentPrompt(in sheet: String) -> String {
        if let lastPrinted, !lastPrinted.isEmpty,
           sheet.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix(lastPrinted) {
            return lastPrinted
        }
        return Self.lastParagraph(of: sheet)
    }

    /// What goes before an answer printed onto `sheet`, so it starts a new paragraph.
    nonisolated static func separator(before sheet: String) -> String {
        if sheet.isEmpty || sheet.hasSuffix("\n\n") { return "" }
        return sheet.hasSuffix("\n") ? "\n" : "\n\n"
    }

    // MARK: - Saving prompts

    /// A file name from the prompt's first words, with the time so two saves never collide.
    nonisolated static func fileName(for prompt: String, date: Date) -> String {
        let words = prompt.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .prefix(6)
        var stem = words.joined(separator: "-")
        if stem.count > 48 { stem = String(stem.prefix(48)) }
        while stem.hasSuffix("-") { stem.removeLast() }
        if stem.isEmpty { stem = "prompt" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "\(stem)-\(formatter.string(from: date)).txt"
    }

    /// Saves `prompt` as a .txt file in the prompts folder, asking for the folder
    /// first if none has been chosen. Returns a status line.
    func savePrompt(_ prompt: String, now: Date = Date()) -> String {
        let prompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return "Nothing to save" }
        guard let folder = resolvePromptsFolder() ?? choosePromptsFolder() else {
            return "Not saved: no prompts folder chosen"
        }
        let scoped = folder.url.startAccessingSecurityScopedResource()
        defer { if scoped { folder.url.stopAccessingSecurityScopedResource() } }
        let file = folder.url.appendingPathComponent(Self.fileName(for: prompt, date: now))
        do {
            try (prompt + "\n").write(to: file, atomically: true, encoding: .utf8)
            return "Saved \(file.lastPathComponent) in \(folder.url.lastPathComponent)"
        } catch {
            return "Save failed: \(error.localizedDescription)"
        }
    }

    /// Asks for a folder and remembers it. Returns nil if the user cancels.
    @discardableResult
    func choosePromptsFolder() -> (url: URL, bookmark: Data)? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Use This Folder"
        panel.message = "Choose where the Writing Desk saves prompts. Each one is saved as a .txt file."
        guard panel.runModal() == .OK, let url = panel.url,
              let bookmark = try? url.bookmarkData(options: .withSecurityScope,
                                                   includingResourceValuesForKeys: nil, relativeTo: nil)
        else { return nil }
        defaults.set(bookmark, forKey: Keys.promptsFolderBookmark)
        promptsFolderName = url.lastPathComponent
        return (url, bookmark)
    }

    func revealPromptsFolder() {
        guard let folder = resolvePromptsFolder() else { return }
        ImageFolderAccess.revealInFinder(folder.url, bookmark: folder.bookmark)
    }

    private func resolvePromptsFolder() -> (url: URL, bookmark: Data)? {
        guard let data = defaults.data(forKey: Keys.promptsFolderBookmark) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope,
                                 relativeTo: nil, bookmarkDataIsStale: &stale)
        else { return nil }
        if stale {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let fresh = try? url.bookmarkData(options: .withSecurityScope,
                                                 includingResourceValuesForKeys: nil, relativeTo: nil) {
                defaults.set(fresh, forKey: Keys.promptsFolderBookmark)
                return (url, fresh)
            }
        }
        return (url, data)
    }
}
