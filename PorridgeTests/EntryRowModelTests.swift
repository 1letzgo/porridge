import SwiftData
import XCTest
@testable import Porridge

/// The footer of an entry's row in a list (`EntryRowModel`), the one both the iPhone and the Mac draw, and the color
/// of an entry's kind (`Note.kindColor`).
@MainActor
final class EntryRowModelTests: XCTestCase {
    private typealias F = EntryFixtures

    func testKindColorKeepsTheOneRule() throws {
        let context = try TestStore.context()
        XCTAssertEqual(F.note(in: context).kindColor, .sky)
        XCTAssertEqual(F.todo(in: context).kindColor, .task)
        XCTAssertEqual(F.link(in: context).kindColor, .link)
        XCTAssertEqual(F.meeting(in: context).kindColor, .navy)
        XCTAssertEqual(F.pdf(in: context).kindColor, .navy, "a stored file is navy")
        XCTAssertEqual(F.image(in: context).kindColor, .navy, "a shared picture is a stored file")
        // A to-do wins over a link; a link over a recording.
        let todoLink = F.link(in: context)
        todoLink.todoState = .open
        XCTAssertEqual(todoLink.kindColor, .task)
        let recordedLink = F.meeting(in: context)
        recordedLink.url = "https://example.com"
        XCTAssertEqual(recordedLink.kindColor, .link)
    }

    func testPlainNoteSaysItsDate() throws {
        let context = try TestStore.context()
        let note = F.note(in: context)
        let model = EntryRowModel(note, style: .phone)
        XCTAssertEqual(model.parts.map(\.role), [.date])
        XCTAssertEqual(model.parts[0].text, note.updatedAt.formatted(.dateTime.day().month(.abbreviated)) + " " + note.updatedAt.formatted(.dateTime.hour().minute()))
        XCTAssertNil(model.badge)
        XCTAssertNil(model.activity)
    }

    func testTrashCountdownTakesThePlaceOfTheDate() throws {
        let context = try TestStore.context()
        let note = F.note(in: context)
        let now = Date()
        note.deletedAt = now.addingTimeInterval(-5 * 86_400)
        let model = EntryRowModel(note, showsInboxAge: true, style: .mac, now: now)
        XCTAssertEqual(model.parts.map(\.role), [.trashCountdown])
        XCTAssertEqual(model.parts[0].text, "\(NoteStore.trashDays - 5) days left")
        XCTAssertEqual(model.parts[0].tone, .danger)
        note.deletedAt = now.addingTimeInterval(-Double(NoteStore.trashDays) * 86_400)
        XCTAssertEqual(EntryRowModel(note, style: .phone, now: now).parts[0].text, "Deleted tomorrow")
    }

    func testInboxAgeOnlyInTheInboxAndGivesWay() throws {
        let context = try TestStore.context()
        let note = F.note(in: context)
        let now = Date()
        note.createdAt = now.addingTimeInterval(-3 * 86_400)
        XCTAssertEqual(EntryRowModel(note, style: .phone, now: now).parts.map(\.role), [.date])
        let inbox = EntryRowModel(note, showsInboxAge: true, style: .phone, now: now)
        XCTAssertEqual(inbox.parts.map(\.role), [.date, .inboxAge])
        XCTAssertEqual(inbox.parts[1].text, "3 days")
        XCTAssertEqual(inbox.parts[1].symbol, "hourglass")
        XCTAssertTrue(inbox.parts[1].givesWayWhenNarrow)
        XCTAssertFalse(inbox.parts[0].givesWayWhenNarrow)
    }

    func testDueDayTonesAndTheDifferencesOfTheTwoInterfaces() throws {
        let context = try TestStore.context()
        let late = F.todo(due: F.day(-2), in: context)
        late.todoRepeat = .daily
        late.setMark(.remind, TodoReminder(day: F.day(-2), hour: 9, minute: 0).raw)
        let phone = EntryRowModel(late, style: .phone)
        XCTAssertEqual(phone.parts.map(\.role), [.date, .dueDay, .repeats, .reminder])
        XCTAssertEqual(phone.parts[1].symbol, "calendar.badge.exclamationmark")
        XCTAssertEqual(phone.parts[1].tone, .danger)
        XCTAssertTrue(phone.parts[1].isBold)
        XCTAssertTrue(phone.parts[3].isBold, "the iPhone's due group is bold as one")
        XCTAssertEqual(phone.parts[3].symbol, "bell")
        // The Mac: no repeat symbol, the bell's time not bold.
        let mac = EntryRowModel(late, style: .mac)
        XCTAssertEqual(mac.parts.map(\.role), [.date, .dueDay, .reminder])
        XCTAssertEqual(mac.parts[2].tone, .danger)
        XCTAssertFalse(mac.parts[2].isBold)

        let today = F.todo(due: F.day(0), in: context)
        XCTAssertEqual(EntryRowModel(today, style: .phone).parts[1].tone, .task)
        let later = F.todo(due: F.day(9), in: context)
        let laterPart = EntryRowModel(later, style: .phone).parts[1]
        XCTAssertEqual(laterPart.tone, .secondary)
        XCTAssertEqual(laterPart.symbol, "calendar")
        XCTAssertFalse(laterPart.isBold)
        // A done one is never marked.
        late.todoState = .done
        let done = EntryRowModel(late, style: .phone).parts.first { $0.role == .dueDay }
        XCTAssertEqual(done?.tone, .secondary)
        XCTAssertEqual(done?.symbol, "calendar")
    }

    func testAgendaRowLeavesTheDayToItsHead() throws {
        let context = try TestStore.context()
        let todo = F.todo(due: F.day(0), in: context)
        todo.todoRepeat = .daily
        let model = EntryRowModel(todo, agenda: .init(showsDueDay: false), style: .phone)
        XCTAssertEqual(model.parts.map(\.role), [.repeats], "no date, no day; repeat stays; no \"Inbox\" (a bowl's agenda)")
        let overdueBlock = EntryRowModel(todo, agenda: .init(showsDueDay: true), style: .mac)
        XCTAssertEqual(overdueBlock.parts.map(\.role), [.dueDay])
        // A to-do in a bowl names it where it is asked to.
        let named = EntryRowModel(todo, bucketNames: ["Kitchen"], agenda: .init(showsDueDay: false), style: .phone)
        XCTAssertEqual(named.parts.map(\.role), [.repeats, .bowls])
        XCTAssertEqual(named.parts[1].tone, .bowl)
    }

    func testTodoNamingItsBowlsLetsTheDateGo() throws {
        let context = try TestStore.context()
        let todo = F.todo(text: "- [x] One\n- [ ] Two", in: context)
        let model = EntryRowModel(todo, bucketNames: ["Kitchen", "House"], style: .phone)
        XCTAssertEqual(model.parts.map(\.role), [.progress, .bowls])
        XCTAssertEqual(model.parts[0].text, "1/2")
        XCTAssertEqual(model.parts[0].progress, Todos.Progress(done: 1, total: 2))
        XCTAssertEqual(model.parts[0].tone, .secondary)
        XCTAssertEqual(model.parts[1].text, "Kitchen, House")
        // A note naming its bowls keeps its date.
        let note = F.note(in: context)
        XCTAssertEqual(EntryRowModel(note, bucketNames: ["Kitchen"], style: .mac).parts.map(\.role), [.date, .bowls])
        todo.text = "- [x] One\n- [x] Two"
        XCTAssertEqual(EntryRowModel(todo, style: .phone).parts.first { $0.role == .progress }?.tone, .task)
    }

    func testSiteSpeakersAndActivityAsEachInterfaceShowsThem() throws {
        let context = try TestStore.context()
        let link = F.link(in: context)
        XCTAssertEqual(EntryRowModel(link, style: .phone).parts.last?.symbol, "link")
        XCTAssertNil(EntryRowModel(link, style: .mac).parts.last?.symbol)
        XCTAssertTrue(EntryRowModel(link, style: .mac).parts.last?.givesWayWhenNarrow == true)

        let meeting = F.meeting(speakers: ["Sam", "Anna", "Ben"], in: context)
        let phone = EntryRowModel(meeting, activity: "Changed by Anna", style: .phone)
        XCTAssertEqual(phone.parts.map(\.role), [.date, .duration, .speakers])
        XCTAssertEqual(phone.parts[2].text, "3")
        XCTAssertEqual(phone.parts[2].symbol, "person.2.fill")
        XCTAssertEqual(phone.activity, "Changed by Anna", "the iPhone shows it on a line of its own")
        let mac = EntryRowModel(meeting, activity: "Changed by Anna", style: .mac)
        XCTAssertEqual(mac.parts.map(\.role), [.date, .duration, .speakers, .activity])
        XCTAssertEqual(mac.parts[2].text, "3 speakers")
        XCTAssertEqual(mac.parts[3].tone, .bowl)
        XCTAssertTrue(mac.parts[3].isBold)
        XCTAssertNil(mac.activity)
        // One speaker is not counted.
        let alone = F.meeting(speakers: ["Sam"], in: context)
        XCTAssertEqual(EntryRowModel(alone, style: .phone).parts.map(\.role), [.date, .duration])
    }

    func testBadgeOrder() throws {
        let context = try TestStore.context()
        let meeting = F.meeting(in: context)
        meeting.summary = "## Summary\nDone."
        meeting.statusRaw = ProcessingStatus.failed.rawValue
        XCTAssertEqual(EntryRowModel(meeting, stage: "Transcribing…", style: .phone).badge, .init(kind: .processing, text: "Transcribing…"))
        XCTAssertEqual(EntryRowModel(meeting, stage: "Transcribing…", style: .phone).badge?.isSpinning, true)
        XCTAssertEqual(EntryRowModel(meeting, suggestedTodos: 2, style: .phone).badge, .init(kind: .failed, text: "Failed", symbol: "exclamationmark.triangle.fill"))
        meeting.statusRaw = ProcessingStatus.recorded.rawValue
        XCTAssertEqual(EntryRowModel(meeting, audioIsLocal: true, style: .phone).badge, .init(kind: .waiting, text: "Waiting for transcription", symbol: "clock"))
        XCTAssertEqual(EntryRowModel(meeting, audioIsLocal: false, style: .phone).badge,
                       .init(kind: .waiting, text: "Processing on another device", symbol: "laptopcomputer.and.iphone"))
        meeting.statusRaw = ProcessingStatus.ready.rawValue
        // Every state but processing (a spinner) has its symbol, iPhone and Mac alike; the words are only spoken.
        for style in [EntryRowModel.Style.phone, .mac] {
            XCTAssertEqual(EntryRowModel(meeting, suggestedTodos: 1, style: style).badge, .init(kind: .suggestedTodos, text: "1 suggested to-do", symbol: "checklist", count: 1))
            XCTAssertEqual(EntryRowModel(meeting, suggestedTodos: 3, style: style).badge, .init(kind: .suggestedTodos, text: "3 suggested to-dos", symbol: "checklist", count: 3))
            XCTAssertEqual(EntryRowModel(meeting, style: style).badge, .init(kind: .summarized, text: "Summarized", symbol: "text.badge.checkmark"))
        }
        meeting.summary = nil
        XCTAssertNil(EntryRowModel(meeting, style: .mac).badge)
    }

    func testDueAccessibility() throws {
        let context = try TestStore.context()
        XCTAssertEqual(EntryRowModel.dueAccessibility(F.todo(in: context)), "")
        let today = F.todo(due: F.day(0), in: context)
        XCTAssertEqual(EntryRowModel.dueAccessibility(today), "Due Today")
        let late = F.todo(due: F.day(-1), in: context)
        late.todoRepeat = .daily
        XCTAssertEqual(EntryRowModel.dueAccessibility(late), "Overdue, due Yesterday, repeats \(TodoRepeat.daily.title)")
    }
    /// An entry under its appointment says one thing at the end of its line (owner, 2026-11-30: chose proposal A): the
    /// time it was made today, else its day; a to-do its due day, green while open, red once late, grey once done, and
    /// nothing without a due day.
    func testLinkedDetailUnderAnAppointment() throws {
        let context = try TestStore.context()
        let calendar = Calendar.current
        let now = Date()
        let note = F.note(in: context)
        note.createdAt = now
        let today = try XCTUnwrap(EntryRowModel.linkedDetail(note, now: now))
        XCTAssertEqual(today.role, .date)
        XCTAssertEqual(today.text, now.formatted(.dateTime.hour().minute()))
        XCTAssertEqual(today.tone, .secondary)
        let earlier = try XCTUnwrap(calendar.date(byAdding: .day, value: -3, to: now))
        note.createdAt = earlier
        XCTAssertEqual(EntryRowModel.linkedDetail(note, now: now)?.text, earlier.formatted(.dateTime.day().month(.abbreviated)))

        XCTAssertNil(EntryRowModel.linkedDetail(F.todo(in: context), now: now), "a to-do without a due day says nothing")
        let soon = F.todo(due: F.day(3), in: context)
        let open = try XCTUnwrap(EntryRowModel.linkedDetail(soon, now: now))
        XCTAssertEqual(open.role, .dueDay)
        XCTAssertEqual(open.text, Todos.dueLabel(F.day(3), now: now))
        XCTAssertEqual(open.tone, .task)
        XCTAssertTrue(open.isBold)
        let late = F.todo(due: F.day(-2), in: context)
        XCTAssertEqual(EntryRowModel.linkedDetail(late, now: now)?.tone, .danger)
        soon.todoState = .done
        let done = try XCTUnwrap(EntryRowModel.linkedDetail(soon, now: now))
        XCTAssertEqual(done.tone, .secondary)
        XCTAssertFalse(done.isBold)
    }
    /// VoiceOver's text of an entry under its appointment names its kind once, pinned or not, to-do or not, with a
    /// state or a detail (found by the full test run on 7c39e3d, 2026-12-01: "Note, Note, …" on a pinned one).
    func testLinkedEntrySaysItsKindOnce() throws {
        let context = try TestStore.context()
        let now = Date()
        let note = F.note("Minutes", in: context)
        note.createdAt = now
        note.isPinned = true
        let time = now.formatted(.dateTime.hour().minute())
        XCTAssertEqual(EntryRowModel.linkedAccessibilityLabel(note, badge: nil, now: now), "Note, Pinned, Minutes, \(time)")
        note.isPinned = false
        XCTAssertEqual(EntryRowModel.linkedAccessibilityLabel(note, badge: nil, now: now), "Note, Minutes, \(time)")

        let todo = F.todo("Send slides", due: F.day(0), in: context)
        todo.todoPriority = .high
        todo.isPinned = true
        XCTAssertEqual(EntryRowModel.linkedAccessibilityLabel(todo, badge: nil, now: now),
                       "To-do, Pinned, High priority, Send slides, \(EntryRowModel.dueAccessibility(todo))")
        let plain = F.todo("Plain", in: context)
        XCTAssertEqual(EntryRowModel.linkedAccessibilityLabel(plain, badge: nil, now: now), "To-do, Plain", "no due day, no detail")

        let badge = EntryRowModel.Badge(kind: .processing, text: "Transcribing…")
        XCTAssertEqual(EntryRowModel.linkedAccessibilityLabel(note, badge: badge, now: now), "Note, Minutes, Transcribing…", "the state in place of the time")
        for label in [EntryRowModel.linkedAccessibilityLabel(note, badge: badge, now: now), EntryRowModel.linkedAccessibilityLabel(todo, badge: nil, now: now)] {
            let words = label.components(separatedBy: ", ")
            XCTAssertEqual(words.filter { $0 == "Note" || $0 == "To-do" }.count, 1, label)
        }
    }

    /// The fluchten of an entry under its appointment: its symbol where the appointment's title starts (tile and gap,
    /// the tile at most 42 pt), its title 26 pt after that at the default text size.
    func testLinkedEntryFluchten() {
        XCTAssertEqual(ThingsRowIcon.titleLeading(scaledSize: ThingsRowIcon.size), ThingsRowIcon.inset)
        XCTAssertEqual(ThingsRowIcon.titleLeading(scaledSize: 60), ThingsRowIcon.maxSize + ThingsRowIcon.spacing)
        XCTAssertEqual(LinkedEntryLayout.textOffset(scaledSymbol: LinkedEntryLayout.symbolWidth), 26)
        XCTAssertEqual(LinkedEntryLayout.textOffset(scaledSymbol: 40), LinkedEntryLayout.maxSymbolWidth + LinkedEntryLayout.symbolGap)
        XCTAssertEqual(LinkedEntryLayout.minHeight + 2 * 10, 44)
    }
}
