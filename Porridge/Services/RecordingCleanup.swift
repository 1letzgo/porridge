import Foundation
import Observation
import SwiftData

/// The recordings from before `AudioRetention`, deleted only when the user says so (owner, 2026-12-02: "Bestand auch
/// löschen"; after the review: an iCloud copy may be the only one, and another device may keep it with "Keep Audio").
/// Nothing is deleted by itself: once per device, a while after launch and only while "Keep Audio" is off and there
/// is something to delete, Porridge asks ("Delete Old Recordings?"): Delete Recordings, Keep Audio on This Device
/// (turns it on, nothing is deleted) or Not Now (not asked again by itself; Settings › Recording › Audio keeps "Delete
/// Old Recordings…" with the same question while there is something to delete). Never over the onboarding, a sheet or
/// a recording (`canAskNow`), never in the unit tests' host, on test data only with `-askRecordingCleanup YES`.
///
/// What goes once the user said yes: the recording (`audioFileName`) of every note that passes the rule of
/// `AudioRetention.decide` and was last changed over a day ago (another device may be transcribing it again right
/// now), here and its copy in iCloud while sync is on. A file is deleted only when every entry that names it may let
/// go of it, never when an entry names it as an attachment, a part waiting or one of its other recordings
/// (`audioFileNames`: parts without words, dictations kept), and never one of someone else's entries from a shared
/// bowl. A recording only on another device is left to that device.
///
/// It runs in small steps on the main actor and saves before it deletes. It is done (`doneKey`) only after a pass
/// that went through on a store that could be read and was not empty; running it again finds nothing more to do.
@MainActor
enum RecordingCleanup {
    static let doneKey = "recordingCleanupDone"
    /// The question was answered on this device (any answer): it does not come up again by itself.
    static let askedKey = "recordingCleanupAsked"
    /// A note changed within this time keeps its recording: "Transcribe Again" on another device may be at it.
    static let minimumAge: TimeInterval = 86_400
    /// After the first seconds of the launch, which belong to the first screen.
    static let launchDelay: Duration = .seconds(20)
    /// Files per step: one save each.
    static let stepSize = 20

    private static var task: Task<Void, Never>?
    /// Of this run, for the answer and Settings (set by `start`).
    private(set) static var container: ModelContainer?
    private(set) static weak var processing: ProcessingService?
    /// Set by each app: whether a question may come up now (no onboarding, no sheet or modal window, no recording).
    static var canAskNow: (() -> Bool)?

    // MARK: Words

    static let title = String(localized: "Delete Old Recordings?")
    static let deleteAction = String(localized: "Delete Recordings")
    static let keepAction = String(localized: "Keep Audio on This Device")
    static let laterAction = String(localized: "Not Now")
    static let settingsAction = String(localized: "Delete Old Recordings")

    static func message(count: Int) -> String {
        count == 1
            ? String(localized: """
                Porridge no longer keeps recordings once they are transcribed. Delete the transcribed recording \
                from this device and from iCloud? It is removed from all your devices and cannot be restored. \
                Transcripts, speakers and summaries stay.
                """)
            : String(localized: """
                Porridge no longer keeps recordings once they are transcribed. Delete the \(count) transcribed recordings \
                from this device and from iCloud? They are removed from all your devices and cannot be restored. \
                Transcripts, speakers and summaries stay.
                """)
    }

    // MARK: Where it may run

    /// The unit tests' host app: nothing here runs there.
    nonisolated static var isTestHost: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    /// Whether this run may ask: never in the unit tests' host; on test data, the empty store and UI test runs
    /// (`-onboardingDone`) only with `-askRecordingCleanup YES` (debug builds).
    static var mayAsk: Bool {
        if isTestHost { return false }
        let defaults = UserDefaults.standard
        let testRun = DataLocation.testFolder != nil || defaults.bool(forKey: "emptyStore")
        #if DEBUG
        if defaults.bool(forKey: "askRecordingCleanup") { return testRun }
        if ProcessInfo.processInfo.arguments.contains("-onboardingDone") { return false }
        #endif
        return !testRun
    }

    // MARK: The plan (no SwiftData)

    /// What one entry says about its files.
    struct EntryFiles: Equatable, Sendable {
        var id: UUID
        var facts: AudioRetention.Facts
        var audioFileName: String?
        var audioFileNames: [String] = []
        var pendingAudioFileName: String?
        var attachments: [String] = []
        var updatedAt: Date = .distantPast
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
    static func plan(
        entries: [EntryFiles], legacy: [LegacyFile] = [], now: Date = Date(), canDelete: (String) -> Bool
    ) -> Plan {
        var blocked = Set<String>()
        var candidates = Set<String>()
        for entry in entries {
            blocked.formUnion(entry.attachments)
            // Its other recordings are never judged by its transcript.
            blocked.formUnion(entry.audioFileNames)
            if let pending = entry.pendingAudioFileName { blocked.insert(pending) }
            guard let name = entry.audioFileName else { continue }
            let settled = now.timeIntervalSince(entry.updatedAt) >= minimumAge
            if settled, AudioRetention.decide(entry.facts, keepAudio: false) == .delete, entry.pendingAudioFileName == nil {
                candidates.insert(name)
            } else {
                blocked.insert(name)
            }
        }
        for record in legacy where !record.isTranscribedCopy { blocked.insert(record.audioFileName) }
        var plan = Plan()
        plan.files = candidates.subtracting(blocked).filter { FileLocations.isPlainName($0) && canDelete($0) }
        for entry in entries {
            if let name = entry.audioFileName, plan.files.contains(name) { plan.entries[entry.id] = [name] }
        }
        plan.legacy = Set(legacy.map(\.audioFileName)).intersection(plan.files)
        return plan
    }

    // MARK: Asking

    /// At launch (both apps, `ProcessingService.resumePending`): the question a while later, once per device, while
    /// "Keep Audio" is off and there is something to delete. Not on the empty store of a failed launch.
    static func start(container: ModelContainer, processing: ProcessingService, defaults: UserDefaults = .standard) {
        self.container = container
        self.processing = processing
        guard task == nil, mayAsk, AppContainer.storeError == nil, !AudioRetention.keepsAudio(defaults),
              !defaults.bool(forKey: askedKey), !defaults.bool(forKey: doneKey) else { return }
        task = Task { @MainActor in
            var delay = launchDelay
            #if DEBUG
            // `-recordingCleanupDelay <s>`: later, for a test that opens a sheet first.
            if defaults.bool(forKey: "askRecordingCleanup") { delay = .seconds(max(defaults.integer(forKey: "recordingCleanupDelay"), 3)) }
            #endif
            try? await Task.sleep(for: delay)
            // Files in iCloud are known once the container was found.
            _ = await AudioStore.remoteStore()
            guard !Task.isCancelled, let count = await count(in: container.mainContext, busy: busy), count > 0 else { return }
            await offer(count, defaults: defaults)
        }
    }

    /// Puts the question up (`RecordingCleanupOffer.asking`) once the screen is free (`canAskNow`: no onboarding,
    /// sheet, alert or recording) and keeps at it until it is answered, in the same session. Shown, the question covers
    /// the screen itself, so `canAskNow` says no until the answer; still free twice in a row while asking, it did not
    /// come up (a sheet opened in the same moment, the view was not ready): it is withdrawn and asked again when free.
    static func offer(_ count: Int, defaults: UserDefaults = .standard, pause: Duration = .seconds(5)) async {
        let offer = RecordingCleanupOffer.shared
        while !Task.isCancelled {
            while !(canAskNow?() ?? false) {
                try? await Task.sleep(for: pause)
                if Task.isCancelled { return }
            }
            guard !AudioRetention.keepsAudio(defaults), !defaults.bool(forKey: askedKey) else { return }
            offer.asking = count
            var free = 0
            while offer.asking != nil, free < 2 {
                try? await Task.sleep(for: pause)
                if Task.isCancelled { return }
                free = (canAskNow?() ?? false) ? free + 1 : 0
            }
            // Answered.
            guard offer.asking != nil else { return }
            offer.asking = nil
            // A moment without it, so the alert sees the change.
            try? await Task.sleep(for: pause)
        }
    }

    private static func busy(_ id: UUID) -> Bool { processing?.stages[id] != nil }

    enum Answer { case delete, keepAudio, notNow }

    /// The user's answer (the question at launch, or "Delete Old Recordings" in Settings).
    static func answer(_ answer: Answer, defaults: UserDefaults = .standard) {
        RecordingCleanupOffer.shared.asking = nil
        defaults.set(true, forKey: askedKey)
        switch answer {
        case .notNow:
            break
        case .keepAudio:
            defaults.set(true, forKey: AudioRetention.keepAudioKey)
        case .delete:
            guard let container, !RecordingCleanupOffer.shared.isRunning else { return }
            RecordingCleanupOffer.shared.isRunning = true
            Task { @MainActor in
                let report = await cleanUp(in: container.mainContext, busy: busy, defaults: defaults)
                print("[audio] cleanup: \(report.deleted.count) recordings deleted, finished: \(report.finished)")
                RecordingCleanupOffer.shared.isRunning = false
                RecordingCleanupOffer.shared.runs += 1
            }
        }
    }

    /// For Settings: how many recordings "Delete Old Recordings" would delete now; 0 while Keep Audio is on.
    static func countForSettings() async -> Int {
        guard let container, !AudioRetention.keepsAudio() else { return 0 }
        return await count(in: container.mainContext, busy: busy) ?? 0
    }

    /// How many recordings a clean-up would delete now; nil when the store could not be read.
    static func count(
        in context: ModelContext, busy: (UUID) -> Bool = { _ in false }, now: Date = Date(),
        canDelete: @escaping @Sendable (String) -> Bool = { AudioRetention.canDelete($0) }
    ) async -> Int? {
        guard let stored = try? fetchAll(context) else { return nil }
        let entries = stored.notes.map { entryFiles($0, busy: busy($0.id)) }
        let names = Set(entries.compactMap(\.audioFileName))
        let deletable = await Task.detached(priority: .utility) { names.filter(canDelete) }.value
        return plan(entries: entries, legacy: stored.meetings.compactMap(legacyFile), now: now, canDelete: deletable.contains).files.count
    }

    // MARK: Running

    struct Report: Equatable {
        var deleted: [String] = []
        /// The pass went through: `doneKey` is set.
        var finished = false
    }

    private static func fetchAll(_ context: ModelContext) throws -> (notes: [Note], meetings: [Meeting]) {
        (try context.fetch(FetchDescriptor<Note>()), try context.fetch(FetchDescriptor<Meeting>()))
    }

    /// One pass, only after the user said so. `busy`: work on the note waits or runs. `keepAudio` is asked before
    /// each step: turned on meanwhile, the pass stops. A store that cannot be read or is empty (a new device still
    /// syncing, a failed launch) deletes nothing and is not marked done.
    static func cleanUp(
        in context: ModelContext,
        busy: (UUID) -> Bool = { _ in false },
        keepAudio: () -> Bool = { AudioRetention.keepsAudio() },
        now: Date = Date(),
        canDelete: @escaping @Sendable (String) -> Bool = { AudioRetention.canDelete($0) },
        delete: (String) -> Void = { AudioStore.delete($0) },
        defaults: UserDefaults = .standard
    ) async -> Report {
        var report = Report()
        guard !keepAudio() else { return report }
        guard let stored = try? fetchAll(context) else {
            print("[audio] cleanup: the store could not be read, nothing deleted")
            return report
        }
        guard !stored.notes.isEmpty || !stored.meetings.isEmpty else { return report }
        let entries = stored.notes.map { entryFiles($0, busy: busy($0.id)) }
        // Where each file is, looked up off the main actor (one look at the disk per name).
        let names = Set(entries.compactMap(\.audioFileName))
        let deletable = await Task.detached(priority: .utility) { names.filter(canDelete) }.value
        let plan = Self.plan(entries: entries, legacy: stored.meetings.compactMap(legacyFile), now: now, canDelete: deletable.contains)

        let all = plan.files.sorted()
        for start in stride(from: 0, to: all.count, by: stepSize) {
            if Task.isCancelled || keepAudio() { return report }
            // Looked at again, fetched again: an entry may have changed or gone while the pass waited.
            guard let current = try? fetchAll(context) else { return report }
            let recheck = Self.plan(
                entries: current.notes.map { entryFiles($0, busy: busy($0.id)) },
                legacy: current.meetings.compactMap(legacyFile), now: now, canDelete: deletable.contains)
            let files = Set(all[start..<min(start + stepSize, all.count)]).intersection(recheck.files)
            guard !files.isEmpty else { continue }
            var undo: [() -> Void] = []
            for note in current.notes where note.audioFileName.map(files.contains) == true {
                let before = note.audioFileName
                undo.append { note.audioFileName = before }
                note.audioFileName = nil
            }
            for meeting in current.meetings where meeting.audioFileName.map(files.contains) == true {
                let before = meeting.audioFileName
                undo.append { meeting.audioFileName = before }
                meeting.audioFileName = nil
            }
            do {
                try context.save()
            } catch {
                // Nothing is deleted and the entries keep their names.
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
            attachments: note.attachmentsData == nil ? [] : note.attachments.map(\.fileName),
            updatedAt: note.updatedAt
        )
    }

    static func legacyFile(_ meeting: Meeting) -> LegacyFile? {
        guard let name = meeting.audioFileName else { return nil }
        let segments = meeting.segmentsData.flatMap { try? JSONDecoder().decode([TranscriptSegment].self, from: $0) } ?? []
        let transcribed = meeting.migrated && meeting.statusRaw == ProcessingStatus.ready.rawValue
            && AudioRetention.hasTranscript(segments) && !AudioRetention.hasWords(meeting.errorMessage)
        return LegacyFile(audioFileName: name, isTranscribedCopy: transcribed)
    }
}

/// The question about the recordings from before, while it is up, for the apps to show it (iPhone and iPad: the
/// alert of `RootView`; Mac: `AppDelegate`), and the clean-up while it runs (Settings).
@MainActor @Observable
final class RecordingCleanupOffer {
    static let shared = RecordingCleanupOffer()

    /// The question is up, with this many recordings.
    var asking: Int?
    var isRunning = false
    /// Clean-ups finished in this run: Settings counts again.
    var runs = 0
}
