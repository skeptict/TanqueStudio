//
//  DTPlusCatalog.swift
//  TanqueStudio
//
//  What Draw Things' cloud (DT+) can serve, from the cloud server itself.
//

import Foundation
import Observation
import OSLog

/// The files DT+ has, asked for at most once a day.
///
/// The source is the cloud server's own answer to `Echo`, the same call Tanque Studio makes
/// to your Draw Things, and the list Draw Things' MediaGenerationKit checks before a cloud
/// render. Only the generic client name goes out: no account, no shared secret, no config.
/// The published lists (`models.json`, dt-models) are not a substitute: on 2026-12-22 they
/// named about 70 models the cloud didn't have.
///
/// ⚠️ **Being on this list does not mean a render will use it.** That needs Bridge Mode on in
/// Draw Things, which nothing on the wire reports. So everything built on this says "if
/// Bridge Mode is on", and never that a model will work.
@Observable
final class DTPlusCatalog {

    static let host = "compute.drawthings.ai"
    static let port = 443
    static let refreshInterval: TimeInterval = 24 * 60 * 60
    static let retryInterval: TimeInterval = 60 * 60
    /// Fewer files than this and the answer is taken for a broken one (it lists ~1,400).
    static let minimumPlausibleCount = 100

    /// Unit tests are hosted by the app: they get an empty list, with no request and no file.
    static let shared: DTPlusCatalog = {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else {
            return DTPlusCatalog(fetch: nil, cacheURL: nil)
        }
        return DTPlusCatalog(
            fetch: { try await DrawThingsGRPCClient(host: host, port: port, sharedSecret: nil).fetchFileList() },
            cacheURL: StoryFlowStorage.shared.appSupportFolder.appendingPathComponent("dt_plus_files.json"))
    }()

    /// Empty means "couldn't be checked", never "DT+ has nothing".
    private(set) var files: Set<String> = []
    private(set) var lastRefresh: Date?

    @ObservationIgnored private let fetch: (() async throws -> [String])?
    @ObservationIgnored private let cacheURL: URL?
    @ObservationIgnored private var lastAttempt: Date?
    @ObservationIgnored private var isRefreshing = false
    @ObservationIgnored private let logger = Logger(subsystem: "com.tanquestudio", category: "dtplus")

    init(fetch: (() async throws -> [String])?, cacheURL: URL?) {
        self.fetch = fetch
        self.cacheURL = cacheURL
        if let cacheURL, let data = try? Data(contentsOf: cacheURL),
           let list = try? JSONDecoder().decode([String].self, from: data), adopt(list) {
            lastRefresh = (try? FileManager.default.attributesOfItem(atPath: cacheURL.path))?[.modificationDate] as? Date
        }
    }

    /// On any failure the last list stays; with none, the app says what it said before DT+
    /// could be checked.
    func refreshIfNeeded(now: Date = Date()) async {
        guard let fetch, !isRefreshing else { return }
        if let lastRefresh, now.timeIntervalSince(lastRefresh) < Self.refreshInterval { return }
        if let lastAttempt, now.timeIntervalSince(lastAttempt) < Self.retryInterval { return }
        lastAttempt = now
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let list = try await fetch()
            guard adopt(list) else {
                logger.error("DT+ answered with \(list.count) files; keeping the last list")
                return
            }
            lastRefresh = now
            if let cacheURL {
                try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(),
                                                         withIntermediateDirectories: true)
                try JSONEncoder().encode(list.sorted()).write(to: cacheURL, options: .atomic)
            }
        } catch {
            logger.error("DT+ list refresh failed: \(error.localizedDescription)")
        }
    }

    private func adopt(_ list: [String]) -> Bool {
        guard list.count >= Self.minimumPlausibleCount else { return false }
        files = Set(list)
        return true
    }
}
