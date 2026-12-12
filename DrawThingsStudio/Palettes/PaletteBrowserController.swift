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

    init(wadaPalettes: [Palette] = WadaDictionary.shared.palettes, defaults: UserDefaults = .standard) {
        self.wadaPalettes = wadaPalettes
        self.defaults = defaults
        self.favorites = Set(defaults.stringArray(forKey: Self.favoritesKey) ?? [])
    }

    func isStarred(_ palette: Palette) -> Bool { favorites.contains(palette.id) }

    func toggleStar(_ palette: Palette) {
        if favorites.remove(palette.id) == nil { favorites.insert(palette.id) }
        defaults.set(favorites.sorted(), forKey: Self.favoritesKey)
    }

    var allPalettes: [Palette] { wadaPalettes }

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
        return allPalettes.first { $0.id == s.paletteID }
    }

    var selectedColor: PaletteColor? {
        guard let s = selection, let p = selectedPalette, p.colors.indices.contains(s.colorIndex) else { return nil }
        return p.colors[s.colorIndex]
    }

    var hasFilters: Bool { colorCount != nil || book != nil || !searchText.isEmpty || starredOnly }

    func clearFilters() { colorCount = nil; book = nil; searchText = ""; starredOnly = false }
}
