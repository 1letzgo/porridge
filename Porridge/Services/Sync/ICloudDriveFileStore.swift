import Foundation

/// The files of notes in the app's iCloud container (its `Recordings` and `Attachments` folders, outside `Documents`,
/// so they never show in the user's iCloud Drive): iCloud brings them to the other devices, where they are downloaded
/// when asked for. Built on `FileLocations`, which knows the folders and stays pure for the tests.
struct ICloudDriveFileStore: RemoteFileStore {
    let locations: FileLocations

    /// The root of the iCloud container.
    var root: URL { locations.cloud! }

    init(local: URL, root: URL) {
        locations = FileLocations(local: local, cloud: root)
    }

    // MARK: - Finding the container

    private static let lock = NSLock()
    nonisolated(unsafe) private static var resolved: ICloudDriveFileStore?
    nonisolated(unsafe) private static var resolution: Task<ICloudDriveFileStore?, Never>?
    /// Set once files went to iCloud: with sync turned off later the container is still looked in, so they stay readable.
    private static let usedCloudKey = "cloudFilesUsed"

    nonisolated(unsafe) private static var finished = false

    /// The store, once the container was found (`resolve`); nil without iCloud or while it is still looked for.
    static var current: ICloudDriveFileStore? { lock.withLock { resolved } }

    /// The look for the container is over (found or not): a file not found now is not in iCloud either.
    static var isResolved: Bool { lock.withLock { finished } }

    /// Finds the iCloud container off the main thread (that call can take a while) and keeps it. Called at launch;
    /// later calls get the same answer. Never on test data, and with sync off only when files went to iCloud before.
    @discardableResult
    static func resolve() -> Task<ICloudDriveFileStore?, Never> {
        lock.withLock {
            if let resolution { return resolution }
            let syncing = SyncSettings.isSyncing
            let wanted = DataLocation.testFolder == nil && (syncing || UserDefaults.standard.bool(forKey: usedCloudKey))
            let local = AudioStore.directory
            let task = Task.detached(priority: .userInitiated) { () -> ICloudDriveFileStore? in
                defer { ICloudDriveFileStore.lock.withLock { ICloudDriveFileStore.finished = true } }
                guard wanted, let root = FileManager.default.url(forUbiquityContainerIdentifier: SyncSettings.iCloudContainerIdentifier) else { return nil }
                for kind in StoredFileKind.allCases {
                    try? FileManager.default.createDirectory(at: root.appendingPathComponent(kind.folder, isDirectory: true), withIntermediateDirectories: true)
                }
                let store = ICloudDriveFileStore(local: local, root: root)
                ICloudDriveFileStore.lock.withLock { ICloudDriveFileStore.resolved = store }
                if syncing { UserDefaults.standard.set(true, forKey: ICloudDriveFileStore.usedCloudKey) }
                return store
            }
            resolution = task
            return task
        }
    }

    /// The root of the iCloud container, waiting for `resolve` if it is still looking; nil without iCloud.
    static func container() async -> URL? {
        await resolve().value?.root
    }

    // MARK: - RemoteFileStore

    func state(of name: String, kind: StoredFileKind) -> StoredFileState {
        locations.state(of: name, kind: kind)
    }

    /// Moves the files into iCloud, coordinated (`FileManager.setUbiquitous`); a file stays here when that fails.
    /// Off the main thread: moving into iCloud waits for the file coordination.
    func upload(_ wanted: [String: StoredFileKind]) async -> UploadReport {
        let locations = locations
        return await Task.detached(priority: .utility) {
            locations.upload(wanted) { source, target in
                try FileManager().setUbiquitous(true, itemAt: source, destinationURL: target)
            }
        }.value
    }

    /// Deletes the file in iCloud (coordinated, so iCloud deletes it on every device).
    func deleteRemote(_ name: String) async {
        locations.deleteCloudCopies(of: name)
    }

    /// Returns the file once it can be read, downloading it from iCloud first when it is only there. Waits a little
    /// for a file iCloud does not know yet (it may be on its way). Throws `StoredFileError` when iCloud does not have
    /// it, or when the download fails or takes longer than `timeout`.
    func download(_ fileName: String, kind: StoredFileKind, timeout: TimeInterval) async throws -> URL {
        let start = Date()
        var lastRequest = Date.distantPast
        var lookup: CloudLookup?
        defer { if let lookup { Task { @MainActor in lookup.stop() } } }
        while true {
            let elapsed = Date().timeIntervalSince(start)
            switch locations.state(of: fileName, kind: kind) {
            case .local(let url):
                return url
            case .downloaded(let url):
                await Self.coordinatedRead(url)
                return url
            case .inCloud(let url):
                if let reason = Self.downloadError(at: url) { throw StoredFileError.downloadFailed(reason) }
                if Date().timeIntervalSince(lastRequest) > 15 {
                    lastRequest = Date()
                    do {
                        try FileManager.default.startDownloadingUbiquitousItem(at: url)
                    } catch {
                        throw StoredFileError.downloadFailed(error.localizedDescription)
                    }
                }
            case .missing:
                guard FileLocations.isPlainName(fileName) else { throw StoredFileError.notOnThisDevice }
                // Asks iCloud about the file: the folder here learns of new files from it.
                if lookup == nil { lookup = await CloudLookup.start(fileName) }
                if elapsed > min(timeout, 45) { throw StoredFileError.notInICloudYet }
                if Date().timeIntervalSince(lastRequest) > 5, let url = locations.cloudURL(for: fileName, kind: kind) {
                    lastRequest = Date()
                    try? FileManager.default.startDownloadingUbiquitousItem(at: url)
                }
            }
            if elapsed > timeout { throw StoredFileError.timedOut }
            try await Task.sleep(for: .milliseconds(500))
        }
    }

    private static func downloadError(at url: URL) -> String? {
        var url = url
        url.removeAllCachedResourceValues()
        return (try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingErrorKey]))?.ubiquitousItemDownloadingError?.localizedDescription
    }

    /// Waits until nobody writes the file any more (iCloud putting the downloaded file in place).
    private static func coordinatedRead(_ url: URL) async {
        await Task.detached(priority: .userInitiated) {
            var error: NSError?
            NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &error) { _ in }
        }.value
    }
}

/// A metadata query for one file in the iCloud container, while it is waited for: it makes iCloud look for news
/// of the file instead of at its own pace. The results are not read; `ICloudDriveFileStore.download` looks at the
/// file itself.
@MainActor
final class CloudLookup {
    private let query = NSMetadataQuery()

    static func start(_ fileName: String) -> CloudLookup {
        let lookup = CloudLookup()
        lookup.query.searchScopes = [NSMetadataQueryUbiquitousDataScope]
        lookup.query.predicate = NSPredicate(format: "%K == %@", NSMetadataItemFSNameKey, fileName)
        lookup.query.start()
        return lookup
    }

    func stop() {
        query.stop()
    }
}
