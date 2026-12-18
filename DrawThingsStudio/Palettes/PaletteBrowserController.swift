import Foundation
import Observation

/// Palette Browser state: the palettes, the filters and the selected colour.
/// Held by DashboardRootView so the filters survive leaving the section.
@MainActor
@Observable
final class PaletteBrowserController {
    let wadaPalettes: [Palette]

    /// nil = any. Otherwise 2, 3 or 4 (more for palettes you make).
    var colorCount: Int?
    /// nil = any. A swatch book 0–5: palettes with at least one colour from it.
    var book: Int?
    var searchText = ""
    var starredOnly = false

    enum SourceFilter: String, CaseIterable { case all = "All", wada = "Wada", mine = "Mine" }
    var sourceFilter: SourceFilter = .all

    /// Yours, newest first.
    private(set) var mine: [MyPalette] = []
    private let store: PaletteStore
    /// Set when palettes.json can't be read (saving is then refused, so a bad
    /// file isn't overwritten) or can't be written.
    private(set) var storeError: String?
    private var loadFailed = false

    /// Starred palette ids ("wada-12", "mine-<uuid>"), kept in UserDefaults: a set
    /// of strings needs no store of its own.
    private(set) var favorites: Set<String>
    private let defaults: UserDefaults
    static let favoritesKey = "paletteFavorites"

    struct Selection: Equatable {
        var paletteID: String
        var colorIndex: Int
    }
    var selection: Selection?

    /// An image sent here by Extract Palette elsewhere in the app.
    var pendingExtraction: PaletteExtraction?

    /// Selects a palette and clears whatever filter would hide it.
    func reveal(_ palette: Palette) {
        if !visiblePalettes.contains(where: { $0.id == palette.id }) { clearFilters() }
        selection = .init(paletteID: palette.id, colorIndex: 0)
    }

    init(wadaPalettes: [Palette] = WadaDictionary.shared.palettes, defaults: UserDefaults = .standard,
         store: PaletteStore = PaletteStore()) {
        self.wadaPalettes = wadaPalettes
        self.defaults = defaults
        self.store = store
        self.favorites = Set(defaults.stringArray(forKey: Self.favoritesKey) ?? [])
        do { mine = try store.load() } catch {
            loadFailed = true
            storeError = "Couldn't read your palettes (\(store.root.path)/palettes.json): \(error.localizedDescription). Nothing will be saved over it."
        }
    }

    // MARK: - Yours

    func myPalette(id: UUID) -> MyPalette? { mine.first { $0.id == id } }

    /// Adds or replaces one of yours. Returns false (and sets storeError) if it couldn't be saved.
    @discardableResult
    func save(_ palette: MyPalette) -> Bool {
        var next = mine
        if let i = next.firstIndex(where: { $0.id == palette.id }) { next[i] = palette } else { next.insert(palette, at: 0) }
        return commit(next)
    }

    @discardableResult
    func delete(_ id: UUID) -> Bool {
        guard commit(mine.filter { $0.id != id }) else { return false }
        let key = Palette(source: .mine(id), name: "", colors: []).id
        if favorites.remove(key) != nil { defaults.set(favorites.sorted(), forKey: Self.favoritesKey) }
        if selection?.paletteID == key { selection = nil }
        return true
    }

    private func commit(_ next: [MyPalette]) -> Bool {
        guard !loadFailed else { return false }
        do {
            try store.save(next)
            mine = next
            storeError = nil
            return true
        } catch {
            storeError = "Couldn't save your palettes: \(error.localizedDescription)"
            return false
        }
    }

    /// Counts beyond Wada's 2–4 that your palettes use, for extra count pills.
    var extraCounts: [Int] { Array(Set(mine.map(\.colors.count)).subtracting([2, 3, 4])).sorted() }

    func isStarred(_ palette: Palette) -> Bool { favorites.contains(palette.id) }

    func toggleStar(_ palette: Palette) {
        if favorites.remove(palette.id) == nil { favorites.insert(palette.id) }
        defaults.set(favorites.sorted(), forKey: Self.favoritesKey)
    }

    var allPalettes: [Palette] {
        switch sourceFilter {
        case .all: return mine.map(\.palette) + wadaPalettes
        case .wada: return wadaPalettes
        case .mine: return mine.map(\.palette)
        }
    }

    /// The grid's contents, in order: starred first, each group in its own order.
    var visiblePalettes: [Palette] {
        let matching = Self.filter(allPalettes, count: colorCount, book: book, search: searchText)
        let starred = matching.filter(isStarred)
        return starredOnly ? starred : starred + matching.filter { !isStarred($0) }
    }

    static func filter(_ palettes: [Palette], count: Int?, book: Int?, search: String) -> [Palette] {
        let words = search.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        return palettes.filter { p in
            if let count, p.colors.count != count { return false }
            if let book, !p.colors.contains(where: { $0.swatch == book }) { return false }
            if !words.isEmpty {
                // Every word must match some colour's name (or the palette's own name).
                let names = (p.colors.compactMap(\.name) + [p.name]).map { $0.lowercased() }
                guard words.allSatisfy({ w in names.contains { $0.contains(w) } }) else { return false }
            }
            return true
        }
    }

    var selectedPalette: Palette? {
        guard let s = selection else { return nil }
        return (mine.map(\.palette) + wadaPalettes).first { $0.id == s.paletteID }
    }

    var selectedColor: PaletteColor? {
        guard let s = selection, let p = selectedPalette, p.colors.indices.contains(s.colorIndex) else { return nil }
        return p.colors[s.colorIndex]
    }

    var hasFilters: Bool { colorCount != nil || book != nil || !searchText.isEmpty || starredOnly || sourceFilter != .all }

    func clearFilters() { colorCount = nil; book = nil; searchText = ""; starredOnly = false; sourceFilter = .all }
}
