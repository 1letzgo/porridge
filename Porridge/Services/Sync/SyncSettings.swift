import Foundation

/// Whether the notes sync through iCloud. Chosen in the settings; a change takes effect at the next launch
/// (the SwiftData store is set up with or without CloudKit when the app starts). Where the app asks which mode it is
/// in, it asks `SyncSettings`.
enum SyncMode: String {
    case off
    case iCloud = "icloud"

    // MARK: - Asking before switching (settings of both apps)

    /// Title of the question before the switch to this mode.
    var confirmTitle: String {
        self == .iCloud ? String(localized: "Turn On iCloud Sync?") : String(localized: "Turn Off iCloud Sync?")
    }

    /// Button that confirms the switch to this mode; turning off is the destructive one.
    var confirmAction: String {
        self == .iCloud ? String(localized: "Turn On") : String(localized: "Turn Off")
    }

    /// What the switch to this mode does. Turning off keeps the store (the same file, only without CloudKit) and
    /// the files: new ones stay in the folder here (`AudioStore`), ones already in iCloud stay readable there.
    var confirmMessage: String {
        let restart = String(localized: "Porridge needs to restart for this to take effect.")
        switch self {
        case .iCloud:
            let upload = String(localized: """
                Your notes, bowls and attachments will be uploaded to your iCloud account and kept \
                in sync on all your devices signed in to it.
                """)
            let signedOut = FileManager.default.ubiquityIdentityToken == nil
                ? String(localized: "This device isn't signed in to iCloud; syncing starts once you sign in.") : nil
            return [upload, signedOut, restart].compactMap { $0 }.joined(separator: " ")
        case .off:
            let stop = String(localized: """
                Porridge will stop syncing. Your notes stay on this device, but changes will no longer reach \
                your other devices, and theirs will no longer arrive here. New attachments stay \
                on this device only.
                """)
            return stop + " " + restart
        }
    }
}

/// The one place that knows which sync mode was chosen, which one this run was started with and which one it runs
/// in. Every part that syncs (records, files, settings files, key-value storage, shared bowls) asks here.
enum SyncSettings {
    /// The defaults key of the choice ("icloud", "off"; "nextcloud" of earlier versions reads as iCloud).
    static let key = "syncMode"

    /// The iCloud container of the app: the CloudKit database of the notes and of shared bowls, and, in it, the files.
    static let iCloudContainerIdentifier = "iCloud.de.letzgo.porridge"

    /// The choice in the settings; iCloud for everyone who had the app before there was a choice, and for
    /// everyone who had chosen the Nextcloud sync of earlier versions (its value is no case any more).
    static func chosen(in defaults: UserDefaults) -> SyncMode {
        defaults.string(forKey: key).flatMap(SyncMode.init(rawValue:)) ?? .iCloud
    }

    static var chosen: SyncMode { chosen(in: .standard) }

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

    /// This run syncs: the check of everything that uploads, downloads, shares or deletes remote copies.
    static var isSyncing: Bool { active == .iCloud }

    /// This run was started with sync on (the store is set up for it; it may still have fallen back).
    static var startedSyncing: Bool { launched == .iCloud }

    /// Sync is chosen in the settings (what the switch shows; takes effect at the next launch).
    static var isChosen: Bool { chosen == .iCloud }
}
