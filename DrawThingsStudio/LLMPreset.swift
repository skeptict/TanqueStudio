import Foundation

/// A named LLM Assist endpoint: provider, base URL, API key and the model to use there.
///
/// Like `DTServerPreset`, a shortcut over the live settings (`llmProvider`, `llmBaseURL`,
/// `llmAPIKey`, `llmModelName`), not a second source of truth. The "active" preset is the one
/// whose **endpoint** — provider, effective URL and key — the live settings match. The model
/// is deliberately left out of that match: picking another model on the same server is still
/// that server, so the preset stays checked. Applying a preset does set its model.
struct LLMPreset: Codable, Identifiable, Equatable, Hashable {
    var id: UUID
    var name: String
    var provider: LLMProvider
    /// As entered; empty means the provider's default URL.
    var baseURL: String
    var apiKey: String
    /// Empty means "keep whatever model is selected".
    var modelName: String

    init(id: UUID = UUID(), name: String, provider: LLMProvider, baseURL: String = "",
         apiKey: String = "", modelName: String = "") {
        self.id = id
        self.name = name
        self.provider = provider
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.modelName = modelName
    }

    /// The URL requests go to: `baseURL`, or the provider default when it's empty.
    var effectiveBaseURL: String {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? provider.defaultBaseURL : trimmed
    }

    /// "Provider · host:port", for rows and menus. The scheme is dropped: it's nearly
    /// always http, and the host is what tells two presets apart.
    var summary: String {
        var url = effectiveBaseURL
        for scheme in ["http://", "https://"] where url.lowercased().hasPrefix(scheme) {
            url.removeFirst(scheme.count)
        }
        return "\(provider.displayName) · \(url)"
    }
}

enum LLMPresets {
    static let defaultsKey = "tanqueStudio.llmPresets"

    static func decode(_ data: Data?) -> [LLMPreset] {
        guard let data else { return [] }
        return (try? JSONDecoder().decode([LLMPreset].self, from: data)) ?? []
    }

    static func encode(_ presets: [LLMPreset]) -> Data? {
        try? JSONEncoder().encode(presets)
    }

    /// The first preset whose endpoint the given settings match, if any.
    ///
    /// URLs compare by their effective value (blank = provider default), trimmed,
    /// case-insensitively and without a trailing slash, so `http://Host:8000/` and
    /// `http://host:8000` are the same server. Keys compare trimmed.
    static func matching(provider: LLMProvider, baseURL: String, apiKey: String,
                         in presets: [LLMPreset]) -> LLMPreset? {
        let url = normalizedURL(effective(baseURL, provider))
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return presets.first {
            $0.provider == provider
                && normalizedURL($0.effectiveBaseURL) == url
                && $0.apiKey.trimmingCharacters(in: .whitespacesAndNewlines) == key
        }
    }

    /// Adds a preset named `name` holding the given settings, or — when a preset of that
    /// name already exists (case-insensitive) — updates it in place, keeping its id and
    /// position. Returns the updated list and the preset.
    static func saving(name: String, provider: LLMProvider, baseURL: String, apiKey: String,
                       modelName: String, into presets: [LLMPreset]) -> (presets: [LLMPreset], saved: LLMPreset) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        var result = presets
        if let i = result.firstIndex(where: {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
                .caseInsensitiveCompare(trimmedName) == .orderedSame
        }) {
            result[i].provider = provider
            result[i].baseURL = url
            result[i].apiKey = key
            result[i].modelName = model
            return (result, result[i])
        }
        let preset = LLMPreset(name: trimmedName, provider: provider, baseURL: url,
                               apiKey: key, modelName: model)
        result.append(preset)
        return (result, preset)
    }

    static func effective(_ baseURL: String, _ provider: LLMProvider) -> String {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? provider.defaultBaseURL : trimmed
    }

    static func normalizedURL(_ url: String) -> String {
        var u = url.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while u.hasSuffix("/") { u.removeLast() }
        return u
    }
}
