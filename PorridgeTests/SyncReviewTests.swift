import SwiftData
import XCTest
@testable import Porridge

/// Findings of the reviews of the sync and data layer, the views and the services (code review, 2026-11-30).
@MainActor
final class SyncReviewTests: XCTestCase {
    override func tearDown() async throws {
        UserDefaults.standard.removeObject(forKey: StuckWork.key)
    }

    // MARK: - Another device's transcription is not released here

    private func waitingNote(in context: ModelContext, updated: Date) -> Note {
        let note = Note()
        note.audioFileName = AudioStore.newFileName()
        note.status = .transcribing
        note.updatedAt = updated
        context.insert(note)
        try? context.save()
        return note
    }

    func testAnotherDevicesTranscriptionIsLeftAlone() throws {
        let store = try TestStore.context()
        let context = store.container.mainContext
        let note = waitingNote(in: context, updated: Date())
        ProcessingService(container: context.container).resumePending()
        XCTAssertEqual(note.status, .transcribing, "its file is on the device that works on it")
    }

    func testOwnStuckTranscriptionIsReleased() throws {
        let store = try TestStore.context()
        let context = store.container.mainContext
        let note = waitingNote(in: context, updated: Date())
        StuckWork.markStarted(note.id)
        ProcessingService(container: context.container).resumePending()
        XCTAssertEqual(note.status, .ready)
        XCTAssertFalse(StuckWork.startedHere().contains(note.id.uuidString), "the mark goes with the work")
    }

    func testAnotherDevicesTranscriptionIsReleasedAfterAWeek() throws {
        let store = try TestStore.context()
        let context = store.container.mainContext
        let note = waitingNote(in: context, updated: Date().addingTimeInterval(-StuckWork.foreignGrace - 60))
        ProcessingService(container: context.container).resumePending()
        XCTAssertEqual(note.status, .ready)
    }

    func testAnotherDevicesPartRecordedLaterIsKept() throws {
        let store = try TestStore.context()
        let context = store.container.mainContext
        let note = Note()
        note.text = "Before"
        note.pendingAudioFileName = AudioStore.newFileName()
        context.insert(note)
        try context.save()
        ProcessingService(container: context.container).resumePending()
        XCTAssertNotNil(note.pendingAudioFileName)
    }

    // MARK: - With sync off iCloud copies are only read

    func testICloudCopiesAreDeletedOnlyWithSyncOn() {
        XCTAssertTrue(AudioStore.deletesCloudCopies(.iCloud))
        XCTAssertFalse(AudioStore.deletesCloudCopies(.off), "the notes of the other devices are not seen here")
    }

    // MARK: - A store opened without CloudKit does not sync

    func testLocalFallbackTurnsSyncOff() {
        XCTAssertEqual(SyncSettings.effective(launched: .iCloud, storeIsLocalOnly: false), .iCloud)
        XCTAssertEqual(SyncSettings.effective(launched: .iCloud, storeIsLocalOnly: true), .off, "no uploads, no sharing")
        XCTAssertEqual(SyncSettings.effective(launched: .off, storeIsLocalOnly: false), .off)
    }

    func testStoredChoiceStaysReadable() throws {
        let suite = "SyncReviewTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(SyncSettings.chosen(in: defaults), .iCloud, "nothing stored: iCloud")
        defaults.set("off", forKey: "syncMode")
        XCTAssertEqual(SyncSettings.chosen(in: defaults), .off)
        defaults.set("icloud", forKey: "syncMode")
        XCTAssertEqual(SyncSettings.chosen(in: defaults), .iCloud)
        defaults.set("nextcloud", forKey: "syncMode")
        XCTAssertEqual(SyncSettings.chosen(in: defaults), .iCloud, "the Nextcloud sync of earlier versions reads as iCloud")
    }

    // MARK: - Entries deleted for good stay readable

    func testDuplicateRemovedAtLaunchCanStillBeRead() throws {
        let context = try TestStore.context()
        let id = UUID()
        let notes = (0..<2).map { index -> Note in
            let note = Note()
            note.id = id
            note.title = "Copy \(index)"
            note.projectIDs = ["BOWL"]
            note.updatedAt = Date().addingTimeInterval(Double(index))
            context.insert(note)
            return note
        }
        try context.save()
        LegacyMigration.removeDuplicates(in: context)
        let gone = try XCTUnwrap(notes.first { $0.isGoneForGood })
        XCTAssertEqual(gone.projectIDs, ["BOWL"], "a list that still holds it reads what it was")
        XCTAssertEqual(notes.filter { !$0.isGoneForGood }.count, 1)
    }

    // MARK: - Files to move into iCloud are found off the main thread

    func testFilesToUploadAreReadInAContextOfTheirOwn() async throws {
        let store = try TestStore.context()
        let container = store.container
        let done = Note(), waiting = Note()
        done.audioFileName = "done.m4a"
        done.audioFileNames = ["dictation.m4a"]
        waiting.audioFileName = "waiting.m4a"
        waiting.status = .transcribing
        store.insert(done)
        store.insert(waiting)
        try store.save()
        let doneID = done.id
        let found = await Task.detached {
            CloudFiles.ownedFilesToUpload(in: ModelContext(container), present: ["done.m4a", "dictation.m4a", "waiting.m4a"])
        }.value
        XCTAssertEqual(found, [
            "done.m4a": CloudFiles.Owned(kind: .recording, note: doneID),
            "dictation.m4a": CloudFiles.Owned(kind: .recording, note: doneID),
        ], "a note still being worked on keeps its file here")
    }

    // MARK: - The index wakes up from small values

    func testIndexWakesUpFromSmallValues() {
        let note = Note()
        note.summary = "Old"
        let before = NoteIndex.wakeSignature([note])
        SummaryService.saveEdited(note, text: "New summary")
        XCTAssertNotEqual(NoteIndex.wakeSignature([note]), before, "an edited summary is a change (updatedAt)")
        let edited = NoteIndex.wakeSignature([note])
        note.status = .transcribing
        XCTAssertNotEqual(NoteIndex.wakeSignature([note]), edited)
    }

    // MARK: - iCloud key-value storage follows the switch

    func testKeyValueStorageOnlyWithSyncAndRealData() {
        XCTAssertTrue(CloudKeyValue.isAllowed(mode: .iCloud, isTestData: false))
        XCTAssertFalse(CloudKeyValue.isAllowed(mode: .off, isTestData: false), "sync off")
        XCTAssertFalse(CloudKeyValue.isAllowed(mode: .iCloud, isTestData: true), "test data")
        XCTAssertNil(CloudKeyValue.store, "a unit test never reaches the real storage")
    }

    // MARK: - Key-value storage behind `KeyValueSync`

    func testKeyValueUsersWorkThroughTheProtocol() {
        let storage = MemoryKeyValueSync()
        let presets = RewritePresetStore(defaults: UserDefaults(suiteName: "SyncReviewTests-\(UUID().uuidString)")!, cloud: storage)
        presets.save("Shorter, please")
        XCTAssertNotNil(storage.data(forKey: RewritePresetStore.key), "written under the same key")

        let mapping = TaskSyncSettingsStore(defaults: UserDefaults(suiteName: "SyncReviewTests-\(UUID().uuidString)")!, cloud: storage)
        mapping.setMapping(ListMapping().setting(account: "apple", list: "L", title: "L", target: "inbox"))
        XCTAssertNotNil(storage.data(forKey: TaskSyncSettingsStore.mappingKey))
        let other = ListMapping().setting(account: "apple", list: "M", title: "M", target: "inbox")
        storage.changeExternally(TaskSyncSettingsStore.mappingKey, try! JSONEncoder().encode(other))
        XCTAssertEqual(mapping.mapping.target(account: "apple", list: "M"), "inbox", "another device's mapping is followed")
    }

    // MARK: - One care at launch for both apps

    func testEmptyLeftoversGoAtLaunch() throws {
        let store = try TestStore.context()
        let context = store.container.mainContext
        let empty = Note(), kept = Note()
        kept.text = "Something"
        context.insert(empty)
        context.insert(kept)
        try context.save()
        StoreMaintenance.removeEmptyNotes(in: context, processing: ProcessingService(container: store.container))
        XCTAssertTrue(empty.isGoneForGood)
        XCTAssertFalse(kept.isGoneForGood)
    }

    // MARK: - Nextcloud leftovers

    func testNextcloudLeftoversAreRemovedOnce() throws {
        let suite = "SyncReviewTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("NextcloudSync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defaults.set("https://cloud.example", forKey: "nextcloudServer")
        defaults.set(true, forKey: "recordingsWiFiOnly")
        defaults.set("nextcloud", forKey: SyncSettings.key)
        var deleted: [String] = []
        StoreMaintenance.removeNextcloudLeftovers(defaults: defaults, stateFolder: folder, deletePassword: { deleted.append($0) }, isTestData: false)
        XCTAssertNil(defaults.object(forKey: "nextcloudServer"))
        XCTAssertNil(defaults.object(forKey: "recordingsWiFiOnly"))
        XCTAssertEqual(defaults.string(forKey: SyncSettings.key), "nextcloud", "still read as iCloud")
        XCTAssertEqual(deleted, ["nextcloudAppPassword"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        StoreMaintenance.removeNextcloudLeftovers(defaults: defaults, stateFolder: folder, deletePassword: { deleted.append($0) }, isTestData: false)
        XCTAssertEqual(deleted.count, 1, "once")
    }

    func testNextcloudLeftoversStayOnTestData() throws {
        let suite = "SyncReviewTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("https://cloud.example", forKey: "nextcloudServer")
        StoreMaintenance.removeNextcloudLeftovers(defaults: defaults, deletePassword: { _ in XCTFail("never on test data") }, isTestData: true)
        XCTAssertNotNil(defaults.object(forKey: "nextcloudServer"))
    }

    // MARK: - Counts without building the lists

    func testOpenToDoCountMatchesTheFolder() {
        let open = Note(), done = Note(), deleted = Note(), plain = Note()
        for todo in [open, done, deleted] { todo.todoStateRaw = "open" }
        done.todoStateRaw = "done"
        deleted.deletedAt = Date()
        let notes = [open, done, deleted, plain]
        XCTAssertEqual(Todos.openCount(notes), 1)
        XCTAssertEqual(Todos.openCount(notes), Todos.folder(notes).open)
    }

    func testSmartFilterCountMatchesItsResults() {
        let a = Note(), b = Note()
        a.labels = ["work"]
        var criteria = SmartFilterCriteria()
        criteria.tags = ["work"]
        XCTAssertEqual(SmartFilters.count(criteria, in: [a, b], index: nil), SmartFilters.results(criteria, in: [a, b], index: nil).count)
    }

    // MARK: - One guard for lists that hold entries

    func testListsLeaveOutEntriesDeletedForGood() throws {
        let context = try TestStore.context()
        let kept = Note(), gone = Note(), draft = Note()
        context.insert(kept)
        context.insert(gone)
        try context.save()
        NoteStore.deleteForGood(gone, in: context)
        try context.save()
        XCTAssertEqual([kept, gone, draft].stillStored.map(\.id), [kept.id, draft.id], "a draft never stored stays")
    }

    // MARK: - Small shared helpers

    func testPinningIsAChange() throws {
        let context = try TestStore.context()
        let note = Note()
        note.updatedAt = Date(timeIntervalSince1970: 0)
        context.insert(note)
        NoteStore.setPinned(true, [note], in: context)
        XCTAssertTrue(note.isPinned)
        XCTAssertGreaterThan(note.updatedAt, Date(timeIntervalSince1970: 0), "an older copy from another device does not win")
    }

    func testTrashLastDeletedFirst() {
        let old = Note(), new = Note(), kept = Note()
        old.deletedAt = Date(timeIntervalSince1970: 10)
        new.deletedAt = Date(timeIntervalSince1970: 20)
        XCTAssertEqual(NoteStore.trashed([old, kept, new]).map(\.id), [new.id, old.id])
    }

    func testPlaceOwnPagesHaveThePlacesColor() {
        for place in Place.allCases {
            XCTAssertEqual(Place(root: place.root), place)
        }
    }

    // MARK: - Bowls, chats and voices deleted for good stay readable

    func testEveryStoredValueOfTheOtherModelsIsReadBeforeTheyAreDeleted() throws {
        func check<Model: ResolvesStoredValues>(_ type: Model.Type, _ name: String) throws {
            let schema = Schema([Note.self, NoteFolder.self, ChatThread.self, ChatEntry.self, VoiceProfile.self])
            let attributes = try XCTUnwrap(schema.entities.first { $0.name == name }).attributes.map(\.name)
            let read = Model.storedValues.map { String(describing: $0).components(separatedBy: ".").last ?? "" }
            XCTAssertEqual(Set(read), Set(attributes), name)
        }
        try check(NoteFolder.self, "NoteFolder")
        try check(ChatThread.self, "ChatThread")
        try check(ChatEntry.self, "ChatEntry")
        try check(VoiceProfile.self, "VoiceProfile")
    }

    func testBowlDeletedForGoodCanStillBeRead() throws {
        let context = try TestStore.context()
        let bowl = NoteFolder(name: "Trip")
        bowl.archivedAt = Date(timeIntervalSince1970: 5)
        context.insert(bowl)
        try context.save()
        Projects.deleteForGood(bowl, in: context)
        try context.save()
        XCTAssertEqual(bowl.name, "Trip")
        XCTAssertEqual(bowl.archivedAt, Date(timeIntervalSince1970: 5))
    }

    // MARK: - A file another entry points at stays

    func testDeletingForGoodKeepsFilesOtherEntriesStillUse() throws {
        let store = try TestStore.context()
        let context = store.container.mainContext
        let name = AudioStore.newFileName()
        let url = AudioStore.localURL(for: name)
        try Data("x".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let original = Note(), copy = Note()
        original.audioFileName = name
        copy.audioFileName = name
        context.insert(original)
        context.insert(copy)
        try context.save()
        NoteStore.deletePermanently(copy, in: context)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "the original still plays it")
        NoteStore.deletePermanently(original, in: context)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    // MARK: - Wrong behavior in the services

    func testOldFolderJoinsOnlyAnEntryInNoBowl() throws {
        let context = try TestStore.context()
        let filed = Note(), loose = Note()
        let folder = UUID()
        filed.folderID = folder
        filed.projectIDs = ["BOWL"]
        loose.folderID = folder
        context.insert(filed)
        context.insert(loose)
        try context.save()
        Projects.migrateFolders(in: context)
        XCTAssertEqual(filed.projectIDs, ["BOWL"], "one bowl at most")
        XCTAssertEqual(loose.projectIDs, [folder.uuidString])
        XCTAssertNil(filed.folderID)
    }

    func testOnlyARefusalAboutToolsIsAskedAgainWithout() {
        XCTAssertTrue(CloudLLM.refusesTools(status: 400, message: "This model does not support tools"))
        XCTAssertTrue(CloudLLM.refusesTools(status: 422, message: "function calling is not enabled"))
        XCTAssertTrue(CloudLLM.refusesTools(status: 404, message: "Not found"))
        XCTAssertFalse(CloudLLM.refusesTools(status: 400, message: "Prompt is too long"))
        XCTAssertFalse(CloudLLM.refusesTools(status: 401, message: "tools"))
    }

    func testTomorrowCountsFromTheRemindersDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let tenPastMidnight = calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 0, minute: 10))!
        XCTAssertEqual(Todos.tomorrowKey(after: "2026-12-01", now: tenPastMidnight, calendar: calendar), "2026-12-02",
                       "rang at 23:50 the day before, put off ten minutes later")
        XCTAssertEqual(Todos.tomorrowKey(after: "2026-12-02", now: tenPastMidnight, calendar: calendar), "2026-12-03")
        XCTAssertEqual(Todos.tomorrowKey(after: "2026-11-20", now: tenPastMidnight, calendar: calendar), "2026-12-02", "at least today")
        XCTAssertEqual(Todos.tomorrowKey(after: nil, now: tenPastMidnight, calendar: calendar), "2026-12-03")
    }

    // MARK: - Less work on the main thread

    func testLinkerFindsWhatEachLookupFinds() throws {
        let context = try TestStore.context()
        let links = AppointmentLinks(defaults: UserDefaults(suiteName: "SyncReviewTests-\(UUID().uuidString)")!, cloud: nil)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func appointment(_ id: String, _ start: Date) -> CalendarAppointment {
            CalendarAppointment(id: id, title: id, start: start, end: start.addingTimeInterval(3600), isAllDay: false, calendarName: "Work", externalID: id)
        }
        let first = appointment("a", start), second = appointment("b", start.addingTimeInterval(86400))
        let one = Note(), two = Note(), three = Note(), gone = Note()
        gone.deletedAt = Date()
        [one, two, three, gone].forEach(context.insert)
        links.link(one, to: first, in: context)
        links.link(two, to: first, in: context)
        links.link(three, to: second, in: context)
        links.link(gone, to: second, in: context)
        let notes = [one, two, three, gone]
        let linker = links.linker(among: notes)
        for appointment in [first, second] {
            XCTAssertEqual(linker(appointment).map(\.id), links.notes(for: appointment, among: notes).map(\.id))
        }
    }

    func testMarksReadOnceStillFollowTheirText() {
        let note = Note()
        note.todoStateRaw = "open"
        note.setMark(.remind, "2026-12-01 09:00")
        XCTAssertEqual(note.mark(.remind), "2026-12-01 09:00")
        note.setMark(.remind, "2026-12-02 10:00")
        XCTAssertEqual(note.mark(.remind), "2026-12-02 10:00", "a new text is read anew")
        XCTAssertEqual(TodoDoneLog.dates("2026-11-28T14:03:12Z"), TodoDoneLog.dates("2026-11-28T14:03:12Z"))
    }
}

/// Key-value storage in memory, standing in for iCloud's in the tests.
final class MemoryKeyValueSync: KeyValueSync, @unchecked Sendable {
    private var values: [String: Any] = [:]
    private var handlers: [@Sendable () -> Void] = []

    func data(forKey key: String) -> Data? { values[key] as? Data }
    func array(forKey key: String) -> [Any]? { values[key] as? [Any] }
    func set(_ value: Any?, forKey key: String) { values[key] = value }
    func synchronize() -> Bool { true }

    func observeExternalChanges(_ handler: @escaping @Sendable () -> Void) -> NSObjectProtocol {
        handlers.append(handler)
        return NSObject()
    }

    /// Another device changed a value: the observers hear of it.
    func changeExternally(_ key: String, _ value: Any) {
        values[key] = value
        handlers.forEach { $0() }
    }
}
