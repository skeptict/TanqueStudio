import SwiftUI

@Observable
final class AppSettings {

    static let shared = AppSettings()

    // MARK: - Draw Things Connection

    var dtHost: String {
        didSet { UserDefaults.standard.set(dtHost, forKey: "tanqueStudio.dtHost") }
    }
    var dtPort: Int {
        didSet { UserDefaults.standard.set(dtPort, forKey: "tanqueStudio.dtPort") }
    }
    var dtSharedSecret: String {
        didSet { UserDefaults.standard.set(dtSharedSecret, forKey: "tanqueStudio.dtSharedSecret") }
    }

    // MARK: - Storage

    var defaultImageFolder: String {
        didSet { UserDefaults.standard.set(defaultImageFolder, forKey: "tanqueStudio.defaultImageFolder") }
    }
    var defaultImageFolderBookmark: Data? {
        didSet { UserDefaults.standard.set(defaultImageFolderBookmark, forKey: "tanqueStudio.defaultImageFolderBookmark") }
    }
    var dtConfigsBookmark: Data? {
        didSet { UserDefaults.standard.set(dtConfigsBookmark, forKey: "tanqueStudio.dtConfigsBookmark") }
    }
    var imageFolderBookmarks: [Data] {
        didSet { UserDefaults.standard.set(imageFolderBookmarks, forKey: "tanqueStudio.imageFolderBookmarks") }
    }
    /// Custom LLM Operations folder (empty = use the default in-container location).
    var llmOperationsFolder: String {
        didSet { UserDefaults.standard.set(llmOperationsFolder, forKey: "tanqueStudio.llmOperationsFolder") }
    }
    var llmOperationsFolderBookmark: Data? {
        didSet { UserDefaults.standard.set(llmOperationsFolderBookmark, forKey: "tanqueStudio.llmOperationsFolderBookmark") }
    }
    /// Bundle operation filenames already copied into the user's folder at least once.
    ///
    /// Seeding used to be all-or-nothing — the bundle was copied only when the folder
    /// was completely empty — so a built-in operation added in a later release never
    /// reached anyone who had already run the app once. Recording what has been seeded
    /// lets a new built-in arrive on upgrade while a built-in the user deliberately
    /// deleted stays deleted.
    var llmSeededOperationFiles: [String] {
        didSet { UserDefaults.standard.set(llmSeededOperationFiles, forKey: "tanqueStudio.llmSeededOperationFiles") }
    }
    /// Prompt Composer library files already seeded — same per-file record as above.
    var promptFragmentSeededFiles: [String] {
        didSet { UserDefaults.standard.set(promptFragmentSeededFiles, forKey: "tanqueStudio.promptFragmentSeededFiles") }
    }
    /// Last cast-and-staging project folder — the one holding `bible.json` + `configs.json`.
    /// Reopened on launch so the pane comes back to the project you were authoring.
    var castProjectFolder: String {
        didSet { UserDefaults.standard.set(castProjectFolder, forKey: "tanqueStudio.castProjectFolder") }
    }
    var castProjectFolderBookmark: Data? {
        didSet { UserDefaults.standard.set(castProjectFolderBookmark, forKey: "tanqueStudio.castProjectFolderBookmark") }
    }
    /// Where the last cast project was created or opened *from* — the parent, not the project.
    /// New Project… starts here, so a second project lands beside the first instead of in the
    /// home folder, which is where a save panel with no directory of its own goes.
    var castProjectParentFolder: String {
        didSet { UserDefaults.standard.set(castProjectParentFolder, forKey: "tanqueStudio.castProjectParentFolder") }
    }

    // MARK: - Host History

    var dtHostHistory: [String] {
        didSet { UserDefaults.standard.set(dtHostHistory, forKey: "tanqueStudio.dtHostHistory") }
    }

    // MARK: - Draw Things Server Presets

    var dtServerPresets: [DTServerPreset] {
        didSet { UserDefaults.standard.set(DTServerPresets.encode(dtServerPresets), forKey: DTServerPresets.defaultsKey) }
    }
    var llmHostHistory: [String] {
        didSet { UserDefaults.standard.set(llmHostHistory, forKey: "tanqueStudio.llmHostHistory") }
    }
    var yue2HostHistory: [String] {
        didSet { UserDefaults.standard.set(yue2HostHistory, forKey: "tanqueStudio.yue2HostHistory") }
    }

    // MARK: - YuE2 Studio (Score this clip)

    /// YuE2 Studio's address. Empty means `YuE2Client.defaultAddress` (this Mac).
    var yue2BaseURL: String {
        didSet { UserDefaults.standard.set(yue2BaseURL, forKey: "tanqueStudio.yue2BaseURL") }
    }
    /// The "Tanque Studio scores" project on that server, cached so it isn't looked up by
    /// name every time. Stale ids are harmless: `YuE2Client.scoresProject` falls back to the name.
    var yue2ScoresProjectID: String {
        didSet { UserDefaults.standard.set(yue2ScoresProjectID, forKey: "tanqueStudio.yue2ScoresProjectID") }
    }

    // MARK: - Onboarding

    /// True once the first-run welcome sheet has been shown and dismissed.
    /// Reopenable any time via Help → Welcome to Tanque Studio.
    var welcomeSeen: Bool {
        didSet { UserDefaults.standard.set(welcomeSeen, forKey: "tanqueStudio.welcomeSeen") }
    }

    // MARK: - Generation Behaviour

    var autoSaveGenerated: Bool {
        didSet { UserDefaults.standard.set(autoSaveGenerated, forKey: "tanqueStudio.autoSaveGenerated") }
    }
    var randomizeSeed: Bool {
        didSet { UserDefaults.standard.set(randomizeSeed, forKey: "tanqueStudio.randomizeSeed") }
    }

    // MARK: - Layout

    var leftPanelWidth: CGFloat {
        didSet { UserDefaults.standard.set(leftPanelWidth, forKey: "tanqueStudio.leftPanelWidth") }
    }
    var leftPanelCollapsed: Bool {
        didSet { UserDefaults.standard.set(leftPanelCollapsed, forKey: "tanqueStudio.leftPanelCollapsed") }
    }
    var rightPanelWidth: CGFloat {
        didSet { UserDefaults.standard.set(rightPanelWidth, forKey: "tanqueStudio.rightPanelWidth") }
    }
    var galleryStripWidth: CGFloat {
        didSet { UserDefaults.standard.set(galleryStripWidth, forKey: "tanqueStudio.galleryStripWidth") }
    }

    // MARK: - LLM Assist

    var llmProvider: LLMProvider {
        didSet { UserDefaults.standard.set(llmProvider.rawValue, forKey: "tanqueStudio.llmProvider") }
    }
    var llmBaseURL: String {
        didSet { UserDefaults.standard.set(llmBaseURL, forKey: "tanqueStudio.llmBaseURL") }
    }
    var llmModelName: String {
        didSet { UserDefaults.standard.set(llmModelName, forKey: "tanqueStudio.llmModelName") }
    }
    var llmAPIKey: String {
        didSet { UserDefaults.standard.set(llmAPIKey, forKey: "tanqueStudio.llmAPIKey") }
    }
    /// Named LLM endpoints, switched from Assist and Compose. See `LLMPreset`.
    var llmPresets: [LLMPreset] {
        didSet { UserDefaults.standard.set(LLMPresets.encode(llmPresets), forKey: LLMPresets.defaultsKey) }
    }

    // MARK: - Story Studio

    /// Name of the saved `#config` workflow variable new Story Studio projects
    /// start from. Empty means "use the built-in Krea 2 Turbo default"
    /// (`StoryProject.builtInDefaultConfigJSON`) — the same convention as
    /// `llmOperationsFolder` above. Retires the rebuild-to-tune problem: this
    /// used to be a Swift string literal, so trying a different starting config
    /// meant a code change.
    var storyStudioDefaultConfigName: String {
        didSet { UserDefaults.standard.set(storyStudioDefaultConfigName, forKey: "tanqueStudio.storyStudioDefaultConfigName") }
    }

    // MARK: - Collection

    var selectedCollection: String? {
        didSet {
            UserDefaults.standard.set(selectedCollection, forKey: "tanqueStudio.selectedCollection")
        }
    }

    // MARK: - Appearance

    var screenTransition: ScreenTransitionStyle {
        didSet { UserDefaults.standard.set(screenTransition.rawValue, forKey: "tanqueStudio.screenTransition") }
    }

    // MARK: - Init

    private init() {
        let d = UserDefaults.standard
        welcomeSeen        = d.object(forKey: "tanqueStudio.welcomeSeen")         as? Bool ?? false
        autoSaveGenerated  = d.object(forKey: "tanqueStudio.autoSaveGenerated") as? Bool ?? true
        randomizeSeed      = d.object(forKey: "tanqueStudio.randomizeSeed")      as? Bool ?? true
        dtHost             = d.string(forKey: "tanqueStudio.dtHost")          ?? "127.0.0.1"
        dtPort             = d.integer(forKey: "tanqueStudio.dtPort").nonZero ?? 7859
        dtSharedSecret     = d.string(forKey: "tanqueStudio.dtSharedSecret")  ?? ""
        let folderPath = d.string(forKey: "tanqueStudio.defaultImageFolder") ?? ""
        var folderBookmark = d.data(forKey: "tanqueStudio.defaultImageFolderBookmark")

        // Migration: clear a stale bookmark that exists without a corresponding folder path.
        // Can happen if the user previously selected a custom folder then the path was lost.
        if folderPath.isEmpty, folderBookmark != nil {
            d.removeObject(forKey: "tanqueStudio.defaultImageFolderBookmark")
            folderBookmark = nil
        }

        defaultImageFolder         = folderPath
        defaultImageFolderBookmark = folderBookmark

        // Load the folder-bookmarks collection; migrate from the legacy single bookmark if empty.
        var folderBookmarks = (d.array(forKey: "tanqueStudio.imageFolderBookmarks") as? [Data]) ?? []
        if folderBookmarks.isEmpty, let legacy = folderBookmark {
            folderBookmarks = [legacy]
            d.set(folderBookmarks, forKey: "tanqueStudio.imageFolderBookmarks")
        }
        imageFolderBookmarks = folderBookmarks

        leftPanelWidth     = d.cgFloat(forKey: "tanqueStudio.leftPanelWidth")    ?? 260
        leftPanelCollapsed = d.object(forKey: "tanqueStudio.leftPanelCollapsed") as? Bool ?? false
        rightPanelWidth    = d.cgFloat(forKey: "tanqueStudio.rightPanelWidth")  ?? 300
        galleryStripWidth  = d.cgFloat(forKey: "tanqueStudio.galleryStripWidth") ?? 120
        llmProvider  = LLMProvider(rawValue: d.string(forKey: "tanqueStudio.llmProvider") ?? "") ?? .ollama
        llmBaseURL   = d.string(forKey: "tanqueStudio.llmBaseURL")   ?? ""
        llmModelName = d.string(forKey: "tanqueStudio.llmModelName") ?? ""
        llmAPIKey    = d.string(forKey: "tanqueStudio.llmAPIKey")    ?? ""
        llmPresets   = LLMPresets.decode(d.data(forKey: LLMPresets.defaultsKey))
        selectedCollection = d.string(forKey: "tanqueStudio.selectedCollection")
        dtConfigsBookmark  = d.data(forKey: "tanqueStudio.dtConfigsBookmark")
        llmOperationsFolder         = d.string(forKey: "tanqueStudio.llmOperationsFolder") ?? ""
        llmOperationsFolderBookmark = d.data(forKey: "tanqueStudio.llmOperationsFolderBookmark")
        llmSeededOperationFiles     = d.stringArray(forKey: "tanqueStudio.llmSeededOperationFiles") ?? []
        promptFragmentSeededFiles   = d.stringArray(forKey: "tanqueStudio.promptFragmentSeededFiles") ?? []
        castProjectFolder           = d.string(forKey: "tanqueStudio.castProjectFolder") ?? ""
        castProjectFolderBookmark   = d.data(forKey: "tanqueStudio.castProjectFolderBookmark")
        castProjectParentFolder     = d.string(forKey: "tanqueStudio.castProjectParentFolder") ?? ""
        dtHostHistory  = d.stringArray(forKey: "tanqueStudio.dtHostHistory")  ?? []
        dtServerPresets = DTServerPresets.decode(d.data(forKey: DTServerPresets.defaultsKey))
        llmHostHistory = d.stringArray(forKey: "tanqueStudio.llmHostHistory") ?? []
        yue2HostHistory     = d.stringArray(forKey: "tanqueStudio.yue2HostHistory") ?? []
        yue2BaseURL         = d.string(forKey: "tanqueStudio.yue2BaseURL") ?? ""
        yue2ScoresProjectID = d.string(forKey: "tanqueStudio.yue2ScoresProjectID") ?? ""
        storyStudioDefaultConfigName = d.string(forKey: "tanqueStudio.storyStudioDefaultConfigName") ?? ""
        screenTransition = ScreenTransitionStyle(storedRawValue: d.string(forKey: "tanqueStudio.screenTransition"))
    }
}

// MARK: - LLM Computed

extension AppSettings {
    /// Returns llmBaseURL if set by the user, else the selected provider's default URL.
    var llmEffectiveBaseURL: String {
        llmBaseURL.isEmpty ? llmProvider.defaultBaseURL : llmBaseURL
    }
}

// MARK: - Computed Paths

extension AppSettings {
    /// Resolves the active GeneratedImages folder (custom override or App Support default).
    /// Does NOT create the directory — use ImageStorageManager.generatedImagesDirectory() for that.
    var generatedImagesFolderURL: URL {
        if !defaultImageFolder.isEmpty {
            return URL(fileURLWithPath: defaultImageFolder, isDirectory: true)
        }
        let appSupport = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport
            .appendingPathComponent("TanqueStudio", isDirectory: true)
            .appendingPathComponent("GeneratedImages", isDirectory: true)
    }
}

// MARK: - Image Folder Bookmark Helpers

extension AppSettings {
    func resolveBookmarkData(_ data: Data) -> URL? {
        var isStale = false
        return try? URL(
            resolvingBookmarkData: data,
            options: .withSecurityScope,
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
    }

    /// Add a security-scoped folder bookmark to the collection if not already present.
    /// Deduplicates by resolving each stored bookmark and comparing resolved paths.
    func addImageFolderBookmark(_ data: Data) {
        var isStale = false
        guard let newURL = try? URL(
            resolvingBookmarkData: data,
            options: .withSecurityScope,
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) else { return }
        let newPath = newURL.path
        for existing in imageFolderBookmarks {
            if let existingURL = try? URL(
                resolvingBookmarkData: existing,
                options: .withSecurityScope,
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ), existingURL.path == newPath {
                return
            }
        }
        imageFolderBookmarks.append(data)
    }
}

// MARK: - Host History Helpers

extension AppSettings {
    func addDTHost(_ host: String) {
        let h = host.trimmingCharacters(in: .whitespaces)
        guard !h.isEmpty else { return }
        dtHostHistory.removeAll { $0 == h }
        dtHostHistory.insert(h, at: 0)
        if dtHostHistory.count > 10 { dtHostHistory = Array(dtHostHistory.prefix(10)) }
    }

    func addLLMHost(_ host: String) {
        let h = host.trimmingCharacters(in: .whitespaces)
        guard !h.isEmpty else { return }
        llmHostHistory.removeAll { $0 == h }
        llmHostHistory.insert(h, at: 0)
        if llmHostHistory.count > 10 { llmHostHistory = Array(llmHostHistory.prefix(10)) }
    }

    func addYuE2Host(_ host: String) {
        let h = host.trimmingCharacters(in: .whitespaces)
        guard !h.isEmpty else { return }
        yue2HostHistory.removeAll { $0 == h }
        yue2HostHistory.insert(h, at: 0)
        if yue2HostHistory.count > 10 { yue2HostHistory = Array(yue2HostHistory.prefix(10)) }
    }
}

// MARK: - Server Presets

extension AppSettings {
    /// The preset the live connection fields match, or nil for a hand-entered server.
    var activeDTServerPreset: DTServerPreset? {
        DTServerPresets.matching(host: dtHost, port: dtPort, sharedSecret: dtSharedSecret, in: dtServerPresets)
    }

    /// Points the app at `preset` and tells views to reload the server's inventory.
    func applyDTServerPreset(_ preset: DTServerPreset) {
        dtHost = preset.host
        dtPort = preset.port
        dtSharedSecret = preset.sharedSecret
        addDTHost(preset.host)
        NotificationCenter.default.post(name: .tanqueDTServerChanged, object: nil)
    }

    /// Saves the current connection fields under `name` (updating a same-named preset).
    @discardableResult
    func saveCurrentDTConnectionAsPreset(named name: String) -> DTServerPreset? {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !dtHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let result = DTServerPresets.saving(name: name, host: dtHost, port: dtPort,
                                            sharedSecret: dtSharedSecret, into: dtServerPresets)
        dtServerPresets = result.presets
        return result.saved
    }
}

// MARK: - LLM Presets

extension AppSettings {
    /// The preset whose endpoint the live LLM settings match, or nil for a hand-entered one.
    var activeLLMPreset: LLMPreset? {
        LLMPresets.matching(provider: llmProvider, baseURL: llmBaseURL, apiKey: llmAPIKey, in: llmPresets)
    }

    /// Points LLM Assist at `preset` (and its model, when it names one), then tells the
    /// model pickers to reload from the new endpoint.
    func applyLLMPreset(_ preset: LLMPreset) {
        llmProvider = preset.provider
        llmBaseURL = preset.baseURL
        llmAPIKey = preset.apiKey
        if !preset.modelName.isEmpty { llmModelName = preset.modelName }
        if !preset.baseURL.isEmpty { addLLMHost(preset.baseURL) }
        NotificationCenter.default.post(name: .tanqueLLMServerChanged, object: nil)
    }

    /// Saves the current LLM settings, model included, under `name` (updating a same-named preset).
    @discardableResult
    func saveCurrentLLMSettingsAsPreset(named name: String) -> LLMPreset? {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let result = LLMPresets.saving(name: name, provider: llmProvider, baseURL: llmBaseURL,
                                       apiKey: llmAPIKey, modelName: llmModelName, into: llmPresets)
        llmPresets = result.presets
        return result.saved
    }
}

// MARK: - Factory

extension AppSettings {
    /// dtSharedSecret normalized for transport: all whitespace stripped, nil when unset/empty.
    /// DT displays the secret grouped with spaces ("8EA9 N6UM WYFM") but expects it without —
    /// normalize here so a verbatim paste authenticates regardless of spacing.
    var dtSharedSecretOrNil: String? {
        let stripped = dtSharedSecret.filter { !$0.isWhitespace }
        return stripped.isEmpty ? nil : stripped
    }

    func createDrawThingsClient() -> any DrawThingsProvider {
        return DrawThingsGRPCClient(
            host: dtHost,
            port: dtPort,
            sharedSecret: dtSharedSecretOrNil
        )
    }
}

// MARK: - Helpers

private extension Int {
    var nonZero: Int? { self == 0 ? nil : self }
}

private extension UserDefaults {
    func cgFloat(forKey key: String) -> CGFloat? {
        guard object(forKey: key) != nil else { return nil }
        return CGFloat(double(forKey: key))
    }
}
