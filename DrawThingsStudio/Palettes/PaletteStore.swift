import Foundation

/// A palette you made or extracted, as saved in palettes.json.
struct MyPalette: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var colors: [PaletteColor]
    var created: Date

    init(id: UUID = UUID(), name: String, colors: [PaletteColor], created: Date = Date()) {
        self.id = id; self.name = name; self.colors = colors; self.created = created
    }

    var palette: Palette { Palette(source: .mine(id), name: name, colors: colors) }

    static let colorRange = 2...6
}

/// Your palettes, in Application Support/TanqueStudio/Palettes/palettes.json,
/// beside the Style Browser's own folder. A JSON file, so no database schema.
struct PaletteStore {
    let root: URL

    static var defaultRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("TanqueStudio", isDirectory: true)
            .appendingPathComponent("Palettes", isDirectory: true)
    }

    init(root: URL = PaletteStore.defaultRoot) { self.root = root }

    private var fileURL: URL { root.appendingPathComponent("palettes.json") }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    /// Newest first. A missing file is no palettes; an unreadable one throws, so
    /// the caller can say so rather than save over it.
    func load() throws -> [MyPalette] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        let saved = try Self.decoder.decode([MyPalette].self, from: Data(contentsOf: fileURL))
        return saved.sorted { $0.created > $1.created }
    }

    func save(_ palettes: [MyPalette]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Self.encoder.encode(palettes).write(to: fileURL, options: .atomic)
    }
}
