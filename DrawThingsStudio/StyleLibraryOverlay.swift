//
//  StyleLibraryOverlay.swift
//  TanqueStudio
//
//  Your changes to the Style Browser's library, kept apart from it. The bundled
//  clio-styles.json is never written; the library you see is that file with this
//  overlay applied. Stored as StyleBrowser/user-styles.json.
//

import Foundation

/// A bundled style's replacement text. Kept whole rather than per field, so
/// "Revert to original" is just removing it.
struct StyleEdit: Codable, Equatable {
    var name: String
    var prompt: String
    var section: String
}

struct StyleLibraryOverlay: Codable, Equatable {
    /// Bumped only for a change old builds can't read. New optional fields don't need it.
    var version = 1
    /// Styles you added, in the order you added them.
    var added: [StyleEntry] = []
    /// Bundled styles you edited, by key.
    var edits: [String: StyleEdit] = [:]
    /// Bundled styles you removed, by key. They're hidden, not deleted.
    var hidden: [String] = []
    /// Reserved for your own categories (not built yet). Present so adding them later
    /// needs no migration; nil and empty mean the same thing.
    var categories: [String]?

    static let empty = StyleLibraryOverlay()

    var isEmpty: Bool { added.isEmpty && edits.isEmpty && hidden.isEmpty && (categories ?? []).isEmpty }

    init() {}

    /// Every field is optional on disk, so a file from an older or newer build loads.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        added = try c.decodeIfPresent([StyleEntry].self, forKey: .added) ?? []
        edits = try c.decodeIfPresent([String: StyleEdit].self, forKey: .edits) ?? [:]
        hidden = try c.decodeIfPresent([String].self, forKey: .hidden) ?? []
        categories = try c.decodeIfPresent([String].self, forKey: .categories)
    }
}

/// Where a style in the merged library came from.
enum StyleOrigin: Equatable {
    case bundled, edited, added
}

extension StyleLibrary {

    /// The bundled library with your edits applied, in bundled order — hidden
    /// styles included. Your own styles aren't in it.
    static func editedBundled(_ bundled: [StyleEntry], overlay: StyleLibraryOverlay) -> [StyleEntry] {
        bundled.map { style in
            guard let edit = overlay.edits[style.key] else { return style }
            return StyleEntry(name: edit.name, prompt: edit.prompt, section: edit.section, key: style.key)
        }
    }

    /// The library you browse: bundled styles (edited, hidden ones left out), then
    /// your own, grouped by category in the bundled order. Within a category,
    /// bundled styles keep their order and yours follow them.
    static func merged(_ bundled: [StyleEntry], overlay: StyleLibraryOverlay) -> [StyleEntry] {
        let hidden = Set(overlay.hidden)
        let visible = editedBundled(bundled, overlay: overlay).filter { !hidden.contains($0.key) } + overlay.added
        let order = sections(of: bundled) + sections(of: visible)
        var rank: [String: Int] = [:]
        for (index, name) in order.enumerated() where rank[name] == nil { rank[name] = index }
        // Swift's sort isn't stable, so sort the indices and break ties on them.
        return visible.indices
            .sorted { (rank[visible[$0].section]!, $0) < (rank[visible[$1].section]!, $1) }
            .map { visible[$0] }
    }

    static func origin(of key: String, in overlay: StyleLibraryOverlay) -> StyleOrigin {
        if overlay.added.contains(where: { $0.key == key }) { return .added }
        return overlay.edits[key] == nil ? .bundled : .edited
    }

    /// Names are compared trimmed and case-insensitively.
    static func normalizedName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
