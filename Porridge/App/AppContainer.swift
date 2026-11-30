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
}

/// Whether the notes sync through iCloud. Chosen in the settings; a change takes effect at the next launch
/// (the SwiftData store is set up with or without CloudKit when the app starts).
enum SyncMode: String {
    case off
    case iCloud = "icloud"

    static let key = "syncMode"

    /// The choice in the settings; iCloud for everyone who had the app before there was a choice, and for
    /// everyone who had chosen the Nextcloud sync of earlier versions (its value is no case any more).
    static var chosen: SyncMode {
        UserDefaults.standard.string(forKey: key).flatMap(SyncMode.init(rawValue:)) ?? .iCloud
    }

    /// The mode the app was started with; off on test data (`DataLocation.testFolder`).
    static let launched = DataLocation.testFolder == nil ? chosen : .off

    /// The mode the app runs in: the one it was started with, off when the store could not be set up with CloudKit
    /// and was opened on this device only (`AppContainer.syncFallback`), or is no store on disk at all.
    static var active: SyncMode {
        effective(launched: launched, storeIsLocalOnly: AppContainer.isLocalOnly)
    }

    static func effective(launched: SyncMode, storeIsLocalOnly: Bool) -> SyncMode {
        storeIsLocalOnly ? .off : launched
    }

    // MARK: - Asking before switching (settings of both apps)

    /// Title of the question before the switch to this mode.
    var confirmTitle: String {
        self == .iCloud ? "Turn On iCloud Sync?" : "Turn Off iCloud Sync?"
    }

    /// Button that confirms the switch to this mode; turning off is the destructive one.
    var confirmAction: String {
        self == .iCloud ? "Turn On" : "Turn Off"
    }

    /// What the switch to this mode does. Turning off keeps the store (the same file, only without CloudKit) and
    /// the files: new ones stay in the folder here (`AudioStore`), ones already in iCloud stay readable there.
    var confirmMessage: String {
        let restart = "Porridge needs to restart for this to take effect."
        switch self {
        case .iCloud:
            let signedOut = FileManager.default.ubiquityIdentityToken == nil
                ? " This device isn't signed in to iCloud; syncing starts once you sign in."
                : ""
            return "Your notes, bowls, recordings and attachments will be uploaded to your iCloud account and kept "
                + "in sync on all your devices signed in to it.\(signedOut) \(restart)"
        case .off:
            return "Porridge will stop syncing. Your notes stay on this device, but changes will no longer reach "
                + "your other devices, and theirs will no longer arrive here. New recordings and attachments stay "
                + "on this device only. \(restart)"
        }
    }
}

enum AppContainer {
    /// Set when the notes could not be opened and the app runs on an empty store in memory (see `make`).
    nonisolated(unsafe) private(set) static var storeError: String?
    /// Set when iCloud sync is on but the store could not be set up with CloudKit and was opened on this device only
    /// (see `make`): nothing syncs in this run, and the settings say so.
    nonisolated(unsafe) private(set) static var syncFallback: String?
    /// The store of this run does not sync, whatever was chosen: the fallback, the empty store of a failed launch,
    /// the store in memory of UI tests (`SyncMode.active` is off then).
    nonisolated(unsafe) private(set) static var isLocalOnly = false

    /// For the settings of both apps: why iCloud sync is on but nothing syncs in this run; nil when it does.
    static var syncProblem: String? {
        guard SyncMode.launched == .iCloud, let syncFallback else { return nil }
        return "iCloud sync couldn't start, so changes stay on this device for now. Porridge tries again at the next launch. (\(syncFallback))"
    }

    /// SwiftData store, synced through the private CloudKit database (container from the entitlements) when
    /// iCloud sync is on; otherwise local only.
    static func make() -> ModelContainer {
        let schema = Schema([Meeting.self, Note.self, NoteFolder.self, VoiceProfile.self, ChatThread.self, ChatEntry.self])
        #if DEBUG
        // UI tests and screenshots of the empty places (`-emptyStore YES`): a store in memory, gone at the end.
        if UserDefaults.standard.bool(forKey: "emptyStore") {
            isLocalOnly = true
            return try! ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        }
        #endif
        if let folder = DataLocation.testFolder {
            let url = folder.appendingPathComponent("test.store")
            return try! ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none))
        }
        do {
            let cloud: ModelConfiguration.CloudKitDatabase = SyncMode.launched == .iCloud ? .automatic : .none
            return try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, cloudKitDatabase: cloud))
        } catch {
            // Fall back to a local store, e.g. when iCloud is not configured. Nothing syncs then: the files stay
            // here, sharing is off, and the settings say why (`syncProblem`).
            let cloudKitError = error
            do {
                let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, cloudKitDatabase: .none))
                isLocalOnly = true
                if SyncMode.launched == .iCloud { syncFallback = cloudKitError.localizedDescription }
                print("[store] opened without iCloud: \(cloudKitError)")
                return container
            } catch {
                isLocalOnly = true
                // The store itself cannot be opened (a migration that failed). Crashing here would do so at every
                // launch; the app starts on an empty store instead and says so. The notes stay untouched on disk.
                storeError = error.localizedDescription
                print("[store] could not be opened: \(error)")
                return try! ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
            }
        }
    }
}

/// The iCloud key-value storage of the app (appointment links, daily hints, rewrite presets, dropped bowl
/// suggestions, imported reminders), or nil where it must not be used: with iCloud sync off (`SyncMode.active`, the
/// fallback to a local store included) and on test data (`PORRIDGE_TEST_DATA`, the empty store of UI tests, unit
/// tests), which never reach the real storage. The one place every user of it asks.
enum CloudKeyValue {
    static var store: NSUbiquitousKeyValueStore? {
        isAllowed(mode: SyncMode.active, isTestData: isTestData) ? .default : nil
    }

    static func isAllowed(mode: SyncMode, isTestData: Bool) -> Bool {
        mode == .iCloud && !isTestData
    }

    static var isTestData: Bool {
        DataLocation.testFolder != nil || UserDefaults.standard.bool(forKey: "emptyStore")
            || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }
}
