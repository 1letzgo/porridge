import XCTest
@testable import Porridge

/// iCalendar as the CalDAV provider reads and writes it (RFC 5545): lines, parameters, folding, escaping, dates, and a
/// `VTODO` read into the sync's fields and written back without losing what Porridge does not keep.
final class ICalendarTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    private let berlin = TimeZone(identifier: "Europe/Berlin")!

    private let foreign = """
    BEGIN:VCALENDAR\r
    VERSION:2.0\r
    PRODID:-//Nextcloud Tasks v0.16//EN\r
    BEGIN:VTIMEZONE\r
    TZID:Europe/Berlin\r
    END:VTIMEZONE\r
    BEGIN:VTODO\r
    UID:a1b2c3\r
    CREATED:20261120T080000Z\r
    SUMMARY:Call the plumber\\, then the landlord\r
    DESCRIPTION:Before noon\\n☐ number\\n☑ address\r
    CATEGORIES:Home,Urgent\r
    X-APPLE-SORT-ORDER:12345\r
    DUE;TZID=Europe/Berlin:20270105T150000\r
    PRIORITY:1\r
    STATUS:NEEDS-ACTION\r
    RRULE:FREQ=WEEKLY;BYDAY=MO\r
    ATTACH;FMTTYPE=text/plain;X-LABEL="a: b; c":https://example.com/file.txt\r
    BEGIN:VALARM\r
    ACTION:DISPLAY\r
    TRIGGER:-PT15M\r
    DESCRIPTION:Reminder\r
    END:VALARM\r
    END:VTODO\r
    END:VCALENDAR\r

    """

    // MARK: Lines

    func testParseKeepsEverythingInOrder() throws {
        let calendar = try XCTUnwrap(ICalendar.parse(foreign))
        XCTAssertEqual(calendar.name, "VCALENDAR")
        XCTAssertEqual(calendar.components.map(\.name), ["VTIMEZONE", "VTODO"])
        let todo = try XCTUnwrap(calendar.component("VTODO"))
        XCTAssertEqual(todo.property("SUMMARY")?.text, "Call the plumber, then the landlord")
        XCTAssertEqual(todo.property("ATTACH")?.param("X-LABEL"), "\"a: b; c\"", "a quoted parameter keeps : and ;")
        XCTAssertEqual(todo.property("ATTACH")?.value, "https://example.com/file.txt")
        XCTAssertEqual(todo.components.first?.name, "VALARM")
    }

    func testUnfoldAndFold() {
        XCTAssertEqual(ICalendar.unfold("SUMMARY:Hello\r\n  World\r\n\t again"), ["SUMMARY:Hello World again"])
        let long = "DESCRIPTION:" + String(repeating: "äöü ", count: 40)
        let folded = ICalendar.fold(long)
        for line in folded.components(separatedBy: "\r\n") {
            XCTAssertLessThanOrEqual(line.utf8.count, 75, "a folded line is at most 75 octets")
        }
        XCTAssertEqual(ICalendar.unfold(folded), [long], "folding never splits a character")
    }

    func testEscaping() {
        let text = "a; b, c\\d\nnext"
        XCTAssertEqual(ICalendar.escape(text), "a\\; b\\, c\\\\d\\nnext")
        XCTAssertEqual(ICalendar.unescape(ICalendar.escape(text)), text)
        XCTAssertEqual(ICalendar.unescape("line\\Nbreak"), "line\nbreak")
    }

    func testRoundTripOfAForeignResourceIsLossless() throws {
        let calendar = try XCTUnwrap(ICalendar.parse(foreign))
        let again = try XCTUnwrap(ICalendar.parse(ICalendar.serialize(calendar)))
        XCTAssertEqual(again, calendar)
    }

    // MARK: Dates

    func testDates() {
        XCTAssertEqual(ICalendar.readDate(ICalProperty("DUE", "20270105", params: [.init(name: "VALUE", value: "DATE")])), .day("2027-01-05"))
        XCTAssertEqual(ICalendar.readDate(ICalProperty("DUE", "20270105T150000"), in: berlin), .dayTime(day: "2027-01-05", hour: 15, minute: 0),
                       "floating: as written")
        XCTAssertEqual(ICalendar.readDate(ICalProperty("DUE", "20270105T230000Z"), in: berlin), .dayTime(day: "2027-01-06", hour: 0, minute: 0),
                       "UTC in the device's zone")
        XCTAssertEqual(ICalendar.readDate(ICalProperty("DUE", "20270105T150000", params: [.init(name: "TZID", value: "Europe/Berlin")]), in: utc),
                       .dayTime(day: "2027-01-05", hour: 14, minute: 0), "a TZID is converted")
        XCTAssertEqual(ICalendar.readDate(ICalProperty("DUE", "20270105T150000", params: [.init(name: "TZID", value: "W. Europe Standard Time")]), in: utc),
                       .dayTime(day: "2027-01-05", hour: 15, minute: 0), "an unknown TZID reads as floating")
        XCTAssertEqual(ICalendar.line(ICalendar.dueProperty(.day("2027-01-05"))), "DUE;VALUE=DATE:20270105")
        XCTAssertEqual(ICalendar.line(ICalendar.dueProperty(.dayTime(day: "2027-01-05", hour: 9, minute: 30))), "DUE:20270105T093000")
    }

    // MARK: VTODO

    func testFieldsOfAForeignTodo() throws {
        let todo = try XCTUnwrap(ICalendar.parse(foreign).flatMap(CalDAVTodo.todo))
        let fields = CalDAVTodo.fields(todo, zone: berlin)
        XCTAssertEqual(fields.title, "Call the plumber, then the landlord")
        XCTAssertEqual(fields.notes, "Before noon\n- [ ] number\n- [x] address")
        XCTAssertEqual(fields.due, .dayTime(day: "2027-01-05", hour: 15, minute: 0))
        XCTAssertEqual(fields.priority, "high")
        XCTAssertFalse(fields.isDone)
        XCTAssertEqual(fields.repeatRule, .unmapped("FREQ=WEEKLY;BYDAY=MO"))
        XCTAssertNil(CalDAVTodo.porridgeID(todo))
    }

    func testDoneByPercentOrCompleted() throws {
        let percent = ICalComponent("VTODO", properties: [ICalProperty("SUMMARY", "x"), ICalProperty("PERCENT-COMPLETE", "100")])
        XCTAssertTrue(CalDAVTodo.fields(percent).isDone)
        let status = ICalComponent("VTODO", properties: [ICalProperty("STATUS", "IN-PROCESS"), ICalProperty("PERCENT-COMPLETE", "100")])
        XCTAssertFalse(CalDAVTodo.fields(status).isDone, "a status says it first")
    }

    func testWritingKeepsWhatPorridgeDoesNotKeep() throws {
        let calendar = try XCTUnwrap(ICalendar.parse(foreign))
        let id = UUID()
        var fields = CalDAVTodo.fields(try XCTUnwrap(calendar.component("VTODO")), zone: berlin)
        let remote = fields
        // The to-do as Porridge has it: a rule it cannot read was not taken over.
        fields.repeatRule = nil
        fields.isDone = true
        fields.title = "Call the plumber"
        let payload = TaskSyncPlanner.remotePayload(fields, current: remote)
        let written = CalDAVTodo.updating(calendar, with: TaskWrite(fields: payload, porridgeID: id), now: Date(timeIntervalSince1970: 1_800_000_000))
        let todo = try XCTUnwrap(written.component("VTODO"))
        XCTAssertEqual(todo.property("STATUS")?.value, "COMPLETED")
        XCTAssertEqual(todo.property("COMPLETED")?.value, "20270115T080000Z")
        XCTAssertEqual(todo.property("SUMMARY")?.text, "Call the plumber")
        XCTAssertEqual(todo.property("CATEGORIES")?.value, "Home,Urgent")
        XCTAssertEqual(todo.property("X-APPLE-SORT-ORDER")?.value, "12345")
        XCTAssertNotNil(todo.property("ATTACH"))
        XCTAssertEqual(todo.property("RRULE")?.value, "FREQ=WEEKLY;BYDAY=MO", "a rule Porridge cannot read stays")
        XCTAssertEqual(todo.property("DUE")?.param("TZID"), "Europe/Berlin", "an unchanged due date stays as written")
        XCTAssertEqual(todo.components.map(\.name), ["VALARM"], "the alarm stays")
        XCTAssertEqual(written.component("VTIMEZONE"), calendar.component("VTIMEZONE"))
        XCTAssertEqual(CalDAVTodo.porridgeID(todo), id)

        // Opened again: COMPLETED goes.
        var reopened = fields
        reopened.isDone = false
        let open = CalDAVTodo.updating(written, with: TaskWrite(fields: TaskSyncPlanner.remotePayload(reopened, current: remote), porridgeID: id))
        XCTAssertNil(open.component("VTODO")?.property("COMPLETED"))
        XCTAssertEqual(open.component("VTODO")?.property("STATUS")?.value, "NEEDS-ACTION")
    }

    func testAnOwnRuleIsTakenAwayNeverWritten() throws {
        let simple = ICalComponent("VCALENDAR", components: [ICalComponent("VTODO", properties: [
            ICalProperty("UID", "x"), ICalProperty("SUMMARY", "Water"), ICalProperty("DUE", "20270104", params: [.init(name: "VALUE", value: "DATE")]),
            ICalProperty("RRULE", "FREQ=WEEKLY"),
        ])])
        let fields = CalDAVTodo.fields(try XCTUnwrap(simple.component("VTODO")))
        XCTAssertEqual(fields.repeatRule, .simple("week:1"))
        // The to-do keeps its own rhythm: the payload has no rule, and the task's goes.
        let payload = TaskSyncPlanner.remotePayload(fields, current: fields)
        XCTAssertNil(payload.repeatRule)
        let written = CalDAVTodo.updating(simple, with: TaskWrite(fields: payload, porridgeID: UUID()))
        XCTAssertNil(written.component("VTODO")?.property("RRULE"))
        // A new task never gets one.
        let new = CalDAVTodo.newCalendar(TaskWrite(fields: TaskFields(title: "New", repeatRule: .simple("day:1")), porridgeID: UUID()))
        XCTAssertNil(new.component("VTODO")?.property("RRULE"))
    }

    func testANewTaskCarriesItsEntry() throws {
        let id = UUID()
        let calendar = CalDAVTodo.newCalendar(TaskWrite(fields: TaskFields(title: "Buy milk", notes: "- [ ] oat", due: .day("2027-01-06"), priority: "low"),
                                                         porridgeID: id), now: Date(timeIntervalSince1970: 1_800_000_000))
        let text = ICalendar.serialize(calendar)
        XCTAssertTrue(text.contains("UID:porridge-\(id.uuidString)\r\n"))
        XCTAssertTrue(text.contains("DESCRIPTION:☐ oat\r\n"))
        XCTAssertTrue(text.contains("DUE;VALUE=DATE:20270106\r\n"))
        XCTAssertTrue(text.contains("PRIORITY:9\r\n"))
        XCTAssertTrue(text.contains("STATUS:NEEDS-ACTION\r\n"))
        let todo = try XCTUnwrap(ICalendar.parse(text).flatMap(CalDAVTodo.todo))
        XCTAssertEqual(CalDAVTodo.porridgeID(todo), id)
        XCTAssertEqual(CalDAVTodo.fields(todo), TaskFields(title: "Buy milk", notes: "- [ ] oat", due: .day("2027-01-06"), priority: "low"))
    }
}
