import Foundation

// MARK: - Command

/// One row in the ⌘K command bar: an action the app already has, wrapped so
/// the bar can find and run it. Built fresh from the root's state each time
/// the bar opens, so titles, checkmarks and enabled states are current.
struct StudioCommand: Identifiable {
    enum Group: String, CaseIterable {
        case recent   = "Recent"
        case image    = "Current Image"
        case assist   = "Assist"
        case generate = "Generate"
        case navigate = "Go To"
        case labs     = "Labs"
        case server   = "Draw Things Server"
        case llm      = "LLM Preset"
        case projects = "DT Projects"
        case library  = "Library"
    }

    let id: String
    let title: String
    var subtitle: String? = nil
    let group: Group
    var keywords: [String] = []
    var symbol: String = "arrow.right"
    var isEnabled = true
    var isChecked = false
    let perform: () -> Void
}

/// Where the user is when the bar opens. Decides which groups rise.
struct CommandContext: Equatable {
    var mode: DashboardMode
    var hasCanvasImage: Bool
}

struct CommandSection: Identifiable {
    let group: StudioCommand.Group
    let commands: [StudioCommand]
    var id: StudioCommand.Group { group }
}

// MARK: - Filter and ranking (pure)

enum CommandRanker {
    static let maxRecents = 5

    /// Lower-cased words. Splits on spaces and punctuation, but keeps `+` so
    /// "dt+" still finds "DT+ Bridge".
    static func words(_ text: String) -> [String] {
        text.lowercased()
            .split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "+") })
            .map(String.init)
    }

    /// How well `command` matches `query`, or nil for no match. Higher is better.
    /// Every query word must start some word of the title or keywords; failing
    /// that, the whole query as a substring is a weak match.
    static func matchScore(_ command: StudioCommand, query: String) -> Int? {
        let tokens = words(query)
        guard !tokens.isEmpty else { return 0 }
        let title = command.title.lowercased()
        let titleWords = words(command.title)
        let keywordWords = command.keywords.flatMap(words)

        var allInTitle = true
        for token in tokens {
            if titleWords.contains(where: { $0.hasPrefix(token) }) { continue }
            allInTitle = false
            if keywordWords.contains(where: { $0.hasPrefix(token) }) { continue }
            // Token found nowhere as a word start: try the plain substring.
            let needle = query.lowercased().trimmingCharacters(in: .whitespaces)
            let haystack = ([title] + command.keywords.map { $0.lowercased() }).joined(separator: " ")
            return haystack.contains(needle) ? 10 : nil
        }
        let joined = tokens.joined(separator: " ")
        if title.hasPrefix(joined) || (allInTitle && titleWords.first?.hasPrefix(tokens[0]) == true) { return 100 }
        return allInTitle ? 60 : 40
    }

    /// Groups in the order they appear for this context.
    static func groupOrder(for context: CommandContext) -> [StudioCommand.Group] {
        if context.mode == .focus && context.hasCanvasImage {
            return [.image, .assist, .generate, .navigate, .labs, .server, .llm, .projects, .library]
        }
        if context.mode == .focus {
            return [.generate, .assist, .navigate, .labs, .server, .llm, .image, .projects, .library]
        }
        return [.navigate, .server, .llm, .labs, .generate, .projects, .assist, .image, .library]
    }

    /// Bonus for groups the context puts first, so with a query they still
    /// outrank an equally good match from elsewhere.
    static func contextBoost(_ group: StudioCommand.Group, context: CommandContext) -> Int {
        let order = groupOrder(for: context)
        guard let index = order.firstIndex(of: group) else { return 0 }
        switch index {
        case 0: return 50
        case 1, 2: return 25
        default: return 0
        }
    }

    /// The bar's contents. Empty query: recently run commands first, then every
    /// group in context order. With a query: matching commands, sections ordered
    /// by their best match. Nothing matching: just `fallback(query)`, if given.
    static func rank(_ commands: [StudioCommand],
                     query: String,
                     context: CommandContext,
                     recents: [String],
                     fallback: ((String) -> StudioCommand?)? = nil) -> [CommandSection] {
        let order = groupOrder(for: context)
        let trimmed = query.trimmingCharacters(in: .whitespaces)

        if trimmed.isEmpty {
            let byID = Dictionary(commands.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let recent = recents.prefix(maxRecents).compactMap { byID[$0] }.filter(\.isEnabled)
            let recentIDs = Set(recent.map(\.id))
            var sections: [CommandSection] = []
            if !recent.isEmpty { sections.append(CommandSection(group: .recent, commands: recent)) }
            for group in order {
                let inGroup = commands.filter { $0.group == group && !recentIDs.contains($0.id) }
                if !inGroup.isEmpty { sections.append(CommandSection(group: group, commands: inGroup)) }
            }
            return sections
        }

        var scored: [(command: StudioCommand, score: Int, index: Int)] = []
        for (index, command) in commands.enumerated() {
            guard let match = matchScore(command, query: trimmed) else { continue }
            var score = match + contextBoost(command.group, context: context)
            if !command.isEnabled { score -= 30 }
            scored.append((command, score, index))
        }

        if scored.isEmpty {
            if let extra = fallback?(trimmed) {
                return [CommandSection(group: extra.group, commands: [extra])]
            }
            return []
        }

        let grouped = Dictionary(grouping: scored, by: { $0.command.group })
        let sections: [(section: CommandSection, best: Int, rank: Int)] = grouped.map { group, items in
            let sorted = items.sorted { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }
            return (CommandSection(group: group, commands: sorted.map(\.command)),
                    sorted.first?.score ?? 0,
                    order.firstIndex(of: group) ?? order.count)
        }
        return sections
            .sorted { $0.best != $1.best ? $0.best > $1.best : $0.rank < $1.rank }
            .map(\.section)
    }

    /// `recents` with `id` moved to the front, capped.
    static func recording(_ id: String, in recents: [String]) -> [String] {
        Array(([id] + recents.filter { $0 != id }).prefix(maxRecents))
    }
}
