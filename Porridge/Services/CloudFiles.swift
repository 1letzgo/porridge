import Foundation
import SwiftData

/// Moves the attached files of notes into the remote store of this run (`AudioStore.remoteStore()`, today the iCloud
/// container), so the other devices get them. Which store it is does not matter here: this decides which files move
/// and when. At launch this moves what an earlier version kept on the device only; after that, each time the notes
/// were saved, the files of notes that are done. A file is never moved while it is written or worked on: a note that
/// waits for the reading of its files keeps them here until it is done.
///
/// Recordings never move (owner, 2026-12-02): they stay on the device they were made on and are deleted there once
/// their transcript is stored, unless Keep Audio is on (`AudioRetention`). Recordings an earlier version moved into
/// iCloud stay readable there.
@MainActor
enum CloudFiles {
    private static var container: ModelContainer?
    /// Asked right before files move: a note with work waiting or running keeps its files here.
    private static weak var processing: ProcessingService?
    private static var observer: NSObjectProtocol?
    private static var pending: Task<Void, Never>?
    private static var isUploading = false
    private static var uploadAgain = false
    /// The first look at launch waits this long: the first seconds belong to the first screen and the first drags.
    static let launchDelay: Duration = .seconds(8)

    /// At launch (both apps): looks for the remote store off the main thread and, with sync on, starts moving files
    /// into it. Not on the empty store of a failed launch: it has no notes to tell which files are whose.
    static func start(_ container: ModelContainer, processing: ProcessingService) {
        AudioStore.resolveRemoteStore()
        guard self.container == nil, SyncSettings.isSyncing, AppContainer.storeError == nil else { return }
        self.container = container
        self.processing = processing
        observer = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { uploadSoon(after: .seconds(3)) }
        }
        uploadSoon(after: launchDelay)
    }

    /// Moves files a little later; saves come in bursts. A first look still waiting at launch is not brought forward.
    static func uploadSoon(after delay: Duration) {
        guard container != nil else { return }
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await upload()
        }
    }

    private static func upload() async {
        guard let container else { return }
        guard !isUploading else {
            uploadAgain = true
            return
        }
        isUploading = true
        defer {
            isUploading = false
            if uploadAgain {
                uploadAgain = false
                uploadSoon(after: .seconds(1))
            }
        }
        // Not while Today's week strip is dragged or glides (`DayStripMotion`).
        await DayStripMotion.shared.waitForRest()
        guard SyncSettings.isSyncing, let remote = await AudioStore.remoteStore() else { return }
        let local = AudioStore.directory
        // The folder and the notes are read off the main thread, in a context of their own, only what tells the files.
        let found = await Task.detached(priority: .utility) { () -> [String: Owned] in
            let present = Set((try? FileManager.default.contentsOfDirectory(atPath: local.path)) ?? [])
            guard !present.isEmpty else { return [:] }
            return ownedFilesToUpload(in: ModelContext(container), present: present)
        }.value
        guard !found.isEmpty else { return }
        // Right before the move: a note whose work waits or runs (a re-read of its files, speakers detected again)
        // keeps them here; it is done with them once its stage is gone, and the next save moves them.
        let busy = processing.map { service in Set(found.values.map(\.note).filter { service.stages[$0] != nil }) } ?? []
        let wanted = found.filter { !busy.contains($0.value.note) }.mapValues(\.kind)
        guard !wanted.isEmpty else { return }
        // Moved by the store; a file stays here when that fails.
        let report = await remote.upload(wanted)
        if !report.moved.isEmpty || !report.failed.isEmpty {
            print("[files] uploaded: \(report.moved.count) moved, \(report.skipped.count) already there, \(report.failed.count) failed")
        }
    }

    /// A file to move and the note it belongs to.
    struct Owned: Equatable, Sendable {
        var kind: StoredFileKind
        var note: UUID
    }

    /// The notes that may have files to move (done or failed), with only the values that name their files.
    nonisolated static func ownedFilesToUpload(in context: ModelContext, present: Set<String>) -> [String: Owned] {
        let ready = ProcessingStatus.ready.rawValue, failed = ProcessingStatus.failed.rawValue
        var descriptor = FetchDescriptor<Note>(predicate: #Predicate { $0.statusRaw == ready || $0.statusRaw == failed })
        descriptor.propertiesToFetch = [\.id, \.statusRaw, \.attachmentsData]
        let notes = (try? context.fetch(descriptor)) ?? []
        return ownedFilesToUpload(notes, present: present)
    }

    nonisolated static func ownedFilesToUpload(_ notes: [Note], present: Set<String>) -> [String: Owned] {
        var wanted: [String: Owned] = [:]
        // Only attachments: recordings stay on this device (`AudioRetention`).
        for note in notes where note.status == .ready || note.status == .failed {
            // Most notes have no files: their attachments are not decoded.
            guard note.attachmentsData != nil else { continue }
            for attachment in note.attachments where present.contains(attachment.fileName) {
                wanted[attachment.fileName] = Owned(kind: .attachment, note: note.id)
            }
        }
        return wanted
    }

    /// The files of `notes` that are in the folder here (`present`) and may move into iCloud, with their kind: the
    /// attachments of notes that are done (one waiting for the text of its files keeps them here until it is done, the
    /// work reads them). Never a recording: it stays on the device it was made on.
    nonisolated static func filesToUpload(_ notes: [Note], present: Set<String>) -> [String: StoredFileKind] {
        ownedFilesToUpload(notes, present: present).mapValues(\.kind)
    }
}
