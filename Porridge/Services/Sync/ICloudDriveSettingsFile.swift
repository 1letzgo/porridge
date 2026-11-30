import Foundation

/// The copy of a settings file in the app's iCloud container (`Settings/<name>`, outside `Documents`, so it never
/// shows in iCloud Drive): read and written coordinated, versions two devices wrote at the same time merged, and
/// a metadata query that tells when iCloud brings a new version.
struct ICloudDriveSettingsFile: SettingsFileTransport {
    let url: URL

    /// The file `name` in the `Settings` folder of the iCloud container; nil without sync or without the container.
    static func find(_ name: String) async -> ICloudDriveSettingsFile? {
        guard SyncSettings.isSyncing, let root = await ICloudDriveFileStore.container() else { return nil }
        return ICloudDriveSettingsFile(folder: root.appendingPathComponent("Settings", isDirectory: true), name: name)
    }

    init(folder: URL, name: String) {
        url = folder.appendingPathComponent(name)
    }

    /// Read coordinated. A file that is not here asks iCloud to download it; it is absent unless iCloud left its
    /// stand-in (older systems), and unreadable when it is here but does not read and no other version does.
    func read<File: MergeableFile>(_ type: File.Type) -> RemoteCopy<File> {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: url.path) else {
            try? fileManager.startDownloadingUbiquitousItem(at: url)
            return fileManager.fileExists(atPath: FileLocations.placeholderURL(for: url).path) ? .unreadable : .absent
        }
        var result: File?
        var error: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &error) { url in
            result = JSONFileCoding.read(url, as: File.self)
        }
        let conflicts = NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? []
        if !conflicts.isEmpty {
            for version in conflicts {
                if let other = JSONFileCoding.read(version.url, as: File.self) {
                    result = result.map { File.merged($0, other, now: Date()) } ?? other
                }
                version.isResolved = true
            }
            try? NSFileVersion.removeOtherVersionsOfItem(at: url)
        }
        return result.map(RemoteCopy.file) ?? .unreadable
    }

    func write<File: MergeableFile>(_ file: File) {
        guard let data = JSONFileCoding.encode(file) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var error: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forReplacing, error: &error) { url in
            do { try data.write(to: url, options: .atomic) } catch { print("[settings file] \(url.lastPathComponent) not written: \(error.localizedDescription)") }
        }
        if let error { print("[settings file] \(url.lastPathComponent) not written: \(error.localizedDescription)") }
    }

    /// iCloud tells of a new version of the file through a metadata query; when its first look finds none, nobody
    /// has written the file yet.
    @MainActor
    func watch(_ handler: @escaping @MainActor (RemoteFileEvent) -> Void) -> AnyObject {
        let watch = Watch()
        let query = NSMetadataQuery()
        query.searchScopes = [NSMetadataQueryUbiquitousDataScope]
        query.predicate = NSPredicate(format: "%K == %@", NSMetadataItemFSNameKey, url.lastPathComponent)
        for name in [Notification.Name.NSMetadataQueryDidFinishGathering, .NSMetadataQueryDidUpdate] {
            watch.observers.append(NotificationCenter.default.addObserver(forName: name, object: query, queue: .main) { notification in
                MainActor.assumeIsolated {
                    if notification.name == .NSMetadataQueryDidFinishGathering, (notification.object as? NSMetadataQuery)?.resultCount == 0 {
                        handler(.knownAbsent)
                    } else {
                        handler(.changed)
                    }
                }
            })
        }
        query.start()
        watch.query = query
        return watch
    }

    /// Keeps the query and its observers alive.
    private final class Watch {
        var query: NSMetadataQuery?
        var observers: [NSObjectProtocol] = []
    }
}
