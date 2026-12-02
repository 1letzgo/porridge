import SwiftData
import XCTest
@testable import Porridge

/// Editing appointments (owner, 2026-12-02: "Wir wollen Kalendereinträge auch bearbeiten können"): the form's checks,
/// which occurrences a change is for, who may change what, and that the links to entries and the bowl follow the
/// appointment. Only in memory (`MemoryEventEditor`): no real calendar is read or written.
@MainActor
final class AppointmentEditingTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)
    private let work = CalendarChoice(id: "cal-work", title: "Work", color: "#1BADF8")
    private let home = CalendarChoice(id: "cal-home", title: "Home", color: "#63DA38")

    private func appointment(id: String = "e1", series: String? = "series-1", title: String = "Planning", start: Date? = nil,
                             calendarID: String = "cal-work", repeats: Bool = false, attendees: [String] = []) -> CalendarAppointment {
        let start = start ?? base
        return CalendarAppointment(id: id, title: title, start: start, end: start.addingTimeInterval(3600), isAllDay: false, calendarName: "Work",
                                   calendarID: calendarID, attendees: attendees, externalID: series, repeats: repeats)
    }

    private func links() -> AppointmentLinks {
        AppointmentLinks(defaults: UserDefaults(suiteName: "AppointmentEditingTests-\(UUID().uuidString)")!, cloud: nil)
    }

    // MARK: Draft

    func testTheDraftNeedsATitleAnEndAfterItsStartAndACalendar() {
        var draft = AppointmentDraft(appointment())
        XCTAssertNil(draft.problem())
        draft.title = "   "
        XCTAssertEqual(draft.problem(), .emptyTitle)
        draft.title = "Planning"
        draft.end = draft.start.addingTimeInterval(-60)
        XCTAssertEqual(draft.problem(), .endsBeforeStart)
        draft.end = draft.start
        XCTAssertNil(draft.problem(), "an appointment of no length is allowed")
        draft.calendarID = ""
        XCTAssertEqual(draft.problem(), .noCalendar)
        XCTAssertThrowsError(try draft.validate())
    }

    func testAllDayCountsWholeDays() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let day = calendar.date(from: DateComponents(year: 2026, month: 12, day: 2))!
        let next = calendar.date(byAdding: .day, value: 1, to: day)!
        // As the seed and EventKit have it: the end is the next day's start (or the last second of the day).
        let allDay = CalendarAppointment(id: "a", title: "Holiday", start: day, end: next, isAllDay: true, calendarName: "Home", calendarID: "cal-home")
        var draft = AppointmentDraft(allDay, calendar: calendar)
        XCTAssertEqual(draft.end, day, "the last day is the first")
        XCTAssertEqual(draft.interval(calendar: calendar).end, next)
        // A later hour on the same last day is still the same day; a day before is not.
        draft.end = day.addingTimeInterval(-3600)
        XCTAssertEqual(draft.problem(calendar: calendar), .endsBeforeStart)
        draft.end = day.addingTimeInterval(3 * 3600)
        XCTAssertNil(draft.problem(calendar: calendar))
    }

    func testANewAppointmentStartsAtTheNextFullHour() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 10, minute: 20))!
        let today = AppointmentDraft.new(on: now, now: now, calendarID: "cal-work", calendar: calendar)
        XCTAssertEqual(calendar.component(.hour, from: today.start), 11)
        XCTAssertEqual(today.end.timeIntervalSince(today.start), 3600)
        XCTAssertEqual(today.problem(calendar: calendar), .emptyTitle, "the title is typed")
        let later = AppointmentDraft.new(on: calendar.date(byAdding: .day, value: 3, to: now)!, now: now, calendarID: "cal-work", calendar: calendar)
        XCTAssertEqual(calendar.component(.hour, from: later.start), 9)
    }

    func testAlertTitles() {
        XCTAssertEqual(AppointmentAlert.choices.map(AppointmentAlert.title),
                       ["None", "At time of event", "5 minutes before", "15 minutes before", "30 minutes before", "1 hour before", "1 day before"])
        // An alert set elsewhere stays choosable.
        XCTAssertEqual(AppointmentAlert.choices(keeping: -45 * 60).last, -45 * 60)
        XCTAssertEqual(AppointmentAlert.choices(keeping: -900).count, AppointmentAlert.choices.count)
    }

    // MARK: Spans

    func testOnlyASeriesAsksWhichOccurrences() {
        let single = appointment()
        let draft = AppointmentDraft(single)
        XCTAssertEqual(EditSpan.forSaving(single, original: draft, draft: draft), [])
        XCTAssertEqual(EditSpan.forDeleting(single), [])
        let weekly = appointment(repeats: true)
        XCTAssertEqual(EditSpan.forSaving(weekly, original: draft, draft: draft), [.thisEvent, .futureEvents])
        XCTAssertEqual(EditSpan.forDeleting(weekly), [.thisEvent, .futureEvents])
        // One occurrence cannot move to another calendar.
        var moved = draft
        moved.calendarID = "cal-home"
        XCTAssertEqual(EditSpan.forSaving(weekly, original: draft, draft: moved), [.futureEvents])
        XCTAssertEqual(EditSpan.thisEvent.title, "This Event Only")
        XCTAssertEqual(EditSpan.futureEvents.title, "All Future Events")
    }

    // MARK: Editability

    func testWhoMayChangeWhat() {
        XCTAssertEqual(AppointmentEditability.judge(isCalDAV: false, calendarAllowsChanges: true, hasAttendees: false, isOrganizer: true), .editable)
        XCTAssertEqual(AppointmentEditability.judge(isCalDAV: false, calendarAllowsChanges: false, hasAttendees: false, isOrganizer: true), .readOnlyCalendar)
        XCTAssertEqual(AppointmentEditability.judge(isCalDAV: false, calendarAllowsChanges: true, hasAttendees: true, isOrganizer: false), .invitation)
        XCTAssertEqual(AppointmentEditability.judge(isCalDAV: false, calendarAllowsChanges: true, hasAttendees: true, isOrganizer: true), .editable)
        XCTAssertEqual(AppointmentEditability.judge(isCalDAV: true, calendarAllowsChanges: true, hasAttendees: false, isOrganizer: true), .otherProvider)

        let mine = appointment(id: "mine")
        let birthday = appointment(id: "birthday", calendarID: "cal-birthdays")
        let invited = appointment(id: "invited", attendees: ["Mia"])
        let caldav = appointment(id: "dav", calendarID: "caldav:acc:/cal/work/")
        let editor = MemoryEventEditor(appointments: [mine, birthday, invited, caldav], calendars: [work, home])
        editor.readOnlyCalendarIDs = ["cal-birthdays"]
        XCTAssertTrue(AppointmentEditing.canEdit(mine, editor: editor))
        XCTAssertEqual(editor.editability(of: birthday), .readOnlyCalendar)
        XCTAssertEqual(editor.editability(of: invited), .invitation)
        XCTAssertEqual(editor.editability(of: caldav), .otherProvider)
        XCTAssertEqual(editor.editability(of: appointment(id: "gone")), .notFound)
        XCTAssertThrowsError(try AppointmentEditing.delete(invited, span: .thisEvent, editor: editor, links: links()))
        XCTAssertEqual(editor.appointments.count, 4, "nothing written")
        XCTAssertTrue(AppointmentEditing.canCreate(editor: editor))
        XCTAssertFalse(AppointmentEditing.canCreate(editor: MemoryEventEditor(appointments: [], calendars: [])))
    }

    // MARK: Memory editor

    func testTheMemoryEditorCreatesUpdatesAndDeletes() throws {
        let editor = MemoryEventEditor(appointments: [], calendars: [work, home])
        var draft = AppointmentDraft.new(on: base, now: base, calendarID: "cal-home")
        draft.title = "  Dentist "
        draft.location = "Main Street 1"
        draft.notes = "Bring the card"
        draft.alert = -900
        let created = try editor.create(draft)
        XCTAssertEqual(created.title, "Dentist")
        XCTAssertEqual(created.calendarName, "Home")
        XCTAssertEqual(created.location, "Main Street 1")
        let reread = try XCTUnwrap(editor.draft(for: created))
        XCTAssertEqual(reread.notes, "Bring the card")
        XCTAssertEqual(reread.alert, -900)

        var changed = reread
        changed.title = "Dentist (moved)"
        changed.start = created.start.addingTimeInterval(86400)
        changed.end = changed.start.addingTimeInterval(1800)
        let updated = try editor.update(created, from: reread, to: changed, span: .thisEvent)
        XCTAssertEqual(editor.appointments, [updated])
        XCTAssertEqual(updated.end.timeIntervalSince(updated.start), 1800)
        XCTAssertEqual(updated.seriesID, created.seriesID)

        XCTAssertFalse(try editor.delete(updated, span: .thisEvent))
        XCTAssertTrue(editor.appointments.isEmpty)
        XCTAssertThrowsError(try editor.delete(updated, span: .thisEvent))
    }

    func testAllFutureEventsOfASeriesMoveTogether() throws {
        let week: TimeInterval = 7 * 86400
        let occurrences = (0..<3).map { appointment(id: "weekly", series: "weekly", title: "Weekly", start: base.addingTimeInterval(Double($0) * week), repeats: true) }
        let editor = MemoryEventEditor(appointments: occurrences, calendars: [work])
        let original = try XCTUnwrap(editor.draft(for: occurrences[1]))
        var later = original
        later.start = original.start.addingTimeInterval(3600)
        later.end = original.end.addingTimeInterval(3600)
        _ = try editor.update(occurrences[1], from: original, to: later, span: .futureEvents)
        XCTAssertEqual(editor.appointments.map(\.start), [base, base.addingTimeInterval(week + 3600), base.addingTimeInterval(2 * week + 3600)])
        XCTAssertTrue(try editor.delete(editor.appointments[1], span: .futureEvents), "the first one remains")
        XCTAssertEqual(editor.appointments.count, 1)
    }

    func testAFailedWriteChangesNothing() throws {
        let planning = appointment()
        let editor = MemoryEventEditor(appointments: [planning], calendars: [work])
        editor.failure = CocoaError(.fileWriteUnknown)
        let links = links()
        var draft = AppointmentDraft(planning)
        draft.title = "Other"
        XCTAssertThrowsError(try AppointmentEditing.save(planning, from: AppointmentDraft(planning), to: draft, span: .thisEvent, editor: editor, links: links))
        XCTAssertEqual(editor.appointments, [planning])
        draft.title = ""
        XCTAssertThrowsError(try AppointmentEditing.save(planning, from: AppointmentDraft(planning), to: draft, span: .thisEvent, editor: editor, links: links)) {
            XCTAssertEqual($0 as? AppointmentEditError, .invalid(.emptyTitle))
        }
    }

    // MARK: Links

    func testLinksFollowAnAppointmentOnItsDayAndToAnotherDay() throws {
        let context = try TestStore.context()
        let links = links()
        let planning = appointment()
        let editor = MemoryEventEditor(appointments: [planning], calendars: [work])
        let note = Note()
        context.insert(note)
        links.link(note, to: planning, in: context)

        // Later on the same day, renamed: the link and its snapshot follow.
        var draft = AppointmentDraft(planning)
        draft.title = "Planning (new)"
        draft.start = planning.start.addingTimeInterval(7200)
        draft.end = draft.start.addingTimeInterval(3600)
        let later = try AppointmentEditing.save(planning, from: AppointmentDraft(planning), to: draft, span: .thisEvent, editor: editor, links: links)
        let ref = try XCTUnwrap(links.appointment(for: note.id))
        XCTAssertEqual(ref.key, later.key)
        XCTAssertEqual(ref.title, "Planning (new)")
        XCTAssertEqual(links.notes(for: later, among: [note]).map(\.id), [note.id])

        // To another day: before, the link was lost (its key holds the day).
        var moved = AppointmentDraft(later)
        moved.start = later.start.addingTimeInterval(3 * 86400)
        moved.end = moved.start.addingTimeInterval(3600)
        let otherDay = try AppointmentEditing.save(later, from: AppointmentDraft(later), to: moved, span: .thisEvent, editor: editor, links: links)
        XCTAssertEqual(links.notes(for: otherDay, among: [note]).map(\.id), [note.id])
        XCTAssertEqual(links.appointment(for: note.id)?.start, otherDay.start)
    }

    func testOneOccurrenceOfASeriesMovesAloneOrWithTheFollowingOnes() throws {
        let context = try TestStore.context()
        let week: TimeInterval = 7 * 86400
        let occurrences = (0..<3).map { appointment(id: "weekly", series: "weekly", title: "Weekly", start: base.addingTimeInterval(Double($0) * week), repeats: true) }
        let notes = (0..<3).map { _ in Note() }
        notes.forEach(context.insert)

        // This Event Only: only the second one's link moves.
        do {
            let links = links()
            for (note, occurrence) in zip(notes, occurrences) { links.link(note, to: occurrence, in: context) }
            let editor = MemoryEventEditor(appointments: occurrences, calendars: [work])
            var draft = AppointmentDraft(occurrences[1])
            draft.start = occurrences[1].start.addingTimeInterval(86400)
            draft.end = draft.start.addingTimeInterval(3600)
            let moved = try AppointmentEditing.save(occurrences[1], from: AppointmentDraft(occurrences[1]), to: draft, span: .thisEvent, editor: editor, links: links)
            XCTAssertEqual(links.appointment(for: notes[0].id)?.key, occurrences[0].key)
            XCTAssertEqual(links.appointment(for: notes[1].id)?.key, moved.key)
            XCTAssertEqual(links.appointment(for: notes[2].id)?.key, occurrences[2].key)
        }
        // All Future Events: the second and third move by the same day.
        do {
            let links = links()
            for (note, occurrence) in zip(notes, occurrences) { links.link(note, to: occurrence, in: context) }
            let editor = MemoryEventEditor(appointments: occurrences, calendars: [work])
            var draft = AppointmentDraft(occurrences[1])
            draft.start = occurrences[1].start.addingTimeInterval(86400)
            draft.end = draft.start.addingTimeInterval(3600)
            _ = try AppointmentEditing.save(occurrences[1], from: AppointmentDraft(occurrences[1]), to: draft, span: .futureEvents, editor: editor, links: links)
            XCTAssertEqual(links.appointment(for: notes[0].id)?.key, occurrences[0].key)
            for (index, note) in notes.enumerated().dropFirst() {
                let shown = editor.appointments.first { $0.start == occurrences[index].start.addingTimeInterval(86400) }
                XCTAssertNotNil(shown)
                XCTAssertEqual(links.appointment(for: note.id)?.key, shown?.key)
            }
        }
    }

    func testASeriesWithANewIdentifierKeepsItsBowl() {
        let old = appointment(id: "weekly", series: "weekly", start: base.addingTimeInterval(7 * 86400), repeats: true)
        let split = appointment(id: "weekly-2", series: "weekly-2", start: old.start, repeats: true)
        var ledger = AppointmentLedger()
        ledger.bowls["weekly"] = .init(bowl: "bowl-1", changedAt: base)
        let rekeyed = ledger.rekeying(from: old, to: split, span: .futureEvents, now: base)
        XCTAssertEqual(rekeyed.bowls["weekly-2"]?.bowl, "bowl-1")
        XCTAssertEqual(rekeyed.bowls["weekly"]?.bowl, "bowl-1", "the earlier occurrences stay in it")
    }

    func testDeletingRemovesItsLinksAndItsBowlButNotTheEntries() throws {
        let context = try TestStore.context()
        let links = links()
        let bowl = NoteFolder(name: "Q4")
        context.insert(bowl)
        let planning = appointment()
        let editor = MemoryEventEditor(appointments: [planning], calendars: [work])
        let note = Note()
        context.insert(note)
        links.setBowl(Projects.key(bowl), for: planning, notes: [], in: context)
        links.link(note, to: planning, in: context)
        XCTAssertEqual(note.projectIDs, [Projects.key(bowl)])

        try AppointmentEditing.delete(planning, span: .thisEvent, editor: editor, links: links)
        XCTAssertTrue(editor.appointments.isEmpty)
        XCTAssertNil(links.appointment(for: note.id))
        XCTAssertNil(links.bowl(for: planning))
        XCTAssertFalse(note.isDeleted)
        XCTAssertEqual(note.projectIDs, [Projects.key(bowl)], "the entry stays in its bowl")
    }

    func testDeletingOneOccurrenceKeepsTheSeriesInItsBowl() throws {
        let context = try TestStore.context()
        let week: TimeInterval = 7 * 86400
        let occurrences = (0..<2).map { appointment(id: "weekly", series: "weekly", start: base.addingTimeInterval(Double($0) * week), repeats: true) }
        let links = links()
        let editor = MemoryEventEditor(appointments: occurrences, calendars: [work])
        let first = Note(), second = Note()
        [first, second].forEach(context.insert)
        links.link(first, to: occurrences[0], in: context)
        links.link(second, to: occurrences[1], in: context)
        var ledger = links.ledger
        ledger.bowls["weekly"] = .init(bowl: "bowl-1", changedAt: base)
        links.replaceLedger(ledger)

        try AppointmentEditing.delete(occurrences[1], span: .thisEvent, editor: editor, links: links)
        XCTAssertNotNil(links.appointment(for: first.id))
        XCTAssertNil(links.appointment(for: second.id))
        XCTAssertEqual(links.bowl(forSeries: "weekly"), "bowl-1")
    }

    func testANewAppointmentGoesIntoTheBowlItWasMadeOn() throws {
        let context = try TestStore.context()
        let links = links()
        let bowl = NoteFolder(name: "Berlin Trip")
        context.insert(bowl)
        let editor = MemoryEventEditor(appointments: [], calendars: [work])
        var draft = AppointmentDraft.new(on: base, now: base, calendarID: "cal-work")
        draft.title = "Flight"
        let created = try AppointmentEditing.create(draft, bowl: Projects.key(bowl), in: context, editor: editor, links: links)
        XCTAssertEqual(links.bowl(for: created), Projects.key(bowl))
        XCTAssertEqual(links.appointments(inBowl: Projects.key(bowl), among: editor.appointments, now: base).map(\.id), [created.id])
    }
}
