import Foundation
import SwiftData

/// Where the app keeps its files (Application Support). Debug builds started with the environment variable
/// `PORRIDGE_TEST_DATA=<folder>` keep everything there instead (store, recordings, files, chat index) and never sync,
/// so a test run never touches the real notes.
enum DataLocation {
    static let testFolder: URL? = {
        #if DEBUG
        guard let path = ProcessInfo.processInfo.environment["PORRIDGE_TEST_DATA"], !path.isEmpty else { return nil }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
        #else
        return nil
        #endif
    }()

    static var applicationSupport: URL {
        testFolder ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    /// Where error logs go (the models' failures): the test folder in a test run, else the user's Caches.
    static var logFolder: URL? {
        testFolder ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
    }

    /// A test run never touches the owner's models: its summary models live in the test folder (none at first),
    /// Parakeet and speaker detection count as missing (their package may delete or fetch files when it loads them),
    /// nothing is downloaded or deleted, and no language pack or embedding assets are asked of the system; an Apple
    /// Speech language pack that is installed already is used. What is missing stays missing (`TestRunRefusal`).
    static var keepsOffModels: Bool { testFolder != nil }
}

/// What a test run (`PORRIDGE_TEST_DATA`) refuses to do: fetch or delete a model.
struct TestRunRefusal: LocalizedError {
    var errorDescription: String? { "Test data run: no model is downloaded, loaded from the owner's folders or deleted." }
}

enum AppContainer {
    /// Set when the notes could not be opened and the app runs on an empty store in memory (see `make`).
    nonisolated(unsafe) private(set) static var storeError: String?
    /// Set when iCloud sync is on but the store could not be set up with CloudKit and was opened on this device only
    /// (see `make`): nothing syncs in this run, and the settings say so.
    nonisolated(unsafe) private(set) static var syncFallback: String?
    /// The store of this run does not sync, whatever was chosen: the fallback, the empty store of a failed launch,
    /// the store in memory of UI tests (`SyncSettings.active` is off then).
    nonisolated(unsafe) private(set) static var isLocalOnly = false

    /// For the settings of both apps: why iCloud sync is on but nothing syncs in this run; nil when it does.
    static var syncProblem: String? {
        guard SyncSettings.startedSyncing, let syncFallback else { return nil }
        return String(localized: "iCloud sync couldn't start, so changes stay on this device for now. Porridge tries again at the next launch. (\(syncFallback))")
    }

    /// The models of the store. Its entities, with the store's file and CloudKit database, must stay as they are
    /// (`RecordStoreConfigurationTests`).
    static var schema: Schema {
        Schema([Meeting.self, Note.self, NoteFolder.self, VoiceProfile.self, ChatThread.self, ChatEntry.self])
    }

    /// Who syncs the records in this run (`RecordSyncProvider`): the one for the mode the app was started with, until
    /// `make` opened the store; then the one it was opened with (the local one after a fallback). Changes from
    /// elsewhere are listened for through it.
    nonisolated(unsafe) private(set) static var records: any RecordSyncProvider = SyncSettings.startedSyncing
        ? CloudKitMirroringProvider() : LocalOnlyProvider()

    /// SwiftData store, synced through the private CloudKit database (container from the entitlements) when
    /// iCloud sync is on (`CloudKitMirroringProvider`); otherwise local only (`LocalOnlyProvider`).
    static func make() -> ModelContainer {
        let container = open()
        records.start(container)
        return container
    }

    private static func open() -> ModelContainer {
        let schema = Self.schema
        #if DEBUG
        // UI tests and screenshots of the empty places (`-emptyStore YES`): a store in memory, gone at the end.
        if UserDefaults.standard.bool(forKey: "emptyStore") {
            isLocalOnly = true
            records = LocalOnlyProvider(.memory)
            return try! ModelContainer(for: schema, configurations: records.configuration(schema: schema))
        }
        #endif
        if let folder = DataLocation.testFolder {
            records = LocalOnlyProvider(.file(folder.appendingPathComponent("test.store")))
            return try! ModelContainer(for: schema, configurations: records.configuration(schema: schema))
        }
        let chosen: any RecordSyncProvider = SyncSettings.startedSyncing ? CloudKitMirroringProvider() : LocalOnlyProvider()
        do {
            let container = try ModelContainer(for: schema, configurations: chosen.configuration(schema: schema))
            records = chosen
            return container
        } catch {
            // Fall back to a local store, e.g. when iCloud is not configured. Nothing syncs then: the files stay
            // here, sharing is off, and the settings say why (`syncProblem`).
            let cloudKitError = error
            let local = LocalOnlyProvider()
            records = local
            do {
                let container = try ModelContainer(for: schema, configurations: local.configuration(schema: schema))
                isLocalOnly = true
                if SyncSettings.startedSyncing { syncFallback = cloudKitError.localizedDescription }
                print("[store] opened without iCloud: \(cloudKitError)")
                return container
            } catch {
                isLocalOnly = true
                // The store itself cannot be opened (a migration that failed). Crashing here would do so at every
                // launch; the app starts on an empty store instead and says so. The notes stay untouched on disk.
                storeError = error.localizedDescription
                print("[store] could not be opened: \(error)")
                records = LocalOnlyProvider(.memory)
                return try! ModelContainer(for: schema, configurations: records.configuration(schema: schema))
            }
        }
    }
}
