import XCTest
@testable import Porridge

/// The phone's round button right of the tab bar (owner, 2026-11-28): "+" on every page, the record button on a note
/// being edited, decided in one place (`TabBarAction.for`), and the slot an open note offers its dictation through.
@MainActor
final class TabBarActionTests: XCTestCase {
    func testPagesHavePlus() {
        let action = TabBarAction.for(.page)
        XCTAssertEqual(action, .add)
        XCTAssertEqual(action.symbol, "plus")
        XCTAssertEqual(action.label, "Add")
        XCTAssertEqual(action.identifier, "PlaceAdd")
        XCTAssertTrue(action.hasLongPress)
        XCTAssertTrue(action.isEnabled)
        XCTAssertFalse(action.isRecording)
    }

    func testANoteBeingEditedRecords() {
        let action = TabBarAction.for(.editingNote(.idle))
        XCTAssertEqual(action, .record)
        XCTAssertEqual(action.symbol, "mic.fill")
        XCTAssertEqual(action.label, "Record")
        XCTAssertEqual(action.identifier, "PlaceRecord")
        XCTAssertFalse(action.hasLongPress, "a long press on Record makes a note")
        XCTAssertFalse(action.isRecording)
    }

    func testARunningRecordingStopsAndPolishingWaits() {
        let stop = TabBarAction.for(.editingNote(.recording))
        XCTAssertEqual(stop, .stopRecording)
        XCTAssertEqual(stop.symbol, "stop.fill")
        XCTAssertEqual(stop.identifier, "PlaceRecord")
        XCTAssertTrue(stop.isRecording)
        XCTAssertTrue(stop.isEnabled)
        let polishing = TabBarAction.for(.editingNote(.polishing))
        XCTAssertEqual(polishing, .polishing)
        XCTAssertFalse(polishing.isEnabled, "a second tap would start again while the text is made")
        XCTAssertEqual(polishing.identifier, "PlaceRecord")
    }

    /// The slot: a note page offers its dictation, only that page takes it back (the next page may have offered already).
    func testSlotFollowsTheNoteInFront() {
        let slot = TabBarRecordSlot()
        XCTAssertEqual(slot.situation, .page)
        let first = UUID(), second = UUID()
        var toggled: [UUID] = []
        slot.offer(first, dictation: InlineDictation()) { toggled.append(first) }
        XCTAssertEqual(slot.situation, .editingNote(.idle))
        // A linked entry pushed over it offers before the first one's page disappears.
        slot.offer(second, dictation: InlineDictation()) { toggled.append(second) }
        slot.withdraw(first)
        XCTAssertEqual(slot.situation, .editingNote(.idle), "the covered note took the offer of the one in front")
        slot.perform()
        XCTAssertEqual(toggled, [second])
        // A page of the same note made once more and dropped at once leaves the page in front its offer.
        let stray = UUID()
        slot.offer(stray, dictation: InlineDictation()) { toggled.append(stray) }
        slot.withdraw(stray)
        slot.perform()
        XCTAssertEqual(toggled, [second, second])
        toggled = [second]
        slot.withdraw(second)
        XCTAssertEqual(slot.situation, .page)
        slot.perform()
        XCTAssertEqual(toggled, [second], "the button recorded with no note in front")
    }
}

/// The round button in the other places (owner, 2026-11-28): To-dos makes a to-do, Today records the meeting running
/// or about to begin, the chat page starts a new chat, choosing several hides the bar; precedence and the choice of
/// the appointment with fixed times.
@MainActor
final class TabBarPlacesTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_795_000_000)

    private func at(_ minutes: Double) -> Date { base.addingTimeInterval(minutes * 60) }

    private func appointment(_ id: String, from start: Double, to end: Double, allDay: Bool = false, declined: Bool = false) -> CalendarAppointment {
        var appointment = CalendarAppointment(id: id, title: id, start: at(start), end: at(end), isAllDay: allDay, calendarName: "Test")
        appointment.isDeclined = declined
        return appointment
    }

    private func place(_ page: ListPage, entryInFront: Bool = false, showsToday: Bool = true, meeting: CalendarAppointment? = nil, chat: Bool = false) -> TabBarPlace {
        TabBarPlace.of(page: page, entryInFront: entryInFront, showsToday: showsToday, meeting: meeting, chatHasConversation: chat)
    }

    func testPlacesKeepPlus() {
        for page: ListPage in [.inbox, .bowls, .settings, .project(UUID()), .today, .chat] {
            XCTAssertEqual(place(page), .page, "\(page) is no place of its own")
            XCTAssertEqual(TabBarAction.for(TabBarSituation(place: place(page))), .add)
        }
    }

    func testTodosMakesATodo() {
        XCTAssertEqual(place(.todos), .todos)
        let action = TabBarAction.for(TabBarSituation(place: .todos))
        XCTAssertEqual(action, .newTodo)
        XCTAssertEqual(action.label, "New To-do")
        XCTAssertEqual(action.identifier, "PlaceNewTodo")
        XCTAssertNotEqual(action.symbol, "plus")
        XCTAssertTrue(["checkmark.circle.badge.plus", "checklist"].contains(action.symbol))
        XCTAssertFalse(action.hasLongPress, "New To-do has no long press")
        XCTAssertTrue(action.isEnabled)
        XCTAssertTrue(action.showsBar)
    }

    /// New To-do is green like the to-dos (owner, 2026-11-28: "sollte button grün sein nicht blau"), every other
    /// action keeps the sky.
    func testNewTodoIsGreenTheOthersSky() {
        XCTAssertEqual(TabBarAction.newTodo.tint, .brandTask)
        let appointment = CalendarAppointment(id: "m", title: "m", start: base, end: at(30), isAllDay: false, calendarName: "Test")
        let others: [TabBarAction] = [.add, .recordMeeting(appointment), .newChat, .openChat, .record, .stopRecording, .polishing, .hidden]
        for action in others {
            XCTAssertEqual(action.tint, .brandSky, "\(action)")
        }
    }

    func testTodayRecordsTheMeetingOnlyOnToday() {
        let meeting = appointment("Standup", from: 0, to: 30)
        XCTAssertEqual(place(.today, meeting: meeting), .meeting(meeting))
        XCTAssertEqual(place(.today, showsToday: false, meeting: meeting), .page, "another day shows Record Meeting")
        XCTAssertEqual(place(.inbox, meeting: meeting), .page)
        let action = TabBarAction.for(TabBarSituation(place: .meeting(meeting)))
        XCTAssertEqual(action, .recordMeeting(meeting))
        XCTAssertEqual(action.label, "Record Meeting")
        XCTAssertEqual(action.identifier, "PlaceRecordMeeting")
        XCTAssertEqual(action.symbol, "mic.fill")
        XCTAssertFalse(action.hasLongPress)
        XCTAssertFalse(action.isRecording)
    }

    func testChatStartsANewChatOnlyWithAConversation() {
        XCTAssertEqual(place(.chat, chat: true), .chat)
        XCTAssertEqual(place(.chat, chat: false), .page, "New Chat at a new chat's start changes nothing")
        let action = TabBarAction.for(TabBarSituation(place: .chat))
        XCTAssertEqual(action, .newChat)
        XCTAssertEqual(action.label, "New Chat")
        XCTAssertEqual(action.identifier, "PlaceNewChat")
        XCTAssertEqual(action.symbol, "square.and.pencil")
        XCTAssertFalse(action.hasLongPress)
    }

    /// Search goes to the chat (owner, 2026-11-28: "Nutze den "+" auf Search um zu Chat zu Wechseln"), as the Chat pill
    /// in its bar; Settings on Search's stack and an entry over it keep "+".
    func testSearchGoesToTheChat() {
        XCTAssertEqual(place(.search), .search)
        XCTAssertEqual(place(.settings), .page)
        XCTAssertEqual(place(.search, entryInFront: true), .page)
        let action = TabBarAction.for(TabBarSituation(place: .search))
        XCTAssertEqual(action, .openChat)
        XCTAssertEqual(action.label, "Chat")
        XCTAssertEqual(action.identifier, "PlaceOpenChat")
        XCTAssertNotEqual(action.identifier, "PlaceChat", "the Chat pill in Search's bar has that identifier")
        XCTAssertEqual(action.symbol, Places.chatSymbol)
        XCTAssertEqual(action.tint, .brandSky)
        XCTAssertFalse(action.hasLongPress)
        XCTAssertTrue(action.isEnabled)
    }

    func testAnEntryInFrontIsNoPlace() {
        let meeting = appointment("Standup", from: 0, to: 30)
        XCTAssertEqual(place(.todos, entryInFront: true), .page)
        XCTAssertEqual(place(.today, entryInFront: true, meeting: meeting), .page)
        XCTAssertEqual(place(.chat, entryInFront: true, chat: true), .page)
    }

    /// Choosing several > a running dictation (stop) > the note's page > the place.
    func testPrecedence() {
        let meeting = appointment("Standup", from: 0, to: 30)
        for spot: TabBarPlace in [.page, .todos, .meeting(meeting), .chat, .search] {
            for phase: InlineDictation.Phase? in [nil, .idle, .recording, .polishing] {
                let selecting = TabBarAction.for(TabBarSituation(place: spot, note: phase, isSelecting: true))
                XCTAssertEqual(selecting, .hidden, "choosing several does not hide the button")
                XCTAssertFalse(selecting.showsBar)
                XCTAssertFalse(selecting.isEnabled)
            }
            XCTAssertEqual(TabBarAction.for(TabBarSituation(place: spot, note: .recording)), .stopRecording)
            XCTAssertEqual(TabBarAction.for(TabBarSituation(place: spot, note: .idle)), .record)
            XCTAssertEqual(TabBarAction.for(TabBarSituation(place: spot, note: .polishing)), .polishing)
        }
    }

    func testTheMeetingRunningOrAboutToBegin() {
        let standup = appointment("Standup", from: 0, to: 30)
        // Ten minutes before the start to its end.
        XCTAssertNil(TabBarMeeting.pick([standup], now: at(-10.5)))
        XCTAssertEqual(TabBarMeeting.pick([standup], now: at(-10)), standup)
        XCTAssertEqual(TabBarMeeting.pick([standup], now: at(-3)), standup)
        XCTAssertEqual(TabBarMeeting.pick([standup], now: at(15)), standup)
        XCTAssertNil(TabBarMeeting.pick([standup], now: at(30)), "an appointment that ended is recorded")
        XCTAssertNil(TabBarMeeting.pick([], now: at(0)))
    }

    func testTheRunningOneComesBeforeTheNext() {
        let long = appointment("Workshop", from: -60, to: 60)
        let review = appointment("Review", from: -10, to: 20)
        let next = appointment("Call", from: 5, to: 35)
        XCTAssertEqual(TabBarMeeting.pick([next, long], now: at(0)), long, "the next one came before the running one")
        XCTAssertEqual(TabBarMeeting.pick([long, review, next], now: at(0)), review, "of two running not the one begun last")
        let later = appointment("Lunch", from: 8, to: 60)
        XCTAssertEqual(TabBarMeeting.pick([later, next], now: at(0)), next, "of two about to begin not the first")
    }

    func testAllDayAndDeclinedDoNotCount() {
        let allDay = appointment("Holiday", from: -600, to: 600, allDay: true)
        let declined = appointment("Declined", from: -5, to: 25, declined: true)
        XCTAssertNil(TabBarMeeting.pick([allDay, declined], now: at(0)))
        XCTAssertNil(TabBarMeeting.nextChange([allDay, declined], now: at(0)))
    }

    func testTheButtonChangesAtLeadStartAndEnd() {
        let standup = appointment("Standup", from: 0, to: 30)
        XCTAssertEqual(TabBarMeeting.nextChange([standup], now: at(-60)), at(-10))
        XCTAssertEqual(TabBarMeeting.nextChange([standup], now: at(-10)), at(0))
        XCTAssertEqual(TabBarMeeting.nextChange([standup], now: at(5)), at(30))
        XCTAssertNil(TabBarMeeting.nextChange([standup], now: at(30)))
    }
}
