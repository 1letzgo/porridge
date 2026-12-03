import SwiftData
import XCTest
@testable import Porridge

/// Recordings are deleted after their transcript unless Keep Audio is on, never when that is unsafe and never a copy
/// in iCloud by themselves; the recordings from before go only once the user said so (`AudioRetention`,
/// `RecordingCleanup`). Files are names only here (the deleting is a closure), or folders of the test's own: never
/// the app's folders, never iCloud.
@MainActor
final class AudioRetentionTests: XCTestCase {
    private typealias Facts = AudioRetention.Facts

    private let ready = Facts(status: .ready, hasTranscript: true)
    private struct SaveFailed: Error {}
    private let old = Date().addingTimeInterval(-2 * RecordingCleanup.minimumAge)

    private func transcript(_ text: String = "Hello there") -> [TranscriptSegment] {
        [TranscriptSegment(speakerId: nil, start: 0, end: 2, text: text)]
    }

    private func meeting(_ audio: String?, in context: ModelContext, transcribed: Bool = true) -> Note {
        let note = Note()
        note.audioFileName = audio
        note.segments = transcribed ? transcript() : []
        context.insert(note)
        return note
    }

    private func suite() -> UserDefaults {
        let name = "AudioRetentionTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    /// A folder on this device and a stand-in for the iCloud container, both the test's own.
    private struct Folders {
        let root: URL
        let locations: FileLocations

        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("AudioRetentionTests-\(UUID().uuidString)", isDirectory: true)
            let local = root.appendingPathComponent("local", isDirectory: true)
            let cloud = root.appendingPathComponent("cloud", isDirectory: true)
            for folder in [local, cloud.appendingPathComponent("Recordings"), cloud.appendingPathComponent("Attachments")] {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            locations = FileLocations(local: local, cloud: cloud)
        }

        func here(_ name: String) throws -> String {
            try Data("audio".utf8).write(to: locations.localURL(for: name))
            return name
        }

        func inCloud(_ name: String) throws -> String {
            try Data("audio".utf8).write(to: locations.cloudURL(for: name, kind: .recording)!)
            return name
        }

        func exists(_ name: String) -> Bool { locations.state(of: name, kind: .recording) != .missing }

        /// What `AudioRetention.canDeleteAfterTranscript` asks, on these folders.
        func canDeleteByItself(_ name: String) -> Bool {
            AudioRetention.isAutoDeletable(locations.state(of: name, kind: .recording), inCloud: locations.hasCloudCopy(of: name))
        }

        func deleteHere(_ name: String) { try? FileManager.default.removeItem(at: locations.localURL(for: name)) }

        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    // MARK: - Deciding

    func testAReadyTranscriptLetsTheRecordingGo() {
        XCTAssertEqual(AudioRetention.decide(ready, keepAudio: false), .delete)
    }

    func testEveryUnsafeStateKeepsTheRecording() {
        var facts = ready
        XCTAssertEqual(AudioRetention.decide(facts, keepAudio: true), .keep(.keepAudioOn), "Keep Audio on")
        for status in [ProcessingStatus.failed, .recorded, .transcribing] {
            facts = ready
            facts.status = status
            XCTAssertEqual(AudioRetention.decide(facts, keepAudio: false), .keep(.notReady), "\(status): Try Again needs it")
        }
        facts = ready
        facts.hasTranscript = false
        XCTAssertEqual(AudioRetention.decide(facts, keepAudio: false), .keep(.noTranscript), "No speech was detected")
        facts = ready
        facts.hasError = true
        XCTAssertEqual(AudioRetention.decide(facts, keepAudio: false), .keep(.hasError), "speaker detection failed")
        facts = ready
        facts.hasPendingPart = true
        XCTAssertEqual(AudioRetention.decide(facts, keepAudio: false), .keep(.pendingPart))
        facts = ready
        facts.hasMoreWork = true
        XCTAssertEqual(AudioRetention.decide(facts, keepAudio: false), .keep(.moreWork), "another transcription waits")
        facts = ready
        facts.isSaved = false
        XCTAssertEqual(AudioRetention.decide(facts, keepAudio: false), .keep(.notSaved), "the transcript was not stored")
        facts = ready
        facts.isSharedCopy = true
        XCTAssertEqual(AudioRetention.decide(facts, keepAudio: false), .keep(.sharedCopy))
    }

    func testTheFactsOfANote() throws {
        let context = try TestStore.context()
        let note = meeting("a.m4a", in: context)
        XCTAssertEqual(AudioRetention.facts(of: note), ready)
        note.segments = [TranscriptSegment(start: 0, end: 1, text: "  ")]
        XCTAssertFalse(AudioRetention.facts(of: note).hasTranscript, "only blanks is no transcript")
        note.errorMessage = "Speaker detection failed: no model"
        XCTAssertTrue(AudioRetention.facts(of: note).hasError)
        let typed = Note()
        typed.text = "Dictated words"
        XCTAssertTrue(AudioRetention.facts(of: typed).hasTranscript, "a dictation's transcript is the note's text")
    }

    // MARK: - A: by itself only from this device, never a copy in iCloud

    func testByItselfOnlyAFileHereThatICloudHasNoCopyOf() {
        let url = URL(fileURLWithPath: "/x")
        XCTAssertTrue(AudioRetention.isAutoDeletable(.local(url), inCloud: false))
        XCTAssertFalse(AudioRetention.isAutoDeletable(.local(url), inCloud: true), "also in iCloud: stays")
        XCTAssertFalse(AudioRetention.isAutoDeletable(.local(url), inCloud: nil), "not known yet: stays")
        XCTAssertFalse(AudioRetention.isAutoDeletable(.downloaded(url), inCloud: true))
        XCTAssertFalse(AudioRetention.isAutoDeletable(.inCloud(url), inCloud: true))
        XCTAssertFalse(AudioRetention.isAutoDeletable(.missing, inCloud: false))
    }

    func testTheCleanUpCanReachICloudOnlyWithSyncOn() {
        let url = URL(fileURLWithPath: "/x")
        XCTAssertTrue(AudioRetention.canDelete(.local(url), syncing: false))
        XCTAssertTrue(AudioRetention.canDelete(.downloaded(url), syncing: true))
        XCTAssertFalse(AudioRetention.canDelete(.inCloud(url), syncing: false), "with sync off iCloud copies are only read")
        XCTAssertFalse(AudioRetention.canDelete(.missing, syncing: true), "on another device: that device deletes it")
    }

    /// Mixed Keep Audio: this device has it off, another one keeps the recording in iCloud. After a transcript here
    /// (Transcribe Again) the copy in iCloud stays, and the note keeps naming it.
    func testATranscriptNeverDeletesTheCopyInICloud() throws {
        let folders = try Folders()
        defer { folders.remove() }
        let context = try TestStore.context()
        let cloudOnly = meeting(try folders.inCloud("cloud.m4a"), in: context)
        let both = meeting(try folders.here("both.m4a"), in: context)
        _ = try folders.inCloud("both.m4a")
        let defaults = suite()
        for note in [cloudOnly, both] {
            let gone = AudioRetention.releaseAfterTranscript(
                note, facts: AudioRetention.facts(of: note), keepAudio: false, canDelete: folders.canDeleteByItself,
                save: {}, delete: folders.deleteHere, defaults: defaults)
            XCTAssertEqual(gone, [])
        }
        XCTAssertEqual(cloudOnly.audioFileName, "cloud.m4a")
        XCTAssertEqual(both.audioFileName, "both.m4a")
        XCTAssertTrue(folders.locations.hasCloudCopy(of: "cloud.m4a"))
        XCTAssertTrue(folders.locations.hasCloudCopy(of: "both.m4a"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folders.locations.localURL(for: "both.m4a").path))
    }

    func testAfterATranscriptTheRecordingHereGoesOnceStored() throws {
        let folders = try Folders()
        defer { folders.remove() }
        let context = try TestStore.context()
        let note = meeting(try folders.here("a.m4a"), in: context)
        note.audioFileNames = [try folders.here("dictation.m4a")]
        var events: [String] = []
        let gone = AudioRetention.releaseAfterTranscript(
            note, facts: AudioRetention.facts(of: note), keepAudio: false, canDelete: folders.canDeleteByItself,
            save: { events.append("save") }, delete: { events.append("delete \($0)"); folders.deleteHere($0) }, defaults: suite())
        XCTAssertEqual(gone, ["a.m4a"])
        XCTAssertEqual(events, ["save", "delete a.m4a"], "stored first, then deleted")
        XCTAssertNil(note.audioFileName)
        XCTAssertFalse(folders.exists("a.m4a"))
        XCTAssertEqual(note.audioFileNames, ["dictation.m4a"], "its other recordings are not judged by its transcript")
        XCTAssertTrue(folders.exists("dictation.m4a"))
        XCTAssertTrue(note.isRecording, "still a meeting: its transcript is there")
    }

    func testAFailedSaveKeepsNameAndFile() throws {
        let context = try TestStore.context()
        let note = meeting("a.m4a", in: context)
        var deleted: [String] = []
        let defaults = suite()
        let gone = AudioRetention.releaseAfterTranscript(
            note, facts: AudioRetention.facts(of: note), keepAudio: false, canDelete: { _ in true },
            save: { throw SaveFailed() }, delete: { deleted.append($0) }, defaults: defaults)
        XCTAssertEqual(gone, [])
        XCTAssertEqual(deleted, [])
        XCTAssertEqual(note.audioFileName, "a.m4a")
        XCTAssertNil(defaults.stringArray(forKey: AudioRetention.pendingDeletesKey), "nothing left noted")
    }

    func testNothingGoesWhenUnsafeOrKept() throws {
        let context = try TestStore.context()
        var deleted: [String] = []
        let failed = meeting("failed.m4a", in: context)
        failed.status = .failed
        let empty = meeting("empty.m4a", in: context, transcribed: false)
        let speakers = meeting("speakers.m4a", in: context)
        speakers.errorMessage = "Speaker detection failed: x"
        let pending = meeting("pending.m4a", in: context)
        pending.pendingAudioFileName = "part.m4a"
        let kept = meeting("kept.m4a", in: context)
        for (note, keep, work, saved) in [
            (failed, false, false, true), (empty, false, false, true), (speakers, false, false, true),
            (pending, false, false, true), (kept, true, false, true), (kept, false, true, true), (kept, false, false, false),
        ] {
            AudioRetention.releaseAfterTranscript(
                note, facts: AudioRetention.facts(of: note, hasMoreWork: work, isSaved: saved), keepAudio: keep,
                canDelete: { _ in true }, save: {}, delete: { deleted.append($0) }, defaults: suite())
        }
        XCTAssertEqual(deleted, [])
        XCTAssertEqual([failed, empty, speakers, pending, kept].map(\.audioFileName), ["failed.m4a", "empty.m4a", "speakers.m4a", "pending.m4a", "kept.m4a"])
    }

    // MARK: - G: a crash between the save and the deleting

    func testADeletingCutShortIsFinishedAtTheNextLaunch() {
        let defaults = suite()
        defaults.set(["saved.m4a", "unsaved.m4a", "elsewhere.m4a"], forKey: AudioRetention.pendingDeletesKey)
        var deleted: [String] = []
        let done = AudioRetention.finishInterruptedDeletes(
            referenced: ["unsaved.m4a"], canDelete: { $0 != "elsewhere.m4a" }, delete: { deleted.append($0) }, defaults: defaults)
        XCTAssertEqual(done, ["saved.m4a"], "no entry names it any more: the save went through")
        XCTAssertEqual(deleted, ["saved.m4a"])
        XCTAssertNil(defaults.stringArray(forKey: AudioRetention.pendingDeletesKey))
    }

    // MARK: - C: Continue Recording, each recording by itself (the path of `processContinuation`)

    private func part(_ name: String, words: String? = "And one more thing", error: String? = nil) -> Note {
        let part = Note()
        part.audioFileName = name
        part.segments = words.map { [TranscriptSegment(start: 0, end: 3, text: $0)] } ?? []
        part.errorMessage = error
        part.status = .ready
        return part
    }

    func testAPartWithWordsAndTheMeetingsFileHereBothGo() async throws {
        let folders = try Folders()
        defer { folders.remove() }
        let context = try TestStore.context()
        let base = meeting(try folders.here("base.m4a"), in: context)
        base.duration = 2
        base.pendingAudioFileName = try folders.here("part.m4a")
        try context.save()
        let deleted = try await ProcessingService.finishContinuation(
            part("part.m4a"), of: base, baseReleasable: AudioRetention.isReleasable(base), keepAudio: false,
            canDelete: folders.canDeleteByItself, save: { try context.save() }, delete: folders.deleteHere, defaults: suite())
        XCTAssertEqual(Set(deleted), ["base.m4a", "part.m4a"])
        XCTAssertFalse(folders.exists("base.m4a"))
        XCTAssertFalse(folders.exists("part.m4a"))
        XCTAssertNil(base.audioFileName)
        XCTAssertEqual(base.audioFileNames, [])
        XCTAssertNil(base.pendingAudioFileName)
        XCTAssertEqual(base.segments.map(\.text), ["Hello there", "And one more thing"])
        XCTAssertEqual(base.segments.last?.start, 2, "the part starts where the meeting ended")
    }

    func testAPartWithoutWordsKeepsBothRecordings() async throws {
        let folders = try Folders()
        defer { folders.remove() }
        let context = try TestStore.context()
        let base = meeting(try folders.here("base.m4a"), in: context)
        _ = try folders.here("part.m4a")
        try context.save()
        let deleted = try await ProcessingService.finishContinuation(
            part("part.m4a", words: nil), of: base, baseReleasable: AudioRetention.isReleasable(base), keepAudio: false,
            canDelete: folders.canDeleteByItself, save: { try context.save() }, delete: folders.deleteHere, defaults: suite())
        XCTAssertEqual(deleted, [], "the joined transcript has words, the part has none: Transcribe Again needs it")
        XCTAssertTrue(folders.exists("base.m4a"))
        XCTAssertTrue(folders.exists("part.m4a"))
        XCTAssertEqual(Set([base.audioFileName].compactMap { $0 } + base.audioFileNames), ["base.m4a", "part.m4a"])
    }

    func testAMeetingWithoutItsFileKeepsAPartWithoutWords() async throws {
        let folders = try Folders()
        defer { folders.remove() }
        let context = try TestStore.context()
        let base = meeting(nil, in: context)
        _ = try folders.here("part.m4a")
        try context.save()
        let deleted = try await ProcessingService.finishContinuation(
            part("part.m4a", words: " "), of: base, baseReleasable: AudioRetention.isReleasable(base), keepAudio: false,
            canDelete: folders.canDeleteByItself, save: { try context.save() }, delete: folders.deleteHere, defaults: suite())
        XCTAssertEqual(deleted, [])
        XCTAssertTrue(folders.exists("part.m4a"))
        XCTAssertEqual(base.audioFileNames, ["part.m4a"], "named, never judged by the meeting's words")
    }

    func testAMeetingWithoutItsFileLetsAPartWithWordsGo() async throws {
        let folders = try Folders()
        defer { folders.remove() }
        let context = try TestStore.context()
        let base = meeting(nil, in: context)
        _ = try folders.here("part.m4a")
        try context.save()
        let deleted = try await ProcessingService.finishContinuation(
            part("part.m4a"), of: base, baseReleasable: AudioRetention.isReleasable(base), keepAudio: false,
            canDelete: folders.canDeleteByItself, save: { try context.save() }, delete: folders.deleteHere, defaults: suite())
        XCTAssertEqual(deleted, ["part.m4a"])
        XCTAssertFalse(folders.exists("part.m4a"))
        XCTAssertEqual(base.audioFileNames, [])
    }

    func testAnErrorOfTheMeetingOrThePartKeepsTheRecordings() async throws {
        let folders = try Folders()
        defer { folders.remove() }
        let context = try TestStore.context()
        let base = meeting(try folders.here("base.m4a"), in: context)
        base.errorMessage = "Speaker detection failed: no model"
        _ = try folders.here("part.m4a")
        try context.save()
        // Decided before the run clears the error for the waiting card, as `processContinuation` does.
        let baseReleasable = AudioRetention.isReleasable(base)
        XCTAssertFalse(baseReleasable)
        let deleted = try await ProcessingService.finishContinuation(
            part("part.m4a"), of: base, baseReleasable: baseReleasable, keepAudio: false,
            canDelete: folders.canDeleteByItself, save: { try context.save() }, delete: folders.deleteHere, defaults: suite())
        XCTAssertEqual(deleted, [])
        XCTAssertTrue(folders.exists("base.m4a"))
        XCTAssertEqual(base.errorMessage, "Speaker detection failed: no model", "Detect Speakers Again still offered")

        let other = meeting(nil, in: context)
        _ = try folders.here("part2.m4a")
        let failedPart = try await ProcessingService.finishContinuation(
            part("part2.m4a", error: "Speaker detection failed: x"), of: other, baseReleasable: true, keepAudio: false,
            canDelete: folders.canDeleteByItself, save: { try context.save() }, delete: folders.deleteHere, defaults: suite())
        XCTAssertEqual(failedPart, [])
        XCTAssertTrue(folders.exists("part2.m4a"))
        XCTAssertEqual(other.audioFileNames, ["part2.m4a"])
    }

    func testContinuingKeepsACopyInICloud() async throws {
        let folders = try Folders()
        defer { folders.remove() }
        let context = try TestStore.context()
        let base = meeting(try folders.inCloud("base.m4a"), in: context)
        _ = try folders.here("part.m4a")
        try context.save()
        let deleted = try await ProcessingService.finishContinuation(
            part("part.m4a"), of: base, baseReleasable: true, keepAudio: false,
            canDelete: folders.canDeleteByItself, save: { try context.save() }, delete: folders.deleteHere, defaults: suite())
        XCTAssertEqual(deleted, ["part.m4a"])
        XCTAssertTrue(folders.locations.hasCloudCopy(of: "base.m4a"))
        XCTAssertEqual(base.audioFileNames, ["base.m4a"], "in iCloud: stays named")
    }

    // MARK: - Merge

    func testMergingWithoutKeepAudioDeletesWhatIsHereOnlyAfterStoring() async throws {
        let context = try TestStore.context()
        let base = meeting("one.m4a", in: context)
        let other = meeting("two.m4a", in: context)
        let elsewhere = meeting("three.m4a", in: context)
        other.createdAt = base.createdAt.addingTimeInterval(60)
        elsewhere.createdAt = base.createdAt.addingTimeInterval(120)
        try context.save()
        var deleted: [String] = []
        try await NoteMerger.merge(
            [other, elsewhere], into: base, context: context, keepAudio: false,
            canDelete: { $0 != "three.m4a" }, delete: { deleted.append($0) }, defaults: suite())
        XCTAssertEqual(Set(deleted), ["one.m4a", "two.m4a"])
        XCTAssertNil(base.audioFileName)
        XCTAssertEqual(base.audioFileNames, ["three.m4a"], "not here only: stays named")
        XCTAssertEqual(base.segments.count, 3)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Note>()), 1)
    }

    func testMergingKeepsEverythingWhenOneRecordingIsStillNeeded() async throws {
        for setUp in [
            { (note: Note) in note.errorMessage = "Speaker detection failed: x" },
            { (note: Note) in note.shareCopyToken = "token" },
            { (note: Note) in note.segments = [] },
            { (note: Note) in note.errorMessage = AudioRetention.liveTranscriptOnly },
        ] {
            let context = try TestStore.context()
            let base = meeting("\(UUID().uuidString).m4a", in: context)
            let other = meeting("\(UUID().uuidString).m4a", in: context)
            other.createdAt = base.createdAt.addingTimeInterval(60)
            setUp(other)
            try context.save()
            XCTAssertNotEqual(AudioRetention.mergeWarning([base, other], keepAudio: false),
                              "Keep Audio is off: the recordings are deleted and the merged meeting has no audio.")
            var deleted: [String] = []
            try await NoteMerger.merge([other], into: base, context: context, keepAudio: false,
                                       canDelete: { _ in true }, delete: { deleted.append($0) }, defaults: suite())
            XCTAssertEqual(deleted, [])
            XCTAssertEqual(base.audioFileNames.count, 2, "not here: kept with the note, as before")
        }
    }

    func testMergingWithKeepAudioDeletesNothingItCannotJoin() async throws {
        let context = try TestStore.context()
        let base = meeting("\(UUID().uuidString).m4a", in: context)
        let other = meeting("\(UUID().uuidString).m4a", in: context)
        other.createdAt = base.createdAt.addingTimeInterval(60)
        try context.save()
        var deleted: [String] = []
        try await NoteMerger.merge([other], into: base, context: context, keepAudio: true, delete: { deleted.append($0) }, defaults: suite())
        XCTAssertEqual(deleted, [])
        XCTAssertEqual(base.audioFileNames.count, 2)
    }

    func testTheMergeWarningSaysWhatBecomesOfTheAudio() throws {
        let context = try TestStore.context()
        let one = meeting("\(UUID().uuidString).m4a", in: context)
        let two = meeting(nil, in: context)
        XCTAssertEqual(AudioRetention.mergeWarning([one, two], keepAudio: false), "Keep Audio is off: the recordings are deleted and the merged meeting has no audio.")
        XCTAssertEqual(AudioRetention.mergeWarning([one, two], keepAudio: true), "Some recordings are not on this device or in iCloud. The merged meeting will have no audio.")
        one.audioFileName = nil
        XCTAssertNil(AudioRetention.mergeWarning([one, two], keepAudio: false), "no audio, nothing to say")
    }

    // MARK: - E: only the live transcript

    func testAMeetingLetGoWithItsLiveTranscriptKeepsItsRecording() throws {
        // The context `ProcessingService` works in, so the note seen here is the one it changes.
        let store = try TestStore.context()
        let context = store.container.mainContext
        let note = meeting(AudioStore.newFileName(), in: context)
        note.status = .transcribing
        note.updatedAt = Date().addingTimeInterval(-StuckWork.foreignGrace - 60)
        try context.save()
        ProcessingService(container: context.container).resumePending()
        XCTAssertEqual(note.status, .ready)
        XCTAssertEqual(note.errorMessage, AudioRetention.liveTranscriptOnly)
        XCTAssertEqual(AudioRetention.decide(AudioRetention.facts(of: note), keepAudio: false), .keep(.hasError))
        let entry = RecordingCleanup.entryFiles(note, busy: false)
        XCTAssertTrue(RecordingCleanup.plan(entries: [entry], now: Date().addingTimeInterval(30 * 86_400)) { _ in true }.isEmpty)
    }

    // MARK: - The recordings from before

    func testThePlanTakesOnlySettledTranscribedRecordingsNobodyElseNeeds() {
        func entry(_ audio: String?, _ facts: Facts? = nil, extra: [String] = [], pending: String? = nil, attachments: [String] = [], updated: Date? = nil) -> RecordingCleanup.EntryFiles {
            RecordingCleanup.EntryFiles(
                id: UUID(), facts: facts ?? ready, audioFileName: audio, audioFileNames: extra,
                pendingAudioFileName: pending, attachments: attachments, updatedAt: updated ?? old)
        }
        var failed = ready
        failed.status = .failed
        var copy = ready
        copy.isSharedCopy = true
        var waits = ready
        waits.hasPendingPart = true
        let done = entry("done.m4a", extra: ["dict.m4a"])
        let entries = [
            done,
            entry("failed.m4a", failed),
            entry("same.m4a"), entry("same.m4a", failed),
            entry("attached.m4a"), entry(nil, attachments: ["attached.m4a", "photo.jpg"]),
            entry("waits.m4a", waits, pending: "part.m4a"), entry("odd.m4a", pending: "odd-part.m4a"), entry("part.m4a"),
            entry("copy.m4a", copy),
            entry("elsewhere.m4a"),
            entry("fresh.m4a", updated: Date()),
            entry("extra.m4a"), entry(nil, extra: ["extra.m4a"]),
        ]
        let legacy = [
            RecordingCleanup.LegacyFile(audioFileName: "done.m4a", isTranscribedCopy: true),
            RecordingCleanup.LegacyFile(audioFileName: "only-legacy.m4a", isTranscribedCopy: false),
        ]
        let plan = RecordingCleanup.plan(entries: entries, legacy: legacy) { $0 != "elsewhere.m4a" }
        XCTAssertEqual(plan.files, ["done.m4a"], "fresh: changed within a day; dict and extra: other recordings of a note")
        XCTAssertEqual(plan.entries, [done.id: ["done.m4a"]])
        XCTAssertEqual(plan.legacy, ["done.m4a"])
        XCTAssertTrue(RecordingCleanup.plan(entries: [entry("x.m4a")], legacy: [.init(audioFileName: "x.m4a", isTranscribedCopy: false)]) { _ in true }.isEmpty,
                      "a former meeting record that was not copied keeps the file")
    }

    func testTheCleanUpDeletesOnceAndOnlyWhatIsSafe() async throws {
        let context = try TestStore.context()
        let done = meeting("done.m4a", in: context)
        done.audioFileNames = ["done-part.m4a"]
        let failed = meeting("failed.m4a", in: context)
        failed.status = .failed
        let empty = meeting("empty.m4a", in: context, transcribed: false)
        let speakers = meeting("speakers.m4a", in: context)
        speakers.errorMessage = "Speaker detection failed: x"
        let busy = meeting("busy.m4a", in: context)
        let fresh = meeting("fresh.m4a", in: context)
        let attached = Note()
        attached.text = "A note with a photo"
        attached.attachments = [Attachment(fileName: "photo.jpg", name: "Photo.jpg", kindRaw: "image")]
        context.insert(attached)
        let typed = Note()
        typed.text = "Dictated words"
        typed.audioFileNames = ["typed.m4a"]
        context.insert(typed)
        let legacy = Meeting()
        legacy.audioFileName = "done.m4a"
        legacy.migrated = true
        legacy.statusRaw = ProcessingStatus.ready.rawValue
        legacy.segmentsData = try JSONEncoder().encode(transcript())
        context.insert(legacy)
        for note in [done, failed, empty, speakers, busy, attached, typed] { note.updatedAt = old }
        fresh.updatedAt = Date()
        try context.save()

        let defaults = suite()
        var deleted: [String] = []
        let report = await RecordingCleanup.cleanUp(
            in: context, busy: { $0 == busy.id }, keepAudio: { false }, canDelete: { _ in true },
            delete: { deleted.append($0) }, defaults: defaults)
        XCTAssertTrue(report.finished)
        XCTAssertTrue(defaults.bool(forKey: RecordingCleanup.doneKey))
        XCTAssertEqual(deleted, ["done.m4a"])
        XCTAssertNil(done.audioFileName)
        XCTAssertNil(legacy.audioFileName)
        XCTAssertEqual(done.audioFileNames, ["done-part.m4a"], "other recordings stay")
        XCTAssertEqual(typed.audioFileNames, ["typed.m4a"])
        XCTAssertEqual(done.segments.map(\.text), ["Hello there"], "the transcript stays")
        XCTAssertEqual([failed, empty, speakers, busy, fresh].map(\.audioFileName), ["failed.m4a", "empty.m4a", "speakers.m4a", "busy.m4a", "fresh.m4a"])
        XCTAssertEqual(attached.attachments.map(\.fileName), ["photo.jpg"], "attachments are never touched")

        deleted = []
        let again = await RecordingCleanup.cleanUp(
            in: context, busy: { $0 == busy.id }, keepAudio: { false }, canDelete: { _ in true },
            delete: { deleted.append($0) }, defaults: defaults)
        XCTAssertTrue(again.finished)
        XCTAssertEqual(deleted, [], "again: nothing more to do")
    }

    func testAnEmptyStoreIsNotMarkedDone() async throws {
        let context = try TestStore.context()
        let defaults = suite()
        var deleted: [String] = []
        let report = await RecordingCleanup.cleanUp(
            in: context, keepAudio: { false }, canDelete: { _ in true }, delete: { deleted.append($0) }, defaults: defaults)
        XCTAssertFalse(report.finished)
        XCTAssertFalse(defaults.bool(forKey: RecordingCleanup.doneKey), "a new device still syncing asks again later")
        XCTAssertEqual(deleted, [])
    }

    func testTheCleanUpDoesNothingWithKeepAudio() async throws {
        let context = try TestStore.context()
        let done = meeting("done.m4a", in: context)
        done.updatedAt = old
        try context.save()
        let defaults = suite()
        var deleted: [String] = []
        let report = await RecordingCleanup.cleanUp(
            in: context, keepAudio: { true }, canDelete: { _ in true }, delete: { deleted.append($0) }, defaults: defaults)
        XCTAssertFalse(report.finished)
        XCTAssertFalse(defaults.bool(forKey: RecordingCleanup.doneKey))
        XCTAssertEqual(deleted, [])
        XCTAssertEqual(done.audioFileName, "done.m4a")
    }

    func testTheCountIsWhatTheCleanUpWouldDelete() async throws {
        let context = try TestStore.context()
        let done = meeting("done.m4a", in: context)
        done.updatedAt = old
        _ = meeting("fresh.m4a", in: context)
        try context.save()
        let count = await RecordingCleanup.count(in: context, canDelete: { _ in true })
        XCTAssertEqual(count, 1)
        XCTAssertEqual(RecordingCleanup.message(count: 2), "Porridge no longer keeps recordings once they are transcribed. Delete the 2 transcribed recordings from this device and from iCloud? They are removed from all your devices and cannot be restored. Transcripts, speakers and summaries stay.")
    }

    // MARK: - A, F: nothing without the user's word, nothing in the tests' host

    func testWithoutAnAnswerNothingIsDeletedAndTheTestHostIsNeverAsked() throws {
        XCTAssertTrue(RecordingCleanup.isTestHost)
        XCTAssertFalse(RecordingCleanup.mayAsk, "never in the unit tests' host")
        let store = try TestStore.context()
        let context = store.container.mainContext
        let done = meeting(AudioStore.newFileName(), in: context)
        done.updatedAt = old
        try context.save()
        let name = done.audioFileName
        ProcessingService(container: context.container).resumePending()
        XCTAssertEqual(done.audioFileName, name, "launch deletes nothing")
        XCTAssertNil(RecordingCleanupOffer.shared.asking)
    }

    func testTheAnswersOtherThanDeleteDeleteNothing() {
        let defaults = suite()
        RecordingCleanup.answer(.keepAudio, defaults: defaults)
        XCTAssertTrue(AudioRetention.keepsAudio(defaults), "Keep Audio on This Device turns it on")
        XCTAssertTrue(defaults.bool(forKey: RecordingCleanup.askedKey))
        XCTAssertFalse(defaults.bool(forKey: RecordingCleanup.doneKey))
        let later = suite()
        RecordingCleanup.answer(.notNow, defaults: later)
        XCTAssertTrue(later.bool(forKey: RecordingCleanup.askedKey), "not asked again by itself")
        XCTAssertFalse(AudioRetention.keepsAudio(later))
        XCTAssertFalse(RecordingCleanupOffer.shared.isRunning)
    }

    /// Test session, 2026-12-03: with a sheet open when the question was due it never came, not after the sheet either.
    func testTheQuestionWaitsForAFreeScreenAndIsAskedAgainUntilItComesUp() async throws {
        let defaults = suite()
        let offer = RecordingCleanupOffer.shared
        let before = RecordingCleanup.canAskNow
        defer { RecordingCleanup.canAskNow = before; offer.asking = nil }
        var free = false
        RecordingCleanup.canAskNow = { free }
        func until(_ condition: @escaping () -> Bool) async -> Bool {
            for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
            return condition()
        }
        let task = Task { await RecordingCleanup.offer(3, defaults: defaults, pause: .milliseconds(20)) }

        try await Task.sleep(for: .milliseconds(150))
        XCTAssertNil(offer.asking, "asked over a sheet")
        free = true
        let asked = await until { offer.asking == 3 }
        XCTAssertTrue(asked, "not asked once the sheet was closed")
        // The screen stays free: the question did not come up. Withdrawn, then asked again.
        let withdrawn = await until { offer.asking == nil }
        XCTAssertTrue(withdrawn, "a question that did not come up is never asked again")
        let again = await until { offer.asking == 3 }
        XCTAssertTrue(again, "not asked again")
        // Up now (it covers the screen): it stays until answered.
        free = false
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(offer.asking, 3, "withdrawn while shown")
        RecordingCleanup.answer(.notNow, defaults: defaults)
        await task.value
        XCTAssertNil(offer.asking)
        free = true
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNil(offer.asking, "asked again after the answer")
    }

    // MARK: - Words

    func testDeleteRecordingSaysWhereTheRecordingIs() {
        let url = URL(fileURLWithPath: "/x")
        XCTAssertEqual(AudioStore.deleteRecordingMessage(state: .local(url), syncing: true),
                       "The recording is removed from this device. Transcript, speakers and summary stay.")
        XCTAssertEqual(AudioStore.deleteRecordingMessage(state: .downloaded(url), syncing: true),
                       "The recording is removed from iCloud and all your devices. Transcript, speakers and summary stay.")
        XCTAssertEqual(AudioStore.deleteRecordingMessage(state: .inCloud(url), syncing: false),
                       "The recording is removed from this device. Transcript, speakers and summary stay.")
    }
}
