import XCTest
@testable import Porridge

/// "Add All to Calendar…" (`CalendarAdding`) with a stand-in writer: no real calendar is read or written.
@MainActor
final class CalendarAddingTests: XCTestCase {
    private final class FakeWriter: CalendarEventWriter {
        var there: Set<String>? = []
        var failure: Error?
        var written: [[EventSuggestion]] = []
        var writtenTo: [String?] = []

        func calendars() -> (all: [CalendarChoice], defaultID: String?)? { nil }
        func existing(_ events: [EventSuggestion], in calendarID: String?) -> Set<String>? { there }
        func add(events: [EventSuggestion], to calendarID: String?) throws {
            if let failure { throw failure }
            written.append(events)
            writtenTo.append(calendarID)
        }
    }

    private struct Broken: LocalizedError { var errorDescription: String? { "disk full" } }

    private var berlin: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private let summary = """
    ## Termine
    - Training | 2027-01-03 10:00–13:00 | Halle |
    - Turnier | 2027-02-06 | Nordenham |
    - Camp | 2027-04-03 09:00 – 2027-04-04 16:00 | Westerstede |
    """

    private func makeNote() -> Note {
        let note = Note()
        note.createdAt = berlin.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 10))!
        note.summary = summary
        return note
    }

    func testChoosingAndUnchoosing() {
        let events = makeNote().pendingEventSuggestions
        XCTAssertEqual(CalendarAdding.chosen(events, deselected: []).map(\.title), ["Training", "Turnier", "Camp"])
        XCTAssertEqual(CalendarAdding.chosen(events, deselected: [events[1].key]).map(\.title), ["Training", "Camp"])
    }

    func testOnlyWhatWasWrittenIsMarked() throws {
        let note = makeNote()
        let events = note.pendingEventSuggestions
        let writer = FakeWriter()
        let chosen = CalendarAdding.chosen(events, deselected: [events[2].key])
        let outcome = try CalendarAdding.add(chosen, to: nil, access: .writeOnly, writer: writer)
        CalendarAdding.mark(outcome, on: note, in: nil)
        XCTAssertEqual(writer.written.count, 1, "in one go")
        XCTAssertEqual(writer.written.first?.map(\.title), ["Training", "Turnier"])
        XCTAssertEqual(note.pendingEventSuggestions.map(\.title), ["Camp"], "the one left out is still offered")
        XCTAssertEqual(outcome.message, "2 appointments added")
    }

    func testAFailureMarksNothing() {
        let note = makeNote()
        let events = note.pendingEventSuggestions
        let writer = FakeWriter()
        writer.failure = Broken()
        XCTAssertThrowsError(try CalendarAdding.add(events, to: nil, access: .full, writer: writer)) { error in
            XCTAssertEqual(error as? CalendarAdding.Failure, .writing("disk full"))
        }
        XCTAssertEqual(note.pendingEventSuggestions.count, 3)
        XCTAssertNil(note.todoSuggestionsRaw)
    }

    func testFullAccessSkipsWhatIsThereAndUsesTheChosenCalendar() throws {
        let note = makeNote()
        let events = note.pendingEventSuggestions
        let writer = FakeWriter()
        writer.there = [events[0].key]
        let outcome = try CalendarAdding.add(events, to: "work", access: .full, writer: writer)
        XCTAssertEqual(writer.written.first?.map(\.title), ["Turnier", "Camp"])
        XCTAssertEqual(writer.writtenTo, ["work"])
        XCTAssertEqual(outcome.message, "2 appointments added, 1 already in your calendar")
        CalendarAdding.mark(outcome, on: note, in: nil)
        XCTAssertTrue(note.pendingEventSuggestions.isEmpty, "what is already there is not offered again either")
    }

    func testWriteOnlyGoesToTheDefaultCalendarWithoutLooking() throws {
        let events = makeNote().pendingEventSuggestions
        let writer = FakeWriter()
        writer.there = [events[0].key]
        let outcome = try CalendarAdding.add(events, to: "work", access: .writeOnly, writer: writer)
        XCTAssertEqual(writer.writtenTo, [nil], "the default calendar")
        XCTAssertEqual(outcome.added.count, 3, "nothing can be read, nothing is skipped")
        XCTAssertTrue(CalendarAddAccess.full.canChooseCalendar)
        XCTAssertFalse(CalendarAddAccess.writeOnly.canChooseCalendar)
    }

    func testNoAccessWritesNothing() {
        let events = makeNote().pendingEventSuggestions
        for access in [CalendarAddAccess.denied, .notDetermined] {
            let writer = FakeWriter()
            XCTAssertThrowsError(try CalendarAdding.add(events, to: nil, access: access, writer: writer)) { error in
                XCTAssertEqual(error as? CalendarAdding.Failure, .denied)
            }
            XCTAssertTrue(writer.written.isEmpty)
        }
    }
}
