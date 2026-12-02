import Foundation
import SwiftData

/// The recordings from before `AudioRetention`: once per device, a while after launch and only while "Keep Audio" is
/// off, every recording of a transcribed note that this device can delete is deleted (here, and its copy in iCloud
/// while sync is on), and the note lets go of it (owner, 2026-12-02: "Bestand auch löschen"). The same rule as right
/// after a transcript (`AudioRetention.decide`): a note that failed, has an empty transcript, an error (speaker
/// detection too), a part waiting or work running keeps its recording. A file is deleted only when every entry that
/// names it may let go of it, never when an entry names it as an attachment or a part waiting, and never one of
/// someone else's entries from a shared bowl. A recording that is only on another device is left to that device.
///
/// It runs in small steps on the main actor, saves before it deletes, and starts over from what is stored at the next
/// launch until one pass went through (`doneKey`), so stopping it halfway loses nothing. Running it again finds
/// nothing more to do.
///
/// Afterwards, at each launch with sync on: files in the iCloud container's `Recordings` folder that no entry names
/// any more are noted and deleted after `orphanGrace`, if still no entry names them then. `Attachments` is never
/// looked at.
@MainActor
enum RecordingCleanup {
    static let doneKey = "recordingCleanupDone"
    /// Files of the container's `Recordings` folder no entry named, with when that was first seen (seconds since 1970).
    static let orphansKey = "orphanRecordings"
    /// Long enough for every device to have synced its entries (a new device still catching up sees files as orphans).
    static let orphanGrace: TimeInterval = 7 * 86_400
    /// After the first seconds of the launch, which belong to the first screen.
    static let launchDelay: Duration = .seconds(20)
    /// Files per step: one save each.
    static let stepSize = 20

    private static var task: Task<Void, Never>?

    // MARK: The plan (no SwiftData)

    /// What one entry says about its files.
    struct EntryFiles: Equatable, Sendable {
        var id: UUID
        var facts: AudioRetention.Facts
        var audioFileName: String?
        var audioFileNames: [String] = []
        var pendingAudioFileName: String?
        var attachments: [String] = []
    }

    /// A record of the former meeting type (`Meeting`) that names a recording. `isTranscribedCopy`: it was copied into
    /// a note (`migrated`) and has its transcript; another one keeps the file.
    struct LegacyFile: Equatable, Sendable {
        var audioFileName: String
        var isTranscribedCopy: Bool
    }

    struct Plan: Equatable, Sendable {
        /// The files to delete.
        var files: Set<String> = []
        /// What each entry lets go of.
        var entries: [UUID: Set<String>] = [:]
        /// Former meeting records that let go of their file.
        var legacy: Set<String> = []

        var isEmpty: Bool { files.isEmpty }
    }

    /// The recordings that can go. `canDelete`: the file can be deleted from this device (`AudioRetention.canDelete`).
    static func plan(entries: [EntryFiles], legacy: [LegacyFile] = [], canDelete: (String) -> Bool) -> Plan {
        var blocked = Set<String>()
        var candidates = Set<String>()
        for entry in entries {
            blocked.formUnion(entry.attachments)
            if let pending = entry.pendingAudioFileName { blocked.insert(pending) }
            let names = [entry.audioFileName].compactMap { $0 } + entry.audioFileNames
            if AudioRetention.decide(entry.facts, keepAudio: false) == .delete, entry.pendingAudioFileName == nil {
                candidates.formUnion(names)
            } else {
                blocked.formUnion(names)
            }
        }
        for record in legacy where !record.isTranscribedCopy { blocked.insert(record.audioFileName) }
        var plan = Plan()
        plan.files = candidates.subtracting(blocked).filter { FileLocations.isPlainName($0) && canDelete($0) }
        for entry in entries {
            let names = Set([entry.audioFileName].compactMap { $0 } + entry.audioFileNames).intersection(plan.files)
            if !names.isEmpty { plan.entries[entry.id] = names }
        }
        plan.legacy = Set(legacy.map(\.audioFileName)).intersection(plan.files)
        return plan
    }

    // MARK: Running

    /// At launch (both apps, `ProcessingService.resumePending`): the pass a while later, while "Keep Audio" is off.
    /// Not on the empty store of a failed launch: it has no entries to tell which files are whose.
    static func start(container: ModelContainer, processing: ProcessingService) {
        guard task == nil, AppContainer.storeError == nil, !AudioRetention.keepsAudio() else { return }
        task = Task { @MainActor in
            try? await Task.sleep(for: launchDelay)
            guard !Task.isCancelled else { return }
            // Files in iCloud are known once the container was found.
            _ = await AudioStore.remoteStore()
            let context = container.mainContext
            if !UserDefaults.standard.bool(forKey: doneKey) {
                let report = await cleanUp(in: context, busy: { processing.stages[$0] != nil })
                print("[audio] cleanup: \(report.deleted.count) recordings deleted, finished: \(report.finished)")
            }
            if UserDefaults.standard.bool(forKey: doneKey), SyncSettings.isSyncing, let root = await ICloudDriveFileStore.container() {
                let deleted = await purgeOrphans(in: context, containerRoot: root)
                if !deleted.isEmpty { print("[audio] \(deleted.count) recordings no entry names deleted from iCloud") }
            }
        }
    }

    struct Report: Equatable {
        var deleted: [String] = []
        /// The pass went through: `doneKey` is set.
        var finished = false
    }

    /// One pass. `busy`: work on the note waits or runs. `keepAudio` is asked before each step: turned on meanwhile,
    /// the pass stops (and runs again at a later launch once it is off).
    static func cleanUp(
        in context: ModelContext,
        busy: (UUID) -> Bool = { _ in false },
        keepAudio: () -> Bool = { AudioRetention.keepsAudio() },
        canDelete: @escaping @Sendable (String) -> Bool = { AudioRetention.canDelete($0) },
        delete: (String) -> Void = { AudioStore.delete($0) },
        defaults: UserDefaults = .standard
    ) async -> Report {
        var report = Report()
        guard !keepAudio() else { return report }
        let notes = (try? context.fetch(FetchDescriptor<Note>())) ?? []
        let meetings = (try? context.fetch(FetchDescriptor<Meeting>())) ?? []
        let entries = notes.map { entryFiles($0, busy: busy($0.id)) }
        let legacy = meetings.compactMap(legacyFile)
        // Where each file is, looked up off the main actor (one look at the disk per name).
        let names = Set(entries.flatMap { [$0.audioFileName].compactMap { $0 } + $0.audioFileNames })
        let deletable = await Task.detached(priority: .utility) { names.filter(canDelete) }.value
        let plan = Self.plan(entries: entries, legacy: legacy, canDelete: deletable.contains)

        let all = plan.files.sorted()
        for start in stride(from: 0, to: all.count, by: stepSize) {
            if Task.isCancelled || keepAudio() { return report }
            // Looked at again, fetched again: an entry may have changed or gone while the pass waited.
            let notes = (try? context.fetch(FetchDescriptor<Note>())) ?? []
            let meetings = (try? context.fetch(FetchDescriptor<Meeting>())) ?? []
            let recheck = Self.plan(
                entries: notes.map { entryFiles($0, busy: busy($0.id)) }, legacy: meetings.compactMap(legacyFile),
                canDelete: deletable.contains)
            let files = Set(all[start..<min(start + stepSize, all.count)]).intersection(recheck.files)
            guard !files.isEmpty else { continue }
            var undo: [() -> Void] = []
            for note in notes where recheck.entries[note.id]?.isDisjoint(with: files) == false {
                let before = (note.audioFileName, note.audioFileNames)
                undo.append { note.audioFileName = before.0; note.audioFileNames = before.1 }
                if let name = note.audioFileName, files.contains(name) { note.audioFileName = nil }
                note.audioFileNames.removeAll { files.contains($0) }
            }
            for meeting in meetings where meeting.audioFileName.map(files.contains) == true {
                let before = meeting.audioFileName
                undo.append { meeting.audioFileName = before }
                meeting.audioFileName = nil
            }
            do {
                try context.save()
            } catch {
                // Nothing is deleted and the entries keep their names; the next launch starts over from what is stored.
                print("[audio] cleanup not saved, recordings kept: \(error.localizedDescription)")
                undo.forEach { $0() }
                return report
            }
            let deleted = files.sorted()
            deleted.forEach(delete)
            report.deleted += deleted
            await Task.yield()
        }
        if Task.isCancelled || keepAudio() { return report }
        defaults.set(true, forKey: doneKey)
        report.finished = true
        return report
    }

    static func entryFiles(_ note: Note, busy: Bool) -> EntryFiles {
        EntryFiles(
            id: note.id,
            facts: AudioRetention.facts(of: note, hasMoreWork: busy),
            audioFileName: note.audioFileName,
            audioFileNames: note.audioFileNames,
            pendingAudioFileName: note.pendingAudioFileName,
            attachments: note.attachmentsData == nil ? [] : note.attachments.map(\.fileName)
        )
    }

    static func legacyFile(_ meeting: Meeting) -> LegacyFile? {
        guard let name = meeting.audioFileName else { return nil }
        let segments = meeting.segmentsData.flatMap { try? JSONDecoder().decode([TranscriptSegment].self, from: $0) } ?? []
        let transcribed = meeting.migrated && meeting.statusRaw == ProcessingStatus.ready.rawValue
            && AudioRetention.hasTranscript(segments) && (meeting.errorMessage ?? "").isEmpty
        return LegacyFile(audioFileName: name, isTranscribedCopy: transcribed)
    }

    // MARK: Files no entry names

    /// One look at the names in the container's `Recordings` folder (`present`) against what the entries name
    /// (`referenced`): a new orphan is noted with `now`, one named again or gone is forgotten, one noted at least
    /// `grace` ago is due. Returns what stays noted and what is due.
    static func orphanStep(
        present: Set<String>, referenced: Set<String>, noted: [String: Double], now: Date, grace: TimeInterval = orphanGrace
    ) -> (noted: [String: Double], due: [String]) {
        var kept: [String: Double] = [:]
        var due: [String] = []
        for name in present where !referenced.contains(name) && FileLocations.isPlainName(name) {
            let since = noted[name] ?? now.timeIntervalSince1970
            if now.timeIntervalSince1970 - since >= grace { due.append(name) } else { kept[name] = since }
        }
        return (kept, due.sorted())
    }

    /// The names of the files in the container's `Recordings` folder (stand-ins of files not downloaded included).
    nonisolated static func recordingNames(inContainer root: URL) -> Set<String> {
        let folder = root.appendingPathComponent(StoredFileKind.recording.folder, isDirectory: true)
        let items = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return Set(items.compactMap { item in
            // Older systems leave ".<name>.icloud" for a file that is not downloaded.
            if item.hasPrefix("."), item.hasSuffix(".icloud") { return String(item.dropFirst().dropLast(".icloud".count)) }
            return item.hasPrefix(".") ? nil : item
        })
    }

    /// Deletes the recordings in the container's `Recordings` folder that no entry has named for `orphanGrace`.
    /// Only that folder: `Attachments` is never touched. Returns the deleted names.
    @discardableResult
    static func purgeOrphans(
        in context: ModelContext, containerRoot root: URL, now: Date = Date(), defaults: UserDefaults = .standard
    ) async -> [String] {
        let notes = (try? context.fetch(FetchDescriptor<Note>())) ?? []
        let meetings = (try? context.fetch(FetchDescriptor<Meeting>())) ?? []
        let referenced = Set(notes.flatMap(\.storedFileNames) + meetings.compactMap(\.audioFileName))
        let present = await Task.detached(priority: .utility) { recordingNames(inContainer: root) }.value
        let noted = defaults.dictionary(forKey: orphansKey) as? [String: Double] ?? [:]
        let step = orphanStep(present: present, referenced: referenced, noted: noted, now: now)
        defaults.set(step.noted, forKey: orphansKey)
        guard !step.due.isEmpty else { return [] }
        let locations = FileLocations(local: AudioStore.directory, cloud: root)
        let due = step.due
        await Task.detached(priority: .utility) {
            for name in due { locations.deleteRecordingCopy(of: name) }
        }.value
        return due
    }
}
