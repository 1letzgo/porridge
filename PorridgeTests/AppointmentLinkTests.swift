import SwiftData
import XCTest
@testable import Porridge

/// Entries linked to appointments, appointments filed into bowls, and how the links merge between devices.
@MainActor
final class AppointmentLinkTests: XCTestCase {
    private func appointment(id: String = "e1", series: String? = "series-1", title: String = "Weekly", start: Date = Date(timeIntervalSince1970: 1_800_000_000)) -> CalendarAppointment {
        CalendarAppointment(id: id, title: title, start: start, end: start.addingTimeInterval(3600), isAllDay: false, calendarName: "Work", externalID: series)
    }

    private func links() -> AppointmentLinks {
        let defaults = UserDefaults(suiteName: "AppointmentLinkTests-\(UUID().uuidString)")!
        return AppointmentLinks(defaults: defaults, cloud: nil)
    }

    func testOccurrencesOfASeriesHaveTheirOwnKeyAndMatchWithinTheirDay() {
        let first = appointment()
        let next = appointment(start: first.start.addingTimeInterval(7 * 86400))
        XCTAssertNotEqual(first.key, next.key)
        XCTAssertEqual(first.seriesID, next.seriesID)
        let ref = AppointmentRef(first)
        XCTAssertTrue(ref.matches(first))
        XCTAssertFalse(ref.matches(next))
        // Moved by an hour on the same day: still the same occurrence.
        XCTAssertTrue(ref.matches(appointment(start: first.start.addingTimeInterval(3600))))
        // Without an external identifier the event's own identifier stands for the series.
        XCTAssertEqual(appointment(id: "local", series: nil).seriesID, "local")
    }

    func testEntriesOfTheSameAppointment() throws {
        let context = try TestStore.context()
        let links = links()
        let meeting = Note(), note = Note(), other = Note()
        [meeting, note, other].forEach(context.insert)
        links.link(meeting, to: appointment(), in: context)
        links.link(note, to: appointment(), in: context)
        links.link(other, to: appointment(start: Date(timeIntervalSince1970: 1_900_000_000)), in: context)
        XCTAssertEqual(links.others(linkedWith: meeting, among: [meeting, note, other]).map(\.id), [note.id])
        XCTAssertEqual(Set(links.notes(for: appointment(), among: [meeting, note, other]).map(\.id)), [meeting.id, note.id])

        links.link(note, to: nil, in: context)
        XCTAssertNil(links.appointment(for: note.id))
        XCTAssertTrue(links.others(linkedWith: meeting, among: [meeting, note, other]).isEmpty)
    }

    /// "New To-do" at an appointment (owner, 2026-12-01: "In Details von Terminen auch \"add todo\""): an open to-do
    /// without a title, due on the appointment's day, no reminder, linked to it and in its bowl (else the bowl open,
    /// else the Inbox); "New Note" is named after the appointment.
    func testNewTodoAndNewNoteForAnAppointment() throws {
        let context = try TestStore.context()
        let links = links()
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let lunch = appointment(id: "lunch", series: "lunch-series", title: "Lunch with Jonas",
                                start: berlin.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 23, minute: 30))!)
        let inbox = links.newEntry(for: lunch, todo: true, fallbackBowl: nil, calendar: berlin)
        XCTAssertTrue(inbox.isTodo)
        XCTAssertFalse(inbox.isDone)
        XCTAssertEqual(inbox.title, "", "the title is typed")
        XCTAssertEqual(inbox.todoDueDay, "2026-12-01", "due on the appointment's day in its time zone")
        XCTAssertNil(inbox.todoReminder, "no reminder set")
        XCTAssertTrue(inbox.projectIDs.isEmpty, "no bowl anywhere: the Inbox")
        XCTAssertEqual(links.appointment(for: inbox.id)?.title, "Lunch with Jonas")
        XCTAssertEqual(links.newEntry(for: lunch, todo: true, fallbackBowl: "OPEN", calendar: berlin).projectIDs, ["OPEN"], "the bowl open")
        // The appointment's bowl comes first.
        links.setBowl("JONAS", for: lunch, notes: [], in: context)
        let filed = links.newEntry(for: lunch, todo: true, fallbackBowl: "OPEN", calendar: berlin)
        XCTAssertEqual(filed.projectIDs, ["JONAS"])
        context.insert(filed)
        XCTAssertEqual(links.notes(for: lunch, among: [filed]).map(\.id), [filed.id], "it stands under the appointment")
        let note = links.newEntry(for: lunch, todo: false, fallbackBowl: nil, calendar: berlin)
        XCTAssertFalse(note.isTodo)
        XCTAssertEqual(note.title, "Lunch with Jonas")
        XCTAssertEqual(note.projectIDs, ["JONAS"])
    }

    func testAMeetingIsLinkedOnlyOnceAndNotAgainAfterItWasUnlinked() throws {
        let context = try TestStore.context()
        let links = links()
        let meeting = Note()
        context.insert(meeting)
        links.linkMeeting(meeting, to: appointment(), in: context)
        XCTAssertEqual(links.appointment(for: meeting.id)?.title, "Weekly")
        links.linkMeeting(meeting, to: appointment(title: "Other"), in: context)
        XCTAssertEqual(links.appointment(for: meeting.id)?.title, "Weekly", "a link is not replaced automatically")
        links.link(meeting, to: nil, in: context)
        links.linkMeeting(meeting, to: appointment(), in: context)
        XCTAssertNil(links.appointment(for: meeting.id), "removed by hand, not linked again")
    }

    func testTheAppointmentsBowlTakesWhatWaitsInTheInbox() throws {
        let context = try TestStore.context()
        let links = links()
        let bowl = NoteFolder(name: "Project X")
        let elsewhere = NoteFolder(name: "Elsewhere")
        context.insert(bowl)
        context.insert(elsewhere)
        let waiting = Note(), filed = Note()
        filed.projectIDs = [Projects.key(elsewhere)]
        [waiting, filed].forEach(context.insert)
        links.link(waiting, to: appointment(), in: context)
        links.link(filed, to: appointment(), in: context)
        XCTAssertTrue(waiting.isInInbox)

        // Every occurrence of the series belongs to the bowl.
        links.setBowl(Projects.key(bowl), for: appointment(start: Date(timeIntervalSince1970: 1_700_000_000)), notes: [waiting, filed], in: context)
        XCTAssertEqual(links.bowl(for: appointment()), Projects.key(bowl))
        XCTAssertEqual(waiting.projectIDs, [Projects.key(bowl)])
        XCTAssertEqual(filed.projectIDs, [Projects.key(elsewhere)], "an entry in a bowl stays there")

        // Linked later: into the bowl at once.
        let later = Note()
        context.insert(later)
        links.link(later, to: appointment(), in: context)
        XCTAssertEqual(later.projectIDs, [Projects.key(bowl)])
    }

    /// Rule 2 and 4: a bowl shows the appointments of the series filed into it, one row per series (its next
    /// occurrence that is not over, else its last one), upcoming first, then past ones; others never.
    func testABowlShowsItsAppointmentsOncePerSeriesUpcomingFirst() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let day: TimeInterval = 86400
        let weekly = (-2...3).map { appointment(id: "w\($0)", series: "weekly", title: "Jour fixe", start: now.addingTimeInterval(Double($0) * 7 * day)) }
        let party = appointment(id: "p", series: "party", title: "Christmas Party", start: now.addingTimeInterval(2 * day))
        let past = appointment(id: "old", series: "old", title: "Kick-off", start: now.addingTimeInterval(-30 * day))
        let elsewhere = appointment(id: "x", series: "other", title: "Dentist", start: now.addingTimeInterval(day))
        let loose = appointment(id: "l", series: "loose", title: "Lunch", start: now.addingTimeInterval(day))
        let bowls: [String: AppointmentLedger.BowlLink] = [
            "weekly": .init(bowl: "B", changedAt: now), "party": .init(bowl: "B", changedAt: now),
            "old": .init(bowl: "B", changedAt: now), "other": .init(bowl: "C", changedAt: now),
            "loose": .init(bowl: nil, changedAt: now),
        ]
        let rows = BowlAppointments.rows(weekly + [party, past, elsewhere, loose], bowl: "B", bowls: bowls, now: now.addingTimeInterval(1))
        XCTAssertEqual(rows.map(\.title), ["Jour fixe", "Christmas Party", "Kick-off"], "soonest first, the past one last")
        // The series once: the occurrence going on (it ends an hour after it started), not each one.
        XCTAssertEqual(rows.filter { $0.seriesID == "weekly" }.count, 1)
        XCTAssertEqual(rows.first { $0.seriesID == "weekly" }?.id, "w0", "not the next occurrence of the series")
        // A series with every occurrence over: its last one, after the upcoming ones.
        let over = BowlAppointments.rows(weekly, bowl: "B", bowls: bowls, now: now.addingTimeInterval(30 * day))
        XCTAssertEqual(over.map(\.id), ["w3"])
        XCTAssertTrue(BowlAppointments.rows(weekly + [party], bowl: "C", bowls: bowls, now: now).isEmpty)
    }

    /// Rule 3: appointments are no entries, so the Inbox never lists them; an entry linked to an appointment of a
    /// bowl leaves the Inbox for the bowl, one linked to an appointment without a bowl stays (nothing else does).
    func testAppointmentsNeverFillTheInbox() throws {
        let context = try TestStore.context()
        let links = links()
        let bowl = NoteFolder(name: "SPD")
        context.insert(bowl)
        let filedSeries = appointment(series: "filed"), looseSeries = appointment(id: "e2", series: "loose")
        links.setBowl(Projects.key(bowl), for: filedSeries, notes: [], in: context)
        let forFiled = Note(), forLoose = Note()
        [forFiled, forLoose].forEach(context.insert)
        links.link(forFiled, to: filedSeries, in: context)
        links.link(forLoose, to: looseSeries, in: context)
        let inbox = Inbox.notes([forFiled, forLoose])
        XCTAssertEqual(inbox.map(\.id), [forLoose.id], "the entry of an appointment of a bowl stays in the Inbox")
        XCTAssertEqual(forFiled.projectIDs, [Projects.key(bowl)])
        // The bowl lists the appointment itself.
        XCTAssertEqual(links.appointments(inBowl: Projects.key(bowl), among: [filedSeries, looseSeries], now: filedSeries.start).map(\.seriesID), ["filed"])
    }

    /// A bowl with appointments filed into it is not empty: they are counted once per series and named in its summary.
    func testABowlWithAppointmentsIsNotEmpty() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let weekly = (0...3).map { appointment(id: "w\($0)", series: "weekly", start: now.addingTimeInterval(Double($0) * 7 * 86400)) }
        let party = appointment(id: "p", series: "party", start: now)
        let bowls: [String: AppointmentLedger.BowlLink] = ["weekly": .init(bowl: "B", changedAt: now), "party": .init(bowl: "B", changedAt: now)]
        let counts = BowlAppointments.counts(weekly + [party, appointment(id: "x", series: "x", start: now)], bowls: bowls)
        XCTAssertEqual(counts, ["B": 2], "a series counts once, an unfiled appointment not at all")

        let bowl = NoteFolder(name: "SPD")
        let key = Projects.key(bowl)
        let contents = ProjectContent.byProject([], appointments: [key: 2])
        XCTAssertEqual(contents[key]?.appointments, 2)
        XCTAssertEqual(contents[key]?.summary, "2 Appointments", "a bowl with only appointments says so instead of Empty")
        XCTAssertEqual(ProjectContent().summary, "Empty")
        XCTAssertEqual(BowlAppointments.phrase(1), "1 appointment")
        XCTAssertNil(BowlAppointments.phrase(0))
    }

    /// Owner revision 8: in its bowl an appointment is a row among the entries, where the date of its occurrence shown
    /// puts it (after pinned entries, newest first); the bowl's entries linked to any occurrence of its series stand
    /// under it (newest first, as in Today) and not again at their own place; others stay where they are.
    func testABowlListsItsAppointmentsAmongTheEntriesWithTheirEntriesUnderThem() throws {
        let context = try TestStore.context()
        let links = links()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let day: TimeInterval = 86400
        let bowl = NoteFolder(name: "SPD")
        context.insert(bowl)
        let key = Projects.key(bowl)
        let upcoming = appointment(id: "u", series: "jour-fixe", title: "Jour fixe", start: now.addingTimeInterval(2 * day))
        let earlier = appointment(id: "u0", series: "jour-fixe", title: "Jour fixe", start: now.addingTimeInterval(-5 * day))
        let past = appointment(id: "k", series: "kick-off", title: "Kick-off", start: now.addingTimeInterval(-10 * day))
        let elsewhere = appointment(id: "x", series: "dentist", title: "Dentist", start: now.addingTimeInterval(-3 * day))
        links.setBowl(key, for: upcoming, notes: [], in: context)
        links.setBowl(key, for: past, notes: [], in: context)
        links.setBowl("OTHER", for: elsewhere, notes: [], in: context)

        func note(_ title: String, changed: TimeInterval, created: TimeInterval? = nil, pinned: Bool = false) -> Note {
            let note = Note()
            note.title = title
            note.updatedAt = now.addingTimeInterval(changed * day)
            note.createdAt = now.addingTimeInterval((created ?? changed) * day)
            note.isPinned = pinned
            note.projectIDs = [key]
            context.insert(note)
            return note
        }
        let pinned = note("Pinned", changed: -30, pinned: true)
        let fresh = note("Fresh", changed: -1)
        let minutes = note("Minutes", changed: -4, created: -5)
        let agenda = note("Agenda", changed: -20, created: -6)
        let kickoffNotes = note("Kick-off notes", changed: -9)
        let middle = note("Middle", changed: -7)
        let dentistNote = note("Dentist note", changed: -3)
        let old = note("Old", changed: -40)
        // Linked to the earlier occurrence of the series shown with its next one.
        links.link(minutes, to: earlier, in: context)
        links.link(agenda, to: earlier, in: context)
        links.link(kickoffNotes, to: past, in: context)
        // Its appointment is in another bowl: it stays at its own place here.
        links.link(dentistNote, to: elsewhere, in: context)

        let entries = Projects.ordered([pinned, fresh, minutes, agenda, kickoffNotes, middle, dentistNote, old])
        let shown = links.appointments(inBowl: key, among: [upcoming, earlier, past, elsewhere], now: now)
        XCTAssertEqual(shown.map(\.id), ["u", "k"], "each series once")
        let rows = links.bowlRows(entries, appointments: shown)
        func describe(_ row: BowlListing.Row) -> String {
            switch row {
            case .note(let note): note.title
            case .appointment(let appointment, let linked): ([appointment.title] + linked.map { "  " + $0.title }).joined(separator: "|")
            }
        }
        XCTAssertEqual(rows.map(describe), [
            "Pinned",
            "Jour fixe|  Minutes|  Agenda",
            "Fresh",
            "Dentist note",
            "Middle",
            "Kick-off|  Kick-off notes",
            "Old",
        ])
        // Taken out of the bowl: its entries stand at their own place again.
        links.setBowl(nil, for: past, notes: [], in: context)
        let without = links.bowlRows(entries, appointments: links.appointments(inBowl: key, among: [upcoming, earlier, past], now: now))
        XCTAssertEqual(without.map(describe), ["Pinned", "Jour fixe|  Minutes|  Agenda", "Fresh", "Dentist note", "Middle", "Kick-off notes", "Old"])
        // No appointments: the entries as they are.
        XCTAssertEqual(links.bowlRows(entries, appointments: []).map(describe), entries.map(\.title))
    }

    func testDevicesMergeLinkByLinkAndTheLaterChangeWins() {
        let early = Date(timeIntervalSince1970: 1_000), late = Date(timeIntervalSince1970: 2_000)
        let ref = AppointmentRef(appointment())
        var a = AppointmentLedger()
        a.notes["n1"] = .init(ref: ref, changedAt: early)
        a.notes["n2"] = .init(ref: ref, changedAt: late)
        var b = AppointmentLedger()
        b.notes["n1"] = .init(ref: nil, changedAt: late)
        b.notes["n2"] = .init(ref: nil, changedAt: early)
        b.bowls["series-1"] = .init(bowl: "B", changedAt: early)
        let merged = AppointmentLedger.merged(a, b)
        XCTAssertNil(merged.notes["n1"]?.ref, "removed later on the other device")
        XCTAssertEqual(merged.notes["n2"]?.ref, ref, "linked later here")
        XCTAssertEqual(merged.bowls["series-1"]?.bowl, "B")
        XCTAssertEqual(AppointmentLedger.merged(b, a), merged)
    }

    func testOldTombstonesAreDropped() {
        let now = Date()
        var ledger = AppointmentLedger()
        ledger.notes["old"] = .init(ref: nil, changedAt: now.addingTimeInterval(-AppointmentLedger.keepTombstones - 1))
        ledger.notes["recent"] = .init(ref: nil, changedAt: now)
        ledger.notes["linked"] = .init(ref: AppointmentRef(appointment()), changedAt: .distantPast)
        XCTAssertEqual(Set(ledger.pruned(now: now).notes.keys), ["recent", "linked"])
    }

    func testOldRememberedAppointmentsStillDecode() throws {
        // Stored before the external identifier existed.
        let json = #"{"id":"x","title":"T","start":0,"end":60,"isAllDay":false,"calendarName":"C","calendarID":"","attendees":[],"isDeclined":false}"#
        let decoded = try JSONDecoder().decode(CalendarAppointment.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.seriesID, "x")
    }

    func testTodayTodosAreDueTodayOrBefore() {
        let now = Date()
        let today = Note(), overdue = Note(), later = Note(), none = Note()
        for note in [today, overdue, later, none] { note.todoState = .open }
        today.todoDueDay = Todos.dueKey(now)
        overdue.todoDueDay = Todos.dueKey(now.addingTimeInterval(-3 * 86400))
        later.todoDueDay = Todos.dueKey(now.addingTimeInterval(3 * 86400))
        XCTAssertEqual(Set(TodayTodos.open([today, overdue, later, none], now: now).map(\.id)), [today.id, overdue.id])
    }

    // MARK: Every kind of entry

    /// Every kind of entry an appointment can have (owner, 2026-12-02: "alle arten von bowl objekte auch terminen
    /// zuordnen können genauso wie wir das mit notes und todos können"): a note, a to-do, a meeting, a link, an image,
    /// a PDF and another file are linked, moved to another appointment and unlinked the same way, through the same
    /// Details row; each shows the appointment in its head, stands under "Linked Entries", in "Same Appointment", in
    /// Today under the appointment and in the appointment's bowl, and goes into that bowl from the Inbox.
    func testEveryKindIsLinkedShownAndUnlinkedLikeANote() throws {
        typealias F = EntryFixtures
        let context = try TestStore.context()
        let links = links()
        let file = F.note("Contract", in: context)
        file.source = .share
        file.attachments = [Attachment(fileName: "contract.docx", name: "contract.docx", kindRaw: Attachment.Kind.file.rawValue)]
        let entries = [F.note(in: context), F.todo(in: context), F.meeting(in: context), F.link(in: context),
                       F.image(in: context), F.pdf(in: context), file]
        XCTAssertEqual(Set(entries.map(EntryKind.init)), Set(EntryKind.allCases), "one entry of each kind")
        let bowl = F.bowl("Project X", in: context)
        let review = appointment()
        links.setBowl(Projects.key(bowl), for: review, notes: [], in: context)

        for entry in entries {
            // The Details row to link it is there for every kind, usable unless the entry is locked.
            let rows = EntryDetails.sections(for: entry, context: EntryContext()).first { $0.kind == .appointment }?.rows ?? []
            XCTAssertEqual(rows.map(\.kind), [.appointment], "\(entry.kindName)")
            XCTAssertEqual(rows.map(\.isLocked), [false], "\(entry.kindName)")
            let locked = EntryDetails.sections(for: entry, context: EntryContext(isReadOnly: true)).first { $0.kind == .appointment }?.rows ?? []
            XCTAssertEqual(locked.map(\.isLocked), [true], "\(entry.kindName): view only, as a note")

            XCTAssertTrue(entry.isInInbox)
            links.link(entry, to: review, in: context)
            XCTAssertEqual(links.appointment(for: entry.id)?.key, review.key, "\(entry.kindName)")
            XCTAssertEqual(entry.projectIDs, [Projects.key(bowl)], "\(entry.kindName) goes into the appointment's bowl")
            let state = EntryContext(bowls: [bowl], appointment: links.appointment(for: entry.id))
            XCTAssertTrue(EntryMeta.values(for: entry, context: state).contains { $0.kind == .appointment }, "\(entry.kindName): the chip")
            XCTAssertEqual(EntryDetails.sections(for: entry, context: state).first { $0.kind == .appointment }?.rows.map(\.kind),
                           [.appointment, .sameAppointment], "\(entry.kindName)")
        }

        // "Linked Entries" and "Same Appointment": all of them, whatever their kind.
        let ids = Set(entries.map(\.id))
        XCTAssertEqual(Set(links.notes(for: review, among: entries).map(\.id)), ids)
        for entry in entries {
            XCTAssertEqual(Set(links.others(linkedWith: entry, among: entries).map(\.id)), ids.subtracting([entry.id]), "\(entry.kindName)")
        }
        // Today: every kind under the appointment.
        let plan = TodayPlan.build(notes: entries, appointments: [review], status: .granted, day: Calendar.current.startOfDay(for: review.start),
                                   now: review.start, linked: links.linker(among: entries))
        XCTAssertEqual(Set(plan.linkedNotes.map(\.id)), ids)
        // The bowl: every kind under the appointment's row.
        let rows = links.bowlRows(entries, appointments: [review])
        guard case .appointment(_, let under)? = rows.first, rows.count == 1 else { return XCTFail("one appointment row") }
        XCTAssertEqual(Set(under.map(\.id)), ids)

        // Moved to another appointment, then unlinked: the same for every kind.
        let lunch = appointment(id: "lunch", series: "lunch-series", title: "Lunch", start: review.start.addingTimeInterval(86400))
        for entry in entries {
            links.link(entry, to: lunch, in: context)
            XCTAssertEqual(links.appointment(for: entry.id)?.key, lunch.key, "\(entry.kindName)")
            XCTAssertEqual(entry.projectIDs, [Projects.key(bowl)], "\(entry.kindName) stays in its bowl")
        }
        XCTAssertTrue(links.notes(for: review, among: entries).isEmpty)
        XCTAssertEqual(Set(links.notes(for: lunch, among: entries).map(\.id)), ids)
        for entry in entries {
            links.link(entry, to: nil, in: context)
            XCTAssertNil(links.appointment(for: entry.id), "\(entry.kindName)")
            XCTAssertFalse(EntryMeta.values(for: entry, context: EntryContext(bowls: [bowl])).contains { $0.kind == .appointment })
        }
        XCTAssertTrue(links.notes(for: lunch, among: entries).isEmpty)
    }

    /// Linking by hand is for every kind, but only a recording is ever linked by itself: a link, a file or a note
    /// made around an appointment's time is never linked to it without being asked (link notes make no proposals).
    func testOnlyRecordingsAreLinkedByThemselves() throws {
        typealias F = EntryFixtures
        let context = try TestStore.context()
        let links = links()
        let others = [F.note(in: context), F.todo(in: context), F.link(in: context), F.image(in: context), F.pdf(in: context)]
        links.linkRecentMeetings(others, in: context)
        for entry in others { XCTAssertNil(links.appointment(for: entry.id), "\(entry.kindName)") }
        XCTAssertTrue(links.ledger.notes.isEmpty, "not even a tombstone")
    }

    // MARK: Link Entry on the appointment's page

    /// "Link Entry" (owner, 2026-12-02): every kind is offered, the most recently changed first, found by its title;
    /// one linked here is ticked and cannot be chosen, one linked elsewhere can and says where; entries in Recently
    /// Deleted and in a bowl to view only are not offered.
    func testLinkEntryOffersEveryKindAndMarksWhatIsLinked() throws {
        typealias F = EntryFixtures
        let context = try TestStore.context()
        let links = links()
        let review = appointment()
        let standup = appointment(id: "standup", series: "standup-series", title: "Standup", start: review.start.addingTimeInterval(86400))
        let note = F.note("Packing list", in: context), todo = F.todo("Book table", in: context), meeting = F.meeting(in: context)
        let link = F.link(in: context), image = F.image(in: context), pdf = F.pdf("Invoice", in: context)
        let deleted = F.note("Old draft", in: context)
        deleted.deletedAt = Date()
        let viewOnly = F.note("Their recipe", in: context)
        let all = [note, todo, meeting, link, image, pdf, deleted, viewOnly]
        for (index, entry) in all.enumerated() { entry.updatedAt = Date(timeIntervalSince1970: 1_700_000_000 + Double(index) * 60) }
        links.link(pdf, to: review, in: context)
        links.link(link, to: standup, in: context)

        func offered(_ query: String = "") -> [AppointmentEntryChoice.Candidate] {
            AppointmentEntryChoice.candidates(for: review, query: query, among: all,
                                              linkOf: { links.appointment(for: $0.id) }, isReadOnly: { $0.id == viewOnly.id })
        }
        let shown = offered()
        XCTAssertEqual(shown.map(\.note.id), [pdf, image, link, meeting, todo, note].map(\.id), "every kind, latest change first")
        XCTAssertEqual(Set(shown.map { EntryKind($0.note) }), Set(EntryKind.allCases), "one of each kind")
        XCTAssertFalse(shown.contains { $0.note.id == deleted.id }, "not from Recently Deleted")
        XCTAssertFalse(shown.contains { $0.note.id == viewOnly.id }, "not from a bowl to view only")
        let byID = Dictionary(uniqueKeysWithValues: shown.map { ($0.note.id, $0) })
        XCTAssertEqual(byID[pdf.id]?.state, .linkedHere)
        XCTAssertEqual(byID[pdf.id]?.canChoose, false, "not chosen twice")
        XCTAssertEqual(AppointmentEntryChoice.detail(.linkedHere), "Linked")
        XCTAssertEqual(byID[link.id]?.state, .linkedElsewhere(AppointmentRef(standup)))
        XCTAssertEqual(byID[link.id]?.canChoose, true, "moves here")
        XCTAssertEqual(AppointmentEntryChoice.detail(byID[link.id]!.state), "Standup · \(AppointmentRef(standup).when)")
        XCTAssertEqual(byID[note.id]?.state, .available)
        XCTAssertNil(AppointmentEntryChoice.detail(.available))

        // Found by title, accents and case aside.
        XCTAssertEqual(offered("invoice").map(\.note.id), [pdf.id])
        XCTAssertEqual(offered("PACKING").map(\.note.id), [note.id])
        XCTAssertTrue(offered("nothing like it").isEmpty)
        XCTAssertEqual(AppointmentEntryChoice.candidates(for: review, query: "", among: all, linkOf: { _ in nil }, isReadOnly: { _ in false }, limit: 2).count, 2)
    }

    /// Choosing on the page links as Details would: from the Inbox into the appointment's bowl, from another
    /// appointment over to this one; an entry of a bowl to view only or in Recently Deleted is not linked.
    func testLinkingAChosenEntryIsLinkingFromItsDetails() throws {
        typealias F = EntryFixtures
        let context = try TestStore.context()
        let links = links()
        let bowl = F.bowl("Studio North", in: context)
        let review = appointment()
        links.setBowl(Projects.key(bowl), for: review, notes: [], in: context)
        let link = F.link(in: context), pdf = F.pdf(in: context)
        links.link(pdf, to: appointment(id: "other", series: "other-series", title: "Other"), in: context)
        links.linkChosen(link, to: review, in: context)
        links.linkChosen(pdf, to: review, in: context)
        XCTAssertEqual(links.appointment(for: link.id)?.key, review.key)
        XCTAssertEqual(links.appointment(for: pdf.id)?.key, review.key, "moved over")
        XCTAssertEqual(link.projectIDs, [Projects.key(bowl)], "from the Inbox into the appointment's bowl")
        XCTAssertEqual(Set(links.notes(for: review, among: [link, pdf]).map(\.id)), [link.id, pdf.id])

        let deleted = F.image(in: context)
        deleted.deletedAt = Date()
        links.linkChosen(deleted, to: review, in: context)
        XCTAssertNil(links.appointment(for: deleted.id), "Recently Deleted stays as it is")
        XCTAssertFalse(AppointmentEntryChoice.canChangeAppointment(of: deleted, isReadOnly: false))
        XCTAssertFalse(AppointmentEntryChoice.canChangeAppointment(of: link, isReadOnly: true), "view only: no menu item, as Details locks it")
        XCTAssertTrue(AppointmentEntryChoice.canChangeAppointment(of: link, isReadOnly: false))
    }

    /// The menu item of a row: "Link Appointment" until it has one, then "Change Appointment", without "…" on every
    /// device (owner, 2026-12-02).
    func testTheRowMenuNamesTheAppointmentItemAsDetailsDo() {
        XCTAssertEqual(AppointmentEntryChoice.chooseTitle(isLinked: false), "Link Appointment")
        XCTAssertEqual(AppointmentEntryChoice.chooseTitle(isLinked: true), "Change Appointment")
    }

    /// The rows that open an entry name its kind as its head does: a PDF is "PDF", not "File".
    func testOpenLabelNamesTheKindAsTheHeadDoes() throws {
        typealias F = EntryFixtures
        let context = try TestStore.context()
        XCTAssertEqual(EntryMeta.openLabel(for: F.pdf("Invoice", in: context)), "Open PDF: Invoice")
        XCTAssertEqual(EntryMeta.openLabel(for: F.link(in: context)), "Open Link: Page")
        XCTAssertEqual(EntryMeta.openLabel(for: F.todo("Book table", in: context)), "Open To-do: Book table")
    }

    // MARK: Suggested in Link Entry

    /// "Suggested" for an appointment among these entries (none linked, none read-only unless said, no bowl unless
    /// given).
    private func suggested(for appointment: CalendarAppointment, among notes: [Note], links: AppointmentLinks? = nil,
                           readOnly: Set<UUID> = [], bowl: (key: String, name: String)? = nil) -> [AppointmentEntryChoice.Suggestion] {
        AppointmentEntryChoice.suggestions(for: appointment, among: notes, linkOf: { links?.appointment(for: $0.id) },
                                           isReadOnly: { readOnly.contains($0.id) }, seriesBowl: bowl)
    }

    /// Made and changed long before the appointment (no lift for the time), in this order.
    private func far(_ notes: Note...) {
        for (index, note) in notes.enumerated() {
            note.createdAt = Date(timeIntervalSince1970: 1_600_000_000 + Double(index) * 60)
            note.updatedAt = note.createdAt
        }
    }

    /// The words of the title in an entry's title count strongly, in its text, page, document text or summary less;
    /// the words of its place too. Words every text has count for nothing.
    func testSuggestionsByTheWordsOfTheTitleAndPlace() throws {
        typealias F = EntryFixtures
        let context = try TestStore.context()
        let review = appointment(title: "Garden Review with the Neighbours")
        let byTitle = F.note("Garden review plan", in: context)
        let inText = F.note("Plants", text: "What the neighbours said about the fence.", in: context)
        let inBoth = F.note("Notes", text: "Garden review and neighbours", in: context)
        let inSummary = F.link(in: context)
        inSummary.summary = "A review of garden furniture for the neighbours."
        let page = F.pdf("Quote", in: context)
        page.pageText = "Review: neighbours garden fence, 2 metres"
        let fillers = F.note("With the", text: "the with and of to", in: context)
        far(byTitle, inText, inBoth, inSummary, page, fillers)
        let shown = suggested(for: review, among: [byTitle, inText, inBoth, inSummary, page, fillers])
        XCTAssertEqual(Set(shown.map(\.id)), [byTitle.id, inBoth.id, inSummary.id, page.id],
                       "words in the title, or enough of them in text, summary or page; one word in the text is not enough")
        XCTAssertEqual(shown.first?.id, byTitle.id)
        XCTAssertEqual(shown.first?.reason, .titleMatches)
        XCTAssertEqual(AppointmentEntryChoice.Reason.titleMatches.text, "Title matches")
        XCTAssertEqual(shown.first { $0.id == page.id }?.reason, .mentions("Garden"), "said as the appointment writes it")
        XCTAssertEqual(AppointmentEntryChoice.Reason.mentions("Garden").text, "Mentions Garden")

        // Its place.
        let base = appointment(title: "Sync")
        let atBakery = CalendarAppointment(id: base.id, title: "Sync", start: base.start, end: base.end, isAllDay: false,
                                           calendarName: "Work", externalID: "series-1", location: "Bakery Lindenau")
        let bakery = F.note("Lindenau bakery order", in: context)
        far(bakery)
        XCTAssertEqual(suggested(for: atBakery, among: [bakery, fillers]).map(\.id), [bakery.id])
        XCTAssertEqual(suggested(for: atBakery, among: [bakery]).first?.reason, .mentions("Bakery"))
    }

    /// Short words and filler words of the title do not count; case, accents and "ü"/"ue" do not matter.
    func testSuggestionsIgnoreFillersAndShortWordsAndFoldUmlauts() throws {
        typealias F = EntryFixtures
        let context = try TestStore.context()
        let short = F.note("UX of the app", in: context)
        let filler = F.note("Weekly meeting notes for the team", in: context)
        far(short, filler)
        XCTAssertFalse(suggested(for: appointment(title: "UX Weekly Meeting with the Team"), among: [short, filler])
            .contains { $0.id == short.id }, "\"UX\" is too short")
        XCTAssertTrue(suggested(for: appointment(title: "The weekly meeting for the"), among: [short, filler]).isEmpty,
                      "only words every meeting has")

        let umlaut = F.note("BÜROUMZUG checklist", in: context)
        let spelled = F.note("Bueroumzug boxes", in: context)
        let plain = F.note("buroumzug keys", in: context)
        far(umlaut, spelled, plain)
        XCTAssertEqual(Set(suggested(for: appointment(title: "Büroumzug"), among: [umlaut, spelled, plain]).map(\.id)),
                       [umlaut.id, spelled.id, plain.id])
        XCTAssertEqual(Set(suggested(for: appointment(title: "Bueroumzug"), among: [umlaut, spelled, plain]).map(\.id)),
                       [umlaut.id, spelled.id, plain.id])
    }

    /// The people invited: in an entry's title or text, as a speaker of a meeting, as the sender of a document.
    func testSuggestionsByThePeopleInvited() throws {
        typealias F = EntryFixtures
        let context = try TestStore.context()
        let base = appointment(title: "1:1")
        let oneOnOne = CalendarAppointment(id: base.id, title: "1:1", start: base.start, end: base.end, isAllDay: false,
                                           calendarName: "Work", attendees: ["Sam Fischer", "jo"], externalID: "series-1")
        let named = F.note("Feedback", text: "Ask Sam about the release.", in: context)
        let speaker = F.meeting("Call", speakers: ["Me", "Sam Fischer"], in: context)
        let sent = F.pdf("Invoice", document: DocumentInfo(kind: .invoice, correspondent: "Fischer GmbH"), in: context)
        let other = F.note("Joanna's recipe", in: context)
        far(named, speaker, sent, other)
        let shown = suggested(for: oneOnOne, among: [named, speaker, sent, other])
        XCTAssertEqual(Set(shown.map(\.id)), [named.id, speaker.id, sent.id], "\"jo\" is too short a name to look for")
        XCTAssertEqual(shown.first { $0.id == named.id }?.reason, .mentions("Sam"))
        XCTAssertEqual(AppointmentEntryChoice.Reason.mentions("Sam").text, "Mentions Sam")
    }

    /// The bowl of the series lifts its entries; with the time around the appointment's day that is enough, alone it is
    /// not. Being made on the day alone is never enough.
    func testSuggestionsByBowlAndTime() throws {
        typealias F = EntryFixtures
        let context = try TestStore.context()
        let review = appointment(title: "Review")
        let garden = F.bowl("Garden", in: context)
        let inBowlOnDay = F.note("Seed order", in: context)
        let inBowlLongAgo = F.note("Shed paint", in: context)
        let onDayOnly = F.note("Groceries", in: context)
        let dayBefore = F.note("Hose", text: "about the review", in: context)
        [inBowlOnDay, inBowlLongAgo].forEach { F.file($0, into: garden) }
        far(inBowlLongAgo)
        for (note, offset) in [(inBowlOnDay, -3600.0), (onDayOnly, 0), (dayBefore, -86400)] {
            note.createdAt = review.start.addingTimeInterval(offset)
            note.updatedAt = note.createdAt
        }
        let bowl = (key: Projects.key(garden), name: "Garden")
        let shown = suggested(for: review, among: [inBowlOnDay, inBowlLongAgo, onDayOnly, dayBefore], bowl: bowl)
        XCTAssertEqual(shown.map(\.id), [inBowlOnDay.id],
                       "the bowl with the day; not the bowl alone, not the day alone, not one word of the text with the day before")
        XCTAssertEqual(shown.first?.reason, .inBowl("Garden"))
        XCTAssertEqual(AppointmentEntryChoice.Reason.inBowl("Garden").text, "In Bowl Garden")
        XCTAssertTrue(suggested(for: review, among: [onDayOnly]).isEmpty, "the day alone is never a suggestion")
    }

    /// An entry of another occurrence of the series (the notes of the last time) comes first, but only when its words
    /// or people fit too: choosing it moves it here. One linked here already is never suggested, nor one in Recently
    /// Deleted or in a bowl to view only.
    func testSuggestionsOfTheSeriesAndWhatIsNeverSuggested() throws {
        typealias F = EntryFixtures
        let context = try TestStore.context()
        let links = links()
        let today = appointment(title: "Standup")
        let lastTime = appointment(id: "e0", title: "Standup", start: today.start.addingTimeInterval(-7 * 86400))
        let protocolNote = F.note("Standup notes", in: context)
        let unrelated = F.note("Lunch", in: context)
        let fresh = F.note("Standup agenda", in: context)
        let linkedHere = F.note("Standup board", in: context)
        let deleted = F.note("Standup draft", in: context)
        deleted.deletedAt = Date()
        let viewOnly = F.note("Standup of theirs", in: context)
        far(protocolNote, unrelated, fresh, linkedHere, deleted, viewOnly)
        links.link(protocolNote, to: lastTime, in: context)
        links.link(unrelated, to: lastTime, in: context)
        links.link(linkedHere, to: today, in: context)
        let shown = suggested(for: today, among: [protocolNote, unrelated, fresh, linkedHere, deleted, viewOnly],
                              links: links, readOnly: [viewOnly.id])
        XCTAssertEqual(shown.map(\.id), [protocolNote.id, fresh.id], "the last time first; not without a word in common")
        XCTAssertEqual(shown.first?.reason, .sameSeries(title: "Standup", earlier: true))
        XCTAssertEqual(shown.first?.reason.text, "From last Standup")
        XCTAssertEqual(shown.first.map(AppointmentEntryChoice.detail), "From last Standup", "the reason says where it is linked")
        XCTAssertEqual(shown.first?.candidate.state, .linkedElsewhere(AppointmentRef(lastTime)), "still moves here when chosen")
        XCTAssertEqual(shown.last.map(AppointmentEntryChoice.detail), "Title matches")
    }

    /// At most six, the best first and among equals the latest change first; "Recent" under them leaves them out; the
    /// search stays one list as before, with the suggestions first among equal matches.
    func testSuggestionsAreFewOrderedAndRecentAndSearchStayAsTheyWere() throws {
        typealias F = EntryFixtures
        let context = try TestStore.context()
        let review = appointment(title: "Budget Planning")
        let strong = F.note("Budget planning draft", in: context)
        let weak = (0..<8).map { F.note("Budget item \($0)", in: context) }
        let others = (0..<3).map { F.note("Other \($0)", in: context) }
        far(strong)
        for (index, note) in (weak + others).enumerated() {
            note.createdAt = Date(timeIntervalSince1970: 1_700_000_000 + Double(index) * 60)
            note.updatedAt = note.createdAt
        }
        let all = [strong] + weak + others
        let shown = suggested(for: review, among: all)
        XCTAssertEqual(shown.count, AppointmentEntryChoice.maximumCount)
        XCTAssertEqual(shown.first?.id, strong.id, "two title words before one, though older")
        XCTAssertEqual(shown.dropFirst().map(\.id), weak.reversed().prefix(5).map(\.id), "among equals the latest first")

        let candidates = AppointmentEntryChoice.candidates(for: review, query: "", among: all, linkOf: { _ in nil }, isReadOnly: { _ in false })
        let recent = AppointmentEntryChoice.recent(candidates, without: shown)
        XCTAssertEqual(recent.count, all.count - shown.count)
        XCTAssertTrue(Set(recent.map(\.id)).isDisjoint(with: shown.map(\.id)), "none twice")
        XCTAssertEqual(recent.map(\.id), candidates.map(\.id).filter { id in !shown.contains { $0.id == id } }, "in their order")

        // The search: as before; with the suggestions first among equals.
        let plain = AppointmentEntryChoice.candidates(for: review, query: "other", among: all, linkOf: { _ in nil }, isReadOnly: { _ in false })
        XCTAssertEqual(plain.map(\.id), others.reversed().map(\.id))
        let preferring = AppointmentEntryChoice.candidates(for: review, query: "budget item", among: all, linkOf: { _ in nil },
                                                           isReadOnly: { _ in false }, preferring: [weak[0].id])
        XCTAssertEqual(preferring.first?.id, weak[0].id)
        XCTAssertEqual(Set(preferring.map(\.id)), Set(weak.map(\.id)))
    }

    /// A large library stays quick: worked out once when the sheet opens.
    func testSuggestionsOverALargeLibrary() throws {
        let context = try TestStore.context()
        let text = String(repeating: "Lorem ipsum dolor sit amet, consectetur adipiscing elit. ", count: 100)
        let notes = (0..<3000).map { index -> Note in
            let note = EntryFixtures.note("Entry \(index)", text: text, in: context)
            note.pageText = text
            return note
        }
        let start = Date()
        _ = suggested(for: appointment(title: "Quarterly Review with Sam"), among: notes)
        let seconds = Date().timeIntervalSince(start)
        print("suggestions over 3000 entries: \(seconds) s")
        XCTAssertLessThan(seconds, 1.5)
    }
}
