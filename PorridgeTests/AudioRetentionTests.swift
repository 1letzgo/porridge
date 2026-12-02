import SwiftData
import XCTest
@testable import Porridge

/// Recordings are deleted after their transcript unless Keep Audio is on, never when that is unsafe; the recordings
/// from before go once per device (`AudioRetention`, `RecordingCleanup`). Files are names only here (the deleting is
/// a closure), or folders of the test's own: never the app's folders, never iCloud.
@MainActor
final class AudioRetentionTests: XCTestCase {
    private typealias Facts = AudioRetention.Facts

    private let ready = Facts(status: .ready, hasTranscript: true)
    private struct SaveFailed: Error {}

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

    func testOnlyFilesThisDeviceCanReachAreDeletable() {
        let url = URL(fileURLWithPath: "/x")
        XCTAssertTrue(AudioRetention.canDelete(.local(url), syncing: false))
        XCTAssertTrue(AudioRetention.canDelete(.downloaded(url), syncing: true))
        XCTAssertFalse(AudioRetention.canDelete(.inCloud(url), syncing: false), "with sync off iCloud copies are only read")
        XCTAssertFalse(AudioRetention.canDelete(.missing, syncing: true), "on another device: that device deletes it")
    }

    // MARK: - After a transcript

    func testAfterATranscriptTheRecordingGoesOnceStored() throws {
        let context = try TestStore.context()
        let note = meeting("a.m4a", in: context)
        note.audioFileNames = ["dictation.m4a", "elsewhere.m4a"]
        var deleted: [String] = []
        var saves = 0
        let gone = AudioRetention.releaseAfterTranscript(
            note, facts: AudioRetention.facts(of: note), keepAudio: false, canDelete: { $0 != "elsewhere.m4a" },
            save: { saves += 1 }, delete: { deleted.append($0) })
        XCTAssertEqual(gone, ["a.m4a", "dictation.m4a"])
        XCTAssertEqual(deleted, gone)
        XCTAssertEqual(saves, 1)
        XCTAssertNil(note.audioFileName)
        XCTAssertEqual(note.audioFileNames, ["elsewhere.m4a"], "a recording on another device stays named")
        XCTAssertTrue(note.isRecording, "still a meeting: its transcript is there")
        XCTAssertFalse(note.hasLocalAudio)
    }

    func testAFailedSaveKeepsNamesAndFiles() throws {
        let context = try TestStore.context()
        let note = meeting("a.m4a", in: context)
        var deleted: [String] = []
        let gone = AudioRetention.releaseAfterTranscript(
            note, facts: AudioRetention.facts(of: note), keepAudio: false, canDelete: { _ in true },
            save: { throw SaveFailed() }, delete: { deleted.append($0) })
        XCTAssertEqual(gone, [])
        XCTAssertEqual(deleted, [])
        XCTAssertEqual(note.audioFileName, "a.m4a")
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
                canDelete: { _ in true }, save: {}, delete: { deleted.append($0) })
        }
        XCTAssertEqual(deleted, [])
        XCTAssertEqual([failed, empty, speakers, pending, kept].map(\.audioFileName), ["failed.m4a", "empty.m4a", "speakers.m4a", "pending.m4a", "kept.m4a"])
    }

    // MARK: - Continue Recording and Merge

    func testAPartRecordedLaterJoinsWithoutAudio() async throws {
        let context = try TestStore.context()
        let base = meeting("base.m4a", in: context)
        base.duration = 2
        let part = Note()
        part.audioFileName = "part.m4a"
        part.segments = [TranscriptSegment(start: 0, end: 3, text: "And one more thing")]
        let obsolete = try await NoteMerger.append(part, to: base, keepAudio: false, canDelete: { _ in true })
        XCTAssertEqual(Set(obsolete), ["base.m4a", "part.m4a"], "deleted once the meeting is stored")
        XCTAssertNil(base.audioFileName, "no joined audio")
        XCTAssertEqual(base.audioFileNames, [])
        XCTAssertEqual(base.segments.map(\.text), ["Hello there", "And one more thing"])
        XCTAssertEqual(base.segments.last?.start, 2, "the part starts where the meeting ended")
        XCTAssertEqual(base.status, .ready)
    }

    func testAPartWithoutWordsKeepsItsRecording() async throws {
        let context = try TestStore.context()
        let base = meeting("base.m4a", in: context)
        let part = Note()
        part.audioFileName = "part.m4a"
        let obsolete = try await NoteMerger.append(part, to: base, keepAudio: false, canDelete: { _ in true })
        XCTAssertEqual(obsolete, [])
        XCTAssertEqual(Set(base.audioFileNames), ["base.m4a", "part.m4a"], "kept with the meeting, as before")
    }

    func testMergingWithoutKeepAudioDeletesTheTranscribedRecordingsAfterStoring() async throws {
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
            canDelete: { $0 != "three.m4a" }, delete: { deleted.append($0) })
        XCTAssertEqual(Set(deleted), ["one.m4a", "two.m4a"])
        XCTAssertNil(base.audioFileName)
        XCTAssertEqual(base.audioFileNames, ["three.m4a"], "on another device: named, that device deletes it")
        XCTAssertEqual(base.segments.count, 3)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Note>()), 1)
    }

    func testMergingWithKeepAudioDeletesNothingItCannotJoin() async throws {
        let context = try TestStore.context()
        let base = meeting("\(UUID().uuidString).m4a", in: context)
        let other = meeting("\(UUID().uuidString).m4a", in: context)
        other.createdAt = base.createdAt.addingTimeInterval(60)
        try context.save()
        var deleted: [String] = []
        try await NoteMerger.merge([other], into: base, context: context, keepAudio: true, delete: { deleted.append($0) })
        XCTAssertEqual(deleted, [])
        XCTAssertEqual(base.audioFileNames.count, 2, "not here: kept with the note, as before")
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

    // MARK: - The recordings from before

    private func cleanupDefaults() -> UserDefaults {
        let name = "AudioRetentionTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func testThePlanTakesOnlyTranscribedRecordingsNobodyElseNeeds() {
        func entry(_ audio: String?, _ facts: Facts? = nil, extra: [String] = [], pending: String? = nil, attachments: [String] = []) -> RecordingCleanup.EntryFiles {
            RecordingCleanup.EntryFiles(
                id: UUID(), facts: facts ?? ready, audioFileName: audio, audioFileNames: extra,
                pendingAudioFileName: pending, attachments: attachments)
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
        ]
        let legacy = [
            RecordingCleanup.LegacyFile(audioFileName: "done.m4a", isTranscribedCopy: true),
            RecordingCleanup.LegacyFile(audioFileName: "only-legacy.m4a", isTranscribedCopy: false),
        ]
        let plan = RecordingCleanup.plan(entries: entries, legacy: legacy) { $0 != "elsewhere.m4a" }
        XCTAssertEqual(plan.files, ["done.m4a", "dict.m4a"])
        XCTAssertEqual(plan.entries, [done.id: ["done.m4a", "dict.m4a"]])
        XCTAssertEqual(plan.legacy, ["done.m4a"])
        XCTAssertTrue(RecordingCleanup.plan(entries: [entry("x.m4a")], legacy: [.init(audioFileName: "x.m4a", isTranscribedCopy: false)]) { _ in true }.isEmpty,
                      "a former meeting record that was not copied keeps the file")
    }

    func testTheCleanupDeletesOnceAndOnlyWhatIsSafe() async throws {
        let context = try TestStore.context()
        let done = meeting("done.m4a", in: context)
        done.audioFileNames = ["done-part.m4a"]
        let failed = meeting("failed.m4a", in: context)
        failed.status = .failed
        let empty = meeting("empty.m4a", in: context, transcribed: false)
        let speakers = meeting("speakers.m4a", in: context)
        speakers.errorMessage = "Speaker detection failed: x"
        let busy = meeting("busy.m4a", in: context)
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
        try context.save()

        let defaults = cleanupDefaults()
        var deleted: [String] = []
        let report = await RecordingCleanup.cleanUp(
            in: context, busy: { $0 == busy.id }, keepAudio: { false }, canDelete: { _ in true },
            delete: { deleted.append($0) }, defaults: defaults)
        XCTAssertTrue(report.finished)
        XCTAssertTrue(defaults.bool(forKey: RecordingCleanup.doneKey))
        XCTAssertEqual(Set(deleted), ["done.m4a", "done-part.m4a", "typed.m4a"])
        XCTAssertNil(done.audioFileName)
        XCTAssertEqual(done.audioFileNames, [])
        XCTAssertEqual(typed.audioFileNames, [])
        XCTAssertNil(legacy.audioFileName)
        XCTAssertEqual(done.segments.map(\.text), ["Hello there"], "the transcript stays")
        XCTAssertEqual([failed, empty, speakers, busy].map(\.audioFileName), ["failed.m4a", "empty.m4a", "speakers.m4a", "busy.m4a"])
        XCTAssertEqual(attached.attachments.map(\.fileName), ["photo.jpg"], "attachments are never touched")

        // Again: nothing more to do.
        deleted = []
        let again = await RecordingCleanup.cleanUp(
            in: context, busy: { $0 == busy.id }, keepAudio: { false }, canDelete: { _ in true },
            delete: { deleted.append($0) }, defaults: defaults)
        XCTAssertTrue(again.finished)
        XCTAssertEqual(deleted, [])
    }

    func testTheCleanupDoesNothingWithKeepAudio() async throws {
        let context = try TestStore.context()
        let done = meeting("done.m4a", in: context)
        try context.save()
        let defaults = cleanupDefaults()
        var deleted: [String] = []
        let report = await RecordingCleanup.cleanUp(
            in: context, keepAudio: { true }, canDelete: { _ in true }, delete: { deleted.append($0) }, defaults: defaults)
        XCTAssertFalse(report.finished)
        XCTAssertFalse(defaults.bool(forKey: RecordingCleanup.doneKey), "runs once Keep Audio is off")
        XCTAssertEqual(deleted, [])
        XCTAssertEqual(done.audioFileName, "done.m4a")
    }

    func testTheCleanupLeavesRecordingsOnOtherDevicesToThem() async throws {
        let context = try TestStore.context()
        let elsewhere = meeting("elsewhere.m4a", in: context)
        try context.save()
        var deleted: [String] = []
        let report = await RecordingCleanup.cleanUp(
            in: context, keepAudio: { false }, canDelete: { _ in false }, delete: { deleted.append($0) }, defaults: cleanupDefaults())
        XCTAssertTrue(report.finished)
        XCTAssertEqual(deleted, [])
        XCTAssertEqual(elsewhere.audioFileName, "elsewhere.m4a")
    }

    // MARK: - Files no entry names

    func testAnOrphanGoesOnlyAfterTheGraceAndOnlyIfStillUnnamed() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let first = RecordingCleanup.orphanStep(present: ["a.m4a", "named.m4a"], referenced: ["named.m4a"], noted: [:], now: now)
        XCTAssertEqual(first.noted, ["a.m4a": now.timeIntervalSince1970])
        XCTAssertEqual(first.due, [])
        let later = now.addingTimeInterval(RecordingCleanup.orphanGrace + 1)
        XCTAssertEqual(RecordingCleanup.orphanStep(present: ["a.m4a"], referenced: [], noted: first.noted, now: later).due, ["a.m4a"])
        let named = RecordingCleanup.orphanStep(present: ["a.m4a"], referenced: ["a.m4a"], noted: first.noted, now: later)
        XCTAssertEqual(named.due, [], "named again meanwhile: it stays")
        XCTAssertEqual(named.noted, [:], "and is forgotten")
        XCTAssertEqual(RecordingCleanup.orphanStep(present: [], referenced: [], noted: first.noted, now: later).noted, [:], "gone: forgotten")
    }

    func testPurgingOrphansTouchesOnlyTheRecordingsFolder() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("AudioRetentionTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let recordings = root.appendingPathComponent("Recordings", isDirectory: true)
        let attachments = root.appendingPathComponent("Attachments", isDirectory: true)
        for folder in [recordings, attachments] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        for url in [
            recordings.appendingPathComponent("orphan.m4a"), recordings.appendingPathComponent("named.m4a"),
            recordings.appendingPathComponent(".stub.m4a.icloud"),
            attachments.appendingPathComponent("orphan.m4a"), attachments.appendingPathComponent("lost.pdf"),
        ] {
            try Data("x".utf8).write(to: url)
        }
        XCTAssertEqual(RecordingCleanup.recordingNames(inContainer: root), ["orphan.m4a", "named.m4a", "stub.m4a"])
        let context = try TestStore.context()
        _ = meeting("named.m4a", in: context)
        try context.save()
        let defaults = cleanupDefaults()
        let now = Date()
        let first = await RecordingCleanup.purgeOrphans(in: context, containerRoot: root, now: now, defaults: defaults)
        XCTAssertEqual(first, [], "noted, not deleted")
        let due = await RecordingCleanup.purgeOrphans(
            in: context, containerRoot: root, now: now.addingTimeInterval(RecordingCleanup.orphanGrace + 60), defaults: defaults)
        XCTAssertEqual(due, ["orphan.m4a", "stub.m4a"])
        let exists = { (url: URL) in FileManager.default.fileExists(atPath: url.path) }
        XCTAssertFalse(exists(recordings.appendingPathComponent("orphan.m4a")))
        XCTAssertFalse(exists(recordings.appendingPathComponent(".stub.m4a.icloud")))
        XCTAssertTrue(exists(recordings.appendingPathComponent("named.m4a")), "an entry names it")
        XCTAssertTrue(exists(attachments.appendingPathComponent("orphan.m4a")), "Attachments is never touched")
        XCTAssertTrue(exists(attachments.appendingPathComponent("lost.pdf")))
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
