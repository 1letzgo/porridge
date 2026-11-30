import CoreData
import Foundation
import SwiftData

/// How the sync of the records stands in this run, as far as the provider knows. Kept for diagnostics only; nothing
/// shows it.
enum RecordSyncStatus: Equatable, Sendable {
    /// This run does not sync its records.
    case off
    /// Syncing, nothing running that the provider told of.
    case idle
    /// A step is running (setting up, importing, exporting).
    case running(String)
    /// The last step failed.
    case failed(String)
}

/// Who syncs the records (notes, bowls, voices, chats) of the SwiftData store: it decides how the store is opened
/// (`configuration`), follows it once open (`start`) and tells when changes from elsewhere were written into it
/// (`observeRemoteChanges`). Today the store is mirrored to the private CloudKit database by SwiftData
/// (`CloudKitMirroringProvider`) or kept on this device (`LocalOnlyProvider`); `AppContainer.make` picks one.
/// Shared bowls (`BowlSharing`, CKSyncEngine) are CloudKit-only and outside this protocol.
protocol RecordSyncProvider: AnyObject, Sendable {
    /// The store's configuration for this schema: where it is and whether and where it syncs. Changing what it
    /// returns for the store of existing users (file, CloudKit database, name) would leave their notes behind.
    func configuration(schema: Schema) -> ModelConfiguration
    /// Follows the store once it is open (on the main thread, at launch).
    func start(_ container: ModelContainer)
    /// What the provider last knew of the sync (diagnostics, not shown).
    @MainActor var status: RecordSyncStatus { get }
    /// Calls `handler` on the main queue each time changes from elsewhere were written into the store; the token
    /// keeps it.
    func observeRemoteChanges(_ handler: @escaping @Sendable () -> Void) -> NSObjectProtocol
}

extension RecordSyncProvider {
    /// Core Data tells of changes written into a store from elsewhere (the CloudKit import, another process) with
    /// `NSPersistentStoreRemoteChange`; observed for any store, as the app always did.
    func observeRemoteChanges(_ handler: @escaping @Sendable () -> Void) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: .NSPersistentStoreRemoteChange, object: nil, queue: .main) { _ in
            handler()
        }
    }
}

/// The store mirrored to the private database of the app's CloudKit container by SwiftData (`.automatic`: the
/// container of the entitlements, `iCloud.de.letzgo.porridge`), in the default place (default.store in the app
/// group's Application Support).
final class CloudKitMirroringProvider: RecordSyncProvider, @unchecked Sendable {
    @MainActor private(set) var status: RecordSyncStatus = .idle
    private var observer: NSObjectProtocol?

    func configuration(schema: Schema) -> ModelConfiguration {
        ModelConfiguration(schema: schema, cloudKitDatabase: .automatic)
    }

    /// Follows the mirroring's events (setup, import, export) into `status`.
    func start(_ container: ModelContainer) {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let event = notification.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey] as? NSPersistentCloudKitContainer.Event
            let next = event.map(Self.status(of:))
            MainActor.assumeIsolated {
                if let next { self?.status = next }
            }
        }
    }

    static func status(of event: NSPersistentCloudKitContainer.Event) -> RecordSyncStatus {
        let step = switch event.type {
        case .setup: "setup"
        case .import: "import"
        case .export: "export"
        @unknown default: "event"
        }
        guard event.endDate != nil else { return .running(step) }
        return event.succeeded ? .idle : .failed(event.error?.localizedDescription ?? step)
    }
}

/// The store on this device only: sync off, the fallback when the store could not be set up with CloudKit, test data
/// and the store in memory of UI tests and failed launches.
final class LocalOnlyProvider: RecordSyncProvider, @unchecked Sendable {
    enum Location: Sendable {
        /// The default place, the same file as with sync on.
        case standard
        case file(URL)
        case memory
    }

    let location: Location
    @MainActor var status: RecordSyncStatus { .off }

    init(_ location: Location = .standard) {
        self.location = location
    }

    func configuration(schema: Schema) -> ModelConfiguration {
        switch location {
        case .standard: ModelConfiguration(schema: schema, cloudKitDatabase: .none)
        case .file(let url): ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        case .memory: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        }
    }

    func start(_ container: ModelContainer) {}
}
