import Foundation

/// What a move of files to the remote store did (`RemoteFileStore.upload`).
typealias UploadReport = FileLocations.UploadReport

/// A place outside this device where the recordings and attachments of notes are kept for the other devices.
/// Today the one store is the app's iCloud container (`ICloudDriveFileStore`); `AudioStore` keeps its local API and
/// asks the store of this run (`AudioStore.remoteStore()`), `CloudFiles` decides which files move and when.
///
/// The rules around it stay outside the store: files only move once their note is done and nothing works on them
/// (`CloudFiles`), and remote copies are deleted only with sync on (`AudioStore.deletesCloudCopies`), since with sync
/// off this device no longer sees the notes of the others that may still point at a file.
protocol RemoteFileStore: Sendable {
    /// Where the file is right now: here, there (downloaded or not), or nowhere this device knows of.
    func state(of name: String, kind: StoredFileKind) -> StoredFileState

    /// Moves the files of `wanted` that are on this device to the remote store, each into the place of its kind.
    /// Safe to run again; a file stays here until its move succeeded.
    func upload(_ wanted: [String: StoredFileKind]) async -> UploadReport

    /// Returns the file once it can be read here, fetching it first when it is only there. Throws `StoredFileError`.
    func download(_ name: String, kind: StoredFileKind, timeout: TimeInterval) async throws -> URL

    /// Deletes every remote copy of the file, so it is gone on every device.
    func deleteRemote(_ name: String) async
}
