import SwiftUI
import SwiftData
import TipKit

// MARK: - UserDefaults key for backup restore signal
// Written by TanqueStudioApp on schema wipe/recovery. Not currently read
// anywhere in the app (pre-existing — was already unread before ContentView
// was removed, despite an earlier comment here claiming otherwise).
let needsBackupRestoreKey = "tanqueStudio.needsBackupRestore"

// MARK: - Migration helpers

/// Migrates legacy `dts.*` UserDefaults keys to `tanqueStudio.*` on first launch after rename.
/// Gates on `tanqueStudio.migrationV1.complete` so it runs exactly once.
private func migrateUserDefaultsKeys() {
    let completedKey = "tanqueStudio.migrationV1.complete"
    let defaults = UserDefaults.standard
    guard !defaults.bool(forKey: completedKey) else { return }

    let keyMigrations: [(old: String, new: String)] = [
        ("dts.needsBackupRestore", "tanqueStudio.needsBackupRestore"),
        ("dts.schemaVersion",      "tanqueStudio.schemaVersion"),
    ]
    for (old, new) in keyMigrations {
        if let value = defaults.object(forKey: old) {
            defaults.set(value, forKey: new)
        }
    }
    defaults.set(true, forKey: completedKey)
}

/// Copies the Application Support subdirectory from `DrawThingsStudio/` to `TanqueStudio/`
/// on first launch after rename. Old directory is preserved for safe rollback.
/// Must run before any code reads from the TanqueStudio/ path.
private func migrateAppSupportDirectoryIfNeeded() {
    let completedKey = "tanqueStudio.appSupportMigrationV1.complete"
    let defaults = UserDefaults.standard
    guard !defaults.bool(forKey: completedKey) else { return }
    defer { defaults.set(true, forKey: completedKey) }

    let fm = FileManager.default
    guard let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }

    let oldDir = appSupport.appendingPathComponent("DrawThingsStudio", isDirectory: true)
    let newDir = appSupport.appendingPathComponent("TanqueStudio", isDirectory: true)

    guard fm.fileExists(atPath: oldDir.path), !fm.fileExists(atPath: newDir.path) else { return }
    try? fm.copyItem(at: oldDir, to: newDir)
}

// MARK: - App

@main
struct TanqueStudioApp: App {
    var sharedModelContainer: ModelContainer = {
        // Unit tests launch the app as their host. They, and `-scratchStore YES`
        // launches, get a throwaway store and leave the real one alone.
        if let url = ModelStore.scratchURL() {
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                return try ModelContainer(for: ModelStore.schema,
                                          configurations: [ModelConfiguration("TanqueStudio", schema: ModelStore.schema, url: url)])
            } catch {
                fatalError("Could not create the scratch store: \(error)")
            }
        }

        migrateUserDefaultsKeys()
        migrateAppSupportDirectoryIfNeeded()

        // Schema versioning:
        // currentSchemaVersion — bump on every schema change
        // lastDestructiveVersion — bump only when a store wipe is required
        let currentSchemaVersion = 5
        let lastDestructiveVersion = 1
        let schemaVersionKey = "tanqueStudio.schemaVersion"

        let modelConfiguration = ModelConfiguration(
            "TanqueStudio", schema: ModelStore.schema, isStoredInMemoryOnly: false)

        let storedVersion = UserDefaults.standard.integer(forKey: schemaVersionKey)
        if storedVersion > 0 && storedVersion < currentSchemaVersion {
            do {
                try ModelStore.backUp(modelConfiguration.url, label: "before-schema-v\(currentSchemaVersion)",
                                      into: ModelStore.backupsFolder)
            } catch {
                print("[TanqueStudio] Store backup failed: \(error)")
            }
        }
        if storedVersion < lastDestructiveVersion {
            ModelStore.wipe(modelConfiguration.url)
            UserDefaults.standard.set(true, forKey: needsBackupRestoreKey)
        }
        if storedVersion < currentSchemaVersion {
            UserDefaults.standard.set(currentSchemaVersion, forKey: schemaVersionKey)
        }

        do {
            return try ModelStore.open(modelConfiguration, backups: ModelStore.backupsFolder) {
                UserDefaults.standard.set(true, forKey: needsBackupRestoreKey)
            }
        } catch {
            fatalError("Could not open or recover the store at \(modelConfiguration.url.path): \(error)")
        }
    }()

    init() {
        try? Tips.configure()

        // Tooltips appear after half a second instead of macOS's default of
        // about a second, so a cut-off model or LoRA name shows quickly. This
        // is a registered default, not a stored setting: nothing is written to
        // the user's preferences, and their own `NSInitialToolTipDelay` wins.
        UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 500])

        // Built-in `#config` presets, at launch rather than when the StoryFlow
        // pane first loads. They are read by every Labs surface with a "Use a
        // recipe…" menu — Story Studio, Cast & Staging, Render Queue —
        // and those read `StoryFlowStorage.shared` directly, so hanging the
        // migration off StoryFlowViewModel.loadAll() left anyone who opened
        // Render Queue first looking at the previous version's presets.
        // Both calls are idempotent and version-guarded.
        StoryFlowStorage.shared.migrateBuiltInsIfNeeded()
        StoryFlowStorage.shared.seedBuiltInsIfNeeded()

        // Starts Sparkle's scheduler at launch rather than on first use of the menu.
        _ = AppUpdater.shared
    }

    var body: some Scene {
        WindowGroup {
            DashboardRootView()
                .ignoresSafeArea()
                // At launch, and on coming back to an app left open for days. The list
                // itself limits this to one download a day, and so does DT+'s.
                .task {
                    async let presets: Void = DrawThingsPresets.shared.refreshIfNeeded()
                    async let dtPlus: Void = DTPlusCatalog.shared.refreshIfNeeded()
                    _ = await (presets, dtPlus)
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    Task { await DrawThingsPresets.shared.refreshIfNeeded() }
                    Task { await DTPlusCatalog.shared.refreshIfNeeded() }
                }
        }
        .modelContainer(sharedModelContainer)
        .windowStyle(.hiddenTitleBar)
        // Without this the window cannot be made smaller than the content's
        // *ideal* height, which is what `.automatic` resizability enforces. The
        // Focus Room's right column is a long stack of sections, so that ideal
        // ran past the screen: measured at 1075 points tall on a 982-point
        // display, where dragging the bottom edge up simply snapped back and the
        // window sat partly below the screen with no way to recover it.
        //
        // `.contentMinSize` honours the content's *minimum* instead. The panels
        // are already inside ScrollViews, so a shorter window scrolls rather than
        // clipping — the tall ideal was never a real constraint.
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .appInfo) {
                CheckForUpdatesCommand(updater: AppUpdater.shared)
                AcknowledgementsCommand()
            }
            CommandGroup(replacing: .help) {
                HelpMenuCommands()
            }
        }

        #if os(macOS)
        Window("Tanque Studio Help", id: tanqueHelpWindowID) {
            HelpWindowView()
        }
        .defaultSize(width: 780, height: 560)

        Window("Acknowledgements", id: tanqueAcknowledgementsWindowID) {
            AcknowledgementsView(showsDoneButton: false)
        }
        .defaultSize(width: 680, height: 600)

        Settings {
            SettingsView()
        }
        #endif
    }
}

// MARK: - Help menu

/// Replaces the default Help menu: reopen the welcome flow + the Help window.
/// Split into its own view so `openWindow` resolves from the command environment.
private struct HelpMenuCommands: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Welcome to Tanque Studio") {
            NotificationCenter.default.post(name: .tanqueShowWelcome, object: nil)
        }
        Button("Tanque Studio Help") {
            openWindow(id: tanqueHelpWindowID)
        }
        .keyboardShortcut("?", modifiers: .command)
    }
}
