import Combine
import Sparkle
import SwiftUI

/// The app's one Sparkle updater, shared by the menu command and both Settings hosts
/// (the Settings scene and the Dashboard's Settings screen).
///
/// The toggles read and write Sparkle's own properties, which Sparkle persists under its
/// own `SU…` defaults keys — there are no Tanque Studio keys for this.
///
/// `SUEnableAutomaticChecks` is deliberately absent from Info.plist, so Sparkle asks the
/// user for permission (on the second launch) instead of checking silently.
@MainActor
final class AppUpdater: ObservableObject {
    static let shared = AppUpdater()

    private let controller: SPUStandardUpdaterController
    private var cancellables: Set<AnyCancellable> = []

    @Published private(set) var canCheckForUpdates = false
    @Published private(set) var lastUpdateCheckDate: Date?

    @Published var automaticallyChecksForUpdates: Bool {
        didSet {
            guard updater.automaticallyChecksForUpdates != automaticallyChecksForUpdates else { return }
            updater.automaticallyChecksForUpdates = automaticallyChecksForUpdates
        }
    }

    @Published var automaticallyDownloadsUpdates: Bool {
        didSet {
            guard updater.automaticallyDownloadsUpdates != automaticallyDownloadsUpdates else { return }
            updater.automaticallyDownloadsUpdates = automaticallyDownloadsUpdates
        }
    }

    private var updater: SPUUpdater { controller.updater }

    private init() {
        controller = SPUStandardUpdaterController(
            startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
        let updater = controller.updater
        automaticallyChecksForUpdates = updater.automaticallyChecksForUpdates
        automaticallyDownloadsUpdates = updater.automaticallyDownloadsUpdates

        updater.publisher(for: \.canCheckForUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.canCheckForUpdates = $0 }
            .store(in: &cancellables)
        updater.publisher(for: \.lastUpdateCheckDate)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.lastUpdateCheckDate = $0 }
            .store(in: &cancellables)
        // Sparkle's permission prompt flips this from outside the toggle.
        updater.publisher(for: \.automaticallyChecksForUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in
                guard let self, self.automaticallyChecksForUpdates != value else { return }
                self.automaticallyChecksForUpdates = value
            }
            .store(in: &cancellables)
        updater.publisher(for: \.automaticallyDownloadsUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in
                guard let self, self.automaticallyDownloadsUpdates != value else { return }
                self.automaticallyDownloadsUpdates = value
            }
            .store(in: &cancellables)

        // A hosted unit-test run launches the app; it must not check a live feed or
        // put Sparkle's permission sheet in front of the tests.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            controller.startUpdater()
        }
    }

    func checkForUpdates() {
        controller.checkForUpdates(nil)
    }
}

/// App menu → "Check for Updates…", directly under About.
struct CheckForUpdatesCommand: View {
    @ObservedObject var updater: AppUpdater

    var body: some View {
        Button("Check for Updates\u{2026}") { updater.checkForUpdates() }
            .disabled(!updater.canCheckForUpdates)
    }
}
