//
//  DrawThingsPresets.swift
//  Tanque Studio
//
//  Draw Things' own preset list, kept current.
//
//  Draw Things downloads this list from its own site at launch
//  (draw-things-community, Libraries/ConfigurationZoo/Sources/ConfigurationZoo.swift),
//  so a model added there shows up in Draw Things without an app update. Tanque reads the
//  same file at most once a day. The copy in the app bundle covers a first launch and
//  working offline.
//
//  Both the preset menus and the recipe drawer's "recommended" values read from here.
//

import Foundation
import Observation
import OSLog

@MainActor
@Observable
final class DrawThingsPresets {

    static let sourceURL = URL(string: "https://models.drawthings.ai/configs.json")!
    static let refreshInterval: TimeInterval = 24 * 60 * 60
    /// After a failed download, how long before trying again.
    static let retryInterval: TimeInterval = 60 * 60
    /// Fewer usable presets than this and the download is taken for a broken file.
    static let minimumPlausibleCount = 10

    /// Unit tests are hosted by the app: they get the bundled list, with no download and
    /// no cache file.
    static let shared: DrawThingsPresets = {
        let testing = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        return DrawThingsPresets(
            fetcher: testing ? nil : URLSession.shared,
            cacheURL: testing ? nil : StoryFlowStorage.shared.appSupportFolder
                .appendingPathComponent("draw_things_presets.json"))
    }()

    /// The presets, whole, as Draw Things wrote them.
    private(set) var configs: [DTRawConfig] = []
    /// The same list, as the recipe baseline matches it.
    private(set) var recipePresets: [RecipePreset] = []
    /// When the list was last downloaded. Nil while the bundled copy is in use.
    private(set) var lastRefresh: Date?

    @ObservationIgnored private let fetcher: CloudCatalogFetching?
    @ObservationIgnored private let cacheURL: URL?
    @ObservationIgnored private var lastAttempt: Date?
    @ObservationIgnored private var isRefreshing = false
    @ObservationIgnored private let logger = Logger(subsystem: "com.tanquestudio", category: "presets")

    init(fetcher: CloudCatalogFetching?, cacheURL: URL?) {
        self.fetcher = fetcher
        self.cacheURL = cacheURL
        if let cacheURL, let data = try? Data(contentsOf: cacheURL), adopt(data) {
            lastRefresh = (try? FileManager.default.attributesOfItem(atPath: cacheURL.path))?[.modificationDate] as? Date
        } else if let url = Bundle.main.url(forResource: "community_models_configs", withExtension: "json"),
                  let data = try? Data(contentsOf: url) {
            adopt(data)
        }
    }

    /// Downloads the list if the one in use is more than a day old. On any failure the
    /// current list stays; nothing is shown, since the presets still work.
    func refreshIfNeeded(now: Date = Date()) async {
        guard let fetcher, !isRefreshing else { return }
        if let lastRefresh, now.timeIntervalSince(lastRefresh) < Self.refreshInterval { return }
        if let lastAttempt, now.timeIntervalSince(lastAttempt) < Self.retryInterval { return }
        lastAttempt = now
        isRefreshing = true
        defer { isRefreshing = false }

        var request = URLRequest(url: Self.sourceURL, cachePolicy: .reloadIgnoringLocalCacheData)
        request.timeoutInterval = 20
        do {
            let (data, response) = try await fetcher.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200, adopt(data) else {
                logger.error("Draw Things' preset list came back unusable; keeping the current one")
                return
            }
            lastRefresh = now
            if let cacheURL {
                try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(),
                                                         withIntermediateDirectories: true)
                try data.write(to: cacheURL, options: .atomic)
            }
        } catch {
            logger.error("Preset refresh failed: \(error.localizedDescription)")
        }
    }

    /// Switches to the list in `data`, unless it doesn't look like one.
    @discardableResult
    private func adopt(_ data: Data) -> Bool {
        let presets = RecipeBaselineResolver.presets(fromCustomConfigsJSON: data, origin: .drawThings)
        guard presets.filter({ !($0.model ?? "").isEmpty }).count >= Self.minimumPlausibleCount else { return false }
        configs = DTConfigImporter.rawConfigs(fromJSONData: data)
        recipePresets = presets
        return true
    }
}
