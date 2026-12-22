//
//  ModelStore.swift
//  TanqueStudio
//
//  Opening the SwiftData store: which file, the backups, and the recovery wipe.
//

import Foundation
import SwiftData

@MainActor
enum ModelStore {

    static let schema = Schema([
        TSImage.self,
        StoryProject.self,
        StoryCharacter.self,
        StorySetting.self,
        StoryChapter.self,
        StoryScene.self,
        SceneCharacterPresence.self,
        RenderQueueAxis.self,
        RenderQueueJob.self,
        StoryPage.self,
        PagePanel.self,
        LetteringItem.self,
        LetteringTranslation.self,
    ])

    /// Where this launch should keep its store instead of the real one: a fresh
    /// temporary file when hosting unit tests, or launched with `-scratchStore YES`.
    /// Nil for a normal launch.
    static func scratchURL(environment: [String: String] = ProcessInfo.processInfo.environment,
                           defaults: UserDefaults = .standard) -> URL? {
        guard environment["XCTestConfigurationFilePath"] != nil || defaults.bool(forKey: "scratchStore") else { return nil }
        return FileManager.default.temporaryDirectory
            .appendingPathComponent("TanqueStudio-scratch-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("TanqueStudio.store")
    }

    /// Default home for backups: `Application Support/TanqueStudio/StoreBackups`.
    static var backupsFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("TanqueStudio", isDirectory: true)
            .appendingPathComponent("StoreBackups", isDirectory: true)
    }

    private static let suffixes = ["", "-shm", "-wal"]

    /// Copies the store and its WAL/SHM siblings into `<backups>/<label>-<timestamp>/`.
    /// Returns the folder, or nil if there was no store to copy.
    @discardableResult
    static func backUp(_ storeURL: URL, label: String, into backups: URL) throws -> URL? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: storeURL.path) else { return nil }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        // The suffix keeps two backups in the same second apart.
        let folder = backups.appendingPathComponent("\(label)-\(stamp)-\(UUID().uuidString.prefix(4))", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for suffix in suffixes {
            let source = URL(fileURLWithPath: storeURL.path + suffix)
            guard fm.fileExists(atPath: source.path) else { continue }
            try fm.copyItem(at: source, to: folder.appendingPathComponent(source.lastPathComponent))
        }
        print("[TanqueStudio] Store backed up to \(folder.path)")
        return folder
    }

    /// Removes a store and its WAL/SHM siblings, plus a stray `default.store`.
    static func wipe(_ storeURL: URL) {
        let fm = FileManager.default
        for base in [storeURL, storeURL.deletingLastPathComponent().appendingPathComponent("default.store")] {
            for suffix in suffixes {
                try? fm.removeItem(at: URL(fileURLWithPath: base.path + suffix))
            }
        }
    }

    /// Open the store. If that fails, copy it to `backups`, then wipe and start
    /// again. A store that can't be copied is never wiped: the error is thrown.
    static func open(_ configuration: ModelConfiguration, backups: URL,
                     onWipe: () -> Void = {}) throws -> ModelContainer {
        do {
            return try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            print("[TanqueStudio] ModelContainer failed to open, backing up and wiping store: \(error)")
            try backUp(configuration.url, label: "before-recovery-wipe", into: backups)
            wipe(configuration.url)
            onWipe()
            return try ModelContainer(for: schema, configurations: [configuration])
        }
    }
}
