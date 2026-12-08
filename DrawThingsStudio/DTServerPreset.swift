import Foundation

/// A named Draw Things server: host, port and shared secret, applied in one click.
///
/// Presets are a shortcut over the connection fields, not a second source of truth.
/// The live connection is still `dtHost`/`dtPort`/`dtSharedSecret`; the "active"
/// preset is whichever one those fields currently match, so editing a field by hand
/// simply leaves no preset active rather than drifting out of sync with a stored id.
struct DTServerPreset: Codable, Identifiable, Equatable, Hashable {
    var id: UUID
    var name: String
    var host: String
    var port: Int
    var sharedSecret: String

    init(id: UUID = UUID(), name: String, host: String, port: Int, sharedSecret: String = "") {
        self.id = id
        self.name = name
        self.host = host
        self.port = port
        self.sharedSecret = sharedSecret
    }

    /// "host:port", for menus and rows.
    var address: String { "\(host):\(port)" }
}

enum DTServerPresets {
    static let defaultsKey = "tanqueStudio.dtServerPresets"

    static func decode(_ data: Data?) -> [DTServerPreset] {
        guard let data else { return [] }
        return (try? JSONDecoder().decode([DTServerPreset].self, from: data)) ?? []
    }

    static func encode(_ presets: [DTServerPreset]) -> Data? {
        try? JSONEncoder().encode(presets)
    }

    /// The first preset the given connection fields match, if any.
    ///
    /// Hosts compare trimmed and case-insensitively (DNS names are case-insensitive);
    /// secrets compare with whitespace stripped, the same normalization the transport
    /// applies, so "8EA9 N6UM" and "8EA9N6UM" are the same server.
    static func matching(host: String, port: Int, sharedSecret: String,
                         in presets: [DTServerPreset]) -> DTServerPreset? {
        let h = normalizedHost(host)
        let s = normalizedSecret(sharedSecret)
        return presets.first {
            normalizedHost($0.host) == h && $0.port == port && normalizedSecret($0.sharedSecret) == s
        }
    }

    /// Adds a preset named `name` holding the given connection, or — when a preset
    /// of that name already exists (case-insensitive) — updates its connection in
    /// place, keeping its id and position. Returns the updated list and the preset.
    static func saving(name: String, host: String, port: Int, sharedSecret: String,
                       into presets: [DTServerPreset]) -> (presets: [DTServerPreset], saved: DTServerPreset) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        var result = presets
        if let i = result.firstIndex(where: {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
                .caseInsensitiveCompare(trimmedName) == .orderedSame
        }) {
            result[i].host = trimmedHost
            result[i].port = port
            result[i].sharedSecret = sharedSecret
            return (result, result[i])
        }
        let preset = DTServerPreset(name: trimmedName, host: trimmedHost, port: port, sharedSecret: sharedSecret)
        result.append(preset)
        return (result, preset)
    }

    static func normalizedHost(_ host: String) -> String {
        host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func normalizedSecret(_ secret: String) -> String {
        secret.filter { !$0.isWhitespace }
    }
}
