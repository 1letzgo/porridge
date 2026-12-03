import AVFoundation
import Foundation

/// Why a stored file could not be read here.
enum StoredFileError: LocalizedError, Equatable {
    /// Sync is off (or there is no iCloud account): the file stays on the device it was added on.
    case notOnThisDevice
    /// iCloud does not have the file (yet): the device it was added on has not moved it there.
    case notInICloudYet
    case timedOut
    case downloadFailed(String)

    var errorDescription: String? {
        switch self {
        case .notOnThisDevice: String(localized: "This file is on another device.")
        case .notInICloudYet: String(localized: "This file is not in iCloud yet. Open Porridge on the device it was added on, so it can upload it.")
        case .timedOut: String(localized: "The file could not be downloaded from iCloud in time. Check the connection and try again.")
        case .downloadFailed(let reason): String(localized: "The file could not be downloaded from iCloud. \(reason)")
        }
    }
}

/// Storage for recordings and attached files: the one place that knows where a file of a note is.
///
/// New files are written to a folder on this device (`directory`). With sync they move into the remote store of this
/// run once their note is done (`CloudFiles`; today the app's iCloud container, `ICloudDriveFileStore`), and it brings
/// them to the other devices; there they are downloaded when asked for (`download`). Without one (sync off, no
/// account) everything stays in the folder on this device. Notes store only the file names.
enum AudioStore {
    /// The folder on this device.
    static let directory: URL = {
        let base = DataLocation.applicationSupport
        let dir = base.appendingPathComponent("Recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    // MARK: - The remote store

    /// The remote store of this run, once found (`resolveRemoteStore`): the iCloud container with sync on, and with
    /// sync off when files went there before (they stay readable); nil without one (no account, test data, never used).
    static var remote: (any RemoteFileStore)? { ICloudDriveFileStore.current }

    /// Looks for the remote store off the main thread and keeps it. Called at launch; later calls get the same answer.
    static func resolveRemoteStore() {
        ICloudDriveFileStore.resolve()
    }

    /// The remote store, waiting for `resolveRemoteStore` if it is still looking.
    static func remoteStore() async -> (any RemoteFileStore)? {
        await ICloudDriveFileStore.resolve().value
    }

    /// Where files are looked for without a remote store: the folder here only.
    private static var localOnly: FileLocations { FileLocations(local: directory, cloud: nil) }

    // MARK: - Names and places

    /// Names also come from other devices (through the synced notes): only file names, never paths.
    static func isPlainName(_ name: String) -> Bool {
        FileLocations.isPlainName(name)
    }

    /// Where the file is read: here while it is here, else in iCloud. Anything but a plain name points at a file
    /// that doesn't exist, never outside the store. For a new name: the place on this device, where it is written.
    static func url(for fileName: String, kind: StoredFileKind = .recording) -> URL {
        switch state(of: fileName, kind: kind) {
        case .local(let url), .downloaded(let url), .inCloud(let url): url
        case .missing: localURL(for: fileName)
        }
    }

    /// Where a new file is written: always on this device. A file never grows inside iCloud.
    static func localURL(for fileName: String) -> URL {
        localOnly.localURL(for: fileName)
    }

    static func state(of fileName: String?, kind: StoredFileKind = .recording) -> StoredFileState {
        guard let fileName else { return .missing }
        return remote?.state(of: fileName, kind: kind) ?? localOnly.state(of: fileName, kind: kind)
    }

    static func newFileName(extension ext: String = "m4a") -> String {
        "\(UUID().uuidString).\(ext)"
    }

    /// The file can be read right now (here, or in iCloud and downloaded).
    static func exists(_ fileName: String?, kind: StoredFileKind = .recording) -> Bool {
        state(of: fileName, kind: kind).isReadable
    }

    /// The file is in iCloud and not downloaded yet: `download` brings it.
    static func isInCloud(_ fileName: String?, kind: StoredFileKind = .recording) -> Bool {
        if case .inCloud = state(of: fileName, kind: kind) { return true }
        return false
    }

    /// The file can be read now or after a download.
    static func isObtainable(_ fileName: String?, kind: StoredFileKind = .recording) -> Bool {
        state(of: fileName, kind: kind) != .missing
    }

    /// The file is in the folder on this device: added here and not in iCloud (yet).
    static func isLocal(_ fileName: String?) -> Bool {
        if case .local = state(of: fileName) { return true }
        return false
    }

    /// Whether a deletion here reaches the copies in iCloud. Only with iCloud sync on: with sync off the container
    /// is still read (files that went there before stay readable), but this device no longer sees the notes of the
    /// others, so it cannot know whether one of them still points at a file there.
    static func deletesCloudCopies(_ mode: SyncMode = SyncSettings.active) -> Bool {
        mode == .iCloud
    }

    /// Deletes the file here and, with iCloud sync on, in iCloud, so it is gone on every device. The iCloud part runs
    /// in the background (coordinated), after the container was found. With sync off iCloud copies are only read,
    /// never deleted (`deletesCloudCopies`).
    static func delete(_ fileName: String?) {
        guard let fileName, isPlainName(fileName) else { return }
        try? FileManager.default.removeItem(at: localURL(for: fileName))
        guard deletesCloudCopies() else { return }
        Task.detached(priority: .utility) {
            guard let remote = await AudioStore.remoteStore() else { return }
            await remote.deleteRemote(fileName)
        }
    }

    /// Deletes the file in the folder on this device only; a copy in iCloud is never touched. What happens on its own
    /// after a transcript (`AudioRetention`).
    static func deleteLocal(_ fileName: String) {
        guard isPlainName(fileName) else { return }
        try? FileManager.default.removeItem(at: localURL(for: fileName))
    }

    /// Whether iCloud has a copy of the file; nil while that is not known yet (the container is still looked for).
    static func hasCloudCopy(_ fileName: String) -> Bool? {
        guard ICloudDriveFileStore.isResolved else { return nil }
        guard let root = ICloudDriveFileStore.current?.root else { return false }
        return FileLocations(local: directory, cloud: root).hasCloudCopy(of: fileName)
    }

    /// What "Delete Recording" does, for its confirmation. A recording is on the device it was made on
    /// (`AudioRetention`); only one an earlier version moved into iCloud is on every device.
    static func deleteRecordingMessage(for fileName: String?) -> String {
        deleteRecordingMessage(state: state(of: fileName), syncing: remote != nil && deletesCloudCopies())
    }

    static func deleteRecordingMessage(state: StoredFileState, syncing: Bool) -> String {
        let inCloud: Bool = switch state {
        case .downloaded, .inCloud: true
        case .local, .missing: false
        }
        return inCloud && syncing
            ? String(localized: "The recording is removed from iCloud and all your devices. Transcript, speakers and summary stay.")
            : String(localized: "The recording is removed from this device. Transcript, speakers and summary stay.")
    }

    /// Copies an external audio/video file into the store and returns its new file name.
    static func importFile(from source: URL) throws -> String {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let ext = source.pathExtension.isEmpty ? "m4a" : source.pathExtension.lowercased()
        let name = newFileName(extension: ext)
        try FileManager.default.copyItem(at: source, to: localURL(for: name))
        return name
    }

    static func audioInfo(for fileName: String) -> (duration: Double, channels: Int)? {
        guard let file = try? AVAudioFile(forReading: url(for: fileName)) else { return nil }
        let format = file.processingFormat
        return (Double(file.length) / format.sampleRate, Int(format.channelCount))
    }

    // MARK: - Downloading

    /// Returns the file once it can be read, downloading it from the remote store first when it is only there
    /// (`RemoteFileStore.download`). Throws `StoredFileError` when there is no remote store and the file is not here,
    /// when the remote store does not have it, or when the download fails or takes longer than `timeout`.
    @discardableResult
    static func download(_ fileName: String, kind: StoredFileKind = .recording, timeout: TimeInterval = 600) async throws -> URL {
        if let remote = await remoteStore() {
            return try await remote.download(fileName, kind: kind, timeout: timeout)
        }
        if case .local(let url) = localOnly.state(of: fileName, kind: kind) { return url }
        throw StoredFileError.notOnThisDevice
    }
}
