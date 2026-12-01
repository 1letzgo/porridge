import XCTest
@testable import Porridge

/// What is left of the import from Reminders and is read by the to-do sync: the checklist of a reminder's notes, its
/// due day, the entry's link as its URL, and the marks older versions left on to-dos.
@MainActor
final class ReminderLegacyTests: XCTestCase {
    func testChecklistAndDueDayOfAReminder() {
        XCTAssertEqual(
            ReminderMapping.text(fromNotes: "Before the call\n☐ Agenda\n  ☑ Room\n✓ Done thing\n```\n☐ code\n```"),
            "Before the call\n- [ ] Agenda\n  - [x] Room\n- [x] Done thing\n```\n☐ code\n```"
        )
        XCTAssertEqual(ReminderMapping.dueDay(from: DateComponents(year: 2026, month: 12, day: 1, hour: 9, minute: 30)), "2026-12-01")
        XCTAssertNil(ReminderMapping.dueDay(from: DateComponents(hour: 9)))
    }

    func testURLLeadsBackToTheEntry() {
        let id = UUID()
        XCTAssertEqual(ReminderMapping.noteID(from: ReminderMapping.url(for: id)), id)
        XCTAssertNil(ReminderMapping.noteID(from: URL(string: "https://example.com/entry/\(id.uuidString)")))
    }

    func testMarksOfOlderVersionsAreRead() throws {
        let context = try TestStore.context()
        let imported = Note()
        imported.todoState = .open
        context.insert(imported)
        imported.fromReminder = "EXT-1"
        XCTAssertEqual(imported.fromReminder, "EXT-1")
        XCTAssertTrue(imported.todoSuggestionsRaw?.contains(InboxSnooze.unofferedKey) == true, "no suggestions offered")
        let synced = Note()
        synced.todoState = .open
        synced.todoSuggestionsRaw = TodoSuggestions.encode([ReminderMapping.linkKey: "EXT-2"])
        context.insert(synced)
        XCTAssertEqual(synced.reminderLink, "EXT-2")
        let entry = NoteTaskLocalSide.entry(imported)
        XCTAssertEqual(entry?.legacyTaskIDs, ["EXT-1"])
        XCTAssertEqual(NoteTaskLocalSide.entry(synced)?.legacyTaskIDs, ["EXT-2"])
    }

    func testTestRunsNeverTouchTheRealReminders() {
        XCTAssertTrue(TaskSyncCoordinator.isTestRun)
        XCTAssertFalse(TaskSyncCoordinator.shared.environment.isEnabled, "the shared coordinator stays off in unit tests")
    }
}
