import XCTest
@testable import Porridge

/// Appointments of CalDAV calendars: repeat rules rolled out here (summer time in Europe/Berlin, counts, ends,
/// weekdays, days of the month, exceptions), dates of every kind, declined and cancelled ones, and the calendars of an
/// account read into the cache (`CalendarHub`) against the CalDAV server in memory.
final class CalDAVCalendarTests: XCTestCase {
    private let berlin = TimeZone(identifier: "Europe/Berlin")!
    private let utc = TimeZone(identifier: "UTC")!

    private func date(_ text: String, _ zone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = zone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = text.count > 10 ? "yyyy-MM-dd HH:mm" : "yyyy-MM-dd"
        return f.date(from: text)!
    }

    private func wall(_ d: Date, _ zone: TimeZone) -> String {
        let f = DateFormatter()
        f.timeZone = zone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: d)
    }

    private let source = CalDAVEvents.Source(calendarID: "caldav:acc:/cal/work/", calendarName: "Work", colorHex: "#1BADF8", user: "anna@example.com")

    private func resource(_ events: String, tz: Bool = true) -> CalDAVResource {
        let timezone = tz ? "BEGIN:VTIMEZONE\r\nTZID:Europe/Berlin\r\nEND:VTIMEZONE\r\n" : ""
        return CalDAVResource(href: "/cal/work/x.ics", etag: "\"1\"", data: "BEGIN:VCALENDAR\r\nVERSION:2.0\r\n\(timezone)\(events)END:VCALENDAR\r\n")
    }

    // MARK: Rules

    func testWeeklyKeepsItsTimeAcrossSummerTime() throws {
        let rule = try XCTUnwrap(RecurrenceRule.parse("FREQ=WEEKLY;COUNT=4", zone: berlin))
        let start = date("2027-03-18 10:00", berlin)
        let all = rule.occurrences(from: start, zone: berlin, until: date("2027-12-31", berlin))
        XCTAssertEqual(all.map { wall($0, berlin) }, ["2027-03-18 10:00", "2027-03-25 10:00", "2027-04-01 10:00", "2027-04-08 10:00"],
                       "10:00 stays 10:00 after the change on 28 March")
        XCTAssertEqual(all[2].timeIntervalSince(all[1]), 7 * 86400 - 3600, "the week of the change is an hour shorter")
    }

    func testWeekdaysIntervalUntilAndMonthDays() throws {
        let weekdays = try XCTUnwrap(RecurrenceRule.parse("FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,TH;UNTIL=20270125T235959Z", zone: berlin))
        let start = date("2027-01-04 09:00", berlin) // a Monday
        XCTAssertEqual(weekdays.occurrences(from: start, zone: berlin, until: date("2027-12-31", berlin)).map { wall($0, berlin) },
                       ["2027-01-04 09:00", "2027-01-07 09:00", "2027-01-18 09:00", "2027-01-21 09:00"])
        let monthly = try XCTUnwrap(RecurrenceRule.parse("FREQ=MONTHLY;BYMONTHDAY=31;COUNT=3", zone: berlin))
        XCTAssertEqual(monthly.occurrences(from: date("2027-01-31 08:00", berlin), zone: berlin, until: date("2027-12-31", berlin)).map { wall($0, berlin) },
                       ["2027-01-31 08:00", "2027-03-31 08:00", "2027-05-31 08:00"], "months without a 31st are skipped")
        let yearly = try XCTUnwrap(RecurrenceRule.parse("FREQ=YEARLY", zone: berlin))
        XCTAssertEqual(yearly.occurrences(from: date("2028-02-29 12:00", berlin), zone: berlin, until: date("2033-01-01", berlin)).map { wall($0, berlin) },
                       ["2028-02-29 12:00", "2032-02-29 12:00"], "29 February only in leap years")
        let daily = try XCTUnwrap(RecurrenceRule.parse("FREQ=DAILY;INTERVAL=3", zone: utc))
        let old = daily.occurrences(from: date("2015-01-01 07:00", utc), zone: utc, after: date("2027-01-10", utc), until: date("2027-01-20", utc))
        XCTAssertTrue(old.allSatisfy { $0 >= date("2027-01-03", utc) }, "only the window's occurrences are kept of a long series")
        XCTAssertFalse(old.isEmpty)
    }

    func testRulesNotRolledOutHere() {
        XCTAssertNil(RecurrenceRule.parse("FREQ=MONTHLY;BYDAY=2MO", zone: berlin))
        XCTAssertNil(RecurrenceRule.parse("FREQ=YEARLY;BYWEEKNO=20", zone: berlin))
        XCTAssertNil(RecurrenceRule.parse("FREQ=MONTHLY;BYSETPOS=-1;BYDAY=FR", zone: berlin))
        XCTAssertNil(RecurrenceRule.parse("FREQ=HOURLY", zone: berlin))
    }

    // MARK: Appointments

    func testSeriesWithExceptionsMovedAndCancelledOccurrences() {
        let events = """
        BEGIN:VEVENT\r
        UID:standup\r
        SUMMARY:Standup\r
        DTSTART;TZID=Europe/Berlin:20270104T091500\r
        DTEND;TZID=Europe/Berlin:20270104T093000\r
        RRULE:FREQ=DAILY;COUNT=5\r
        EXDATE;TZID=Europe/Berlin:20270105T091500\r
        END:VEVENT\r
        BEGIN:VEVENT\r
        UID:standup\r
        RECURRENCE-ID;TZID=Europe/Berlin:20270106T091500\r
        SUMMARY:Standup (moved)\r
        DTSTART;TZID=Europe/Berlin:20270106T110000\r
        DTEND;TZID=Europe/Berlin:20270106T111500\r
        END:VEVENT\r
        BEGIN:VEVENT\r
        UID:standup\r
        RECURRENCE-ID;TZID=Europe/Berlin:20270107T091500\r
        STATUS:CANCELLED\r
        SUMMARY:Standup\r
        DTSTART;TZID=Europe/Berlin:20270107T091500\r
        END:VEVENT\r

        """
        let list = CalDAVEvents.appointments([resource(events)], source: source, from: date("2027-01-01", berlin), to: date("2027-02-01", berlin), zone: berlin)
        XCTAssertEqual(list.map { "\(wall($0.start, berlin)) \($0.title)" },
                       ["2027-01-04 09:15 Standup", "2027-01-06 11:00 Standup (moved)", "2027-01-08 09:15 Standup"])
        XCTAssertEqual(list.first?.seriesID, "standup", "the series is the iCalendar UID")
        XCTAssertEqual(list.first?.calendarID, "caldav:acc:/cal/work/")
        XCTAssertEqual(list.first?.end.timeIntervalSince(list[0].start), 15 * 60)
        XCTAssertTrue(list.allSatisfy { $0.isRecurring })
    }

    func testDatesOfEveryKind() {
        let events = """
        BEGIN:VEVENT\r
        UID:trip\r
        SUMMARY:Trip\r
        DTSTART;VALUE=DATE:20270110\r
        DTEND;VALUE=DATE:20270113\r
        END:VEVENT\r
        BEGIN:VEVENT\r
        UID:call\r
        SUMMARY:Call\r
        DTSTART:20270111T140000Z\r
        DURATION:PT45M\r
        END:VEVENT\r
        BEGIN:VEVENT\r
        UID:floating\r
        SUMMARY:Lunch\r
        DTSTART:20270111T123000\r
        DTEND:20270111T133000\r
        END:VEVENT\r
        BEGIN:VEVENT\r
        UID:birthday\r
        SUMMARY:Birthday\r
        DTSTART;VALUE=DATE:20250111\r
        RRULE:FREQ=YEARLY\r
        END:VEVENT\r

        """
        let list = CalDAVEvents.appointments([resource(events)], source: source, from: date("2027-01-11", berlin), to: date("2027-01-12", berlin), zone: berlin)
        let trip = list.first { $0.title == "Trip" }
        XCTAssertEqual(trip?.isAllDay, true)
        XCTAssertEqual(trip.map { $0.end.timeIntervalSince($0.start) }, 3 * 86400, "three days, the end exclusive")
        XCTAssertEqual(list.first { $0.title == "Call" }.map { wall($0.start, berlin) }, "2027-01-11 15:00", "UTC in Berlin's time")
        XCTAssertEqual(list.first { $0.title == "Lunch" }.map { wall($0.start, berlin) }, "2027-01-11 12:30", "floating as written")
        XCTAssertEqual(list.first { $0.title == "Birthday" }.map { wall($0.start, berlin) }, "2027-01-11 00:00", "a yearly all-day series")
    }

    func testDeclinedCancelledPeopleAndVideo() {
        let events = """
        BEGIN:VEVENT\r
        UID:declined\r
        SUMMARY:Declined\r
        DTSTART:20270111T090000Z\r
        DTEND:20270111T100000Z\r
        ATTENDEE;PARTSTAT=DECLINED:mailto:anna@example.com\r
        END:VEVENT\r
        BEGIN:VEVENT\r
        UID:cancelled\r
        SUMMARY:Cancelled\r
        STATUS:CANCELLED\r
        DTSTART:20270111T110000Z\r
        DTEND:20270111T120000Z\r
        END:VEVENT\r
        BEGIN:VEVENT\r
        UID:meeting\r
        SUMMARY:Planning\r
        DTSTART:20270111T130000Z\r
        DTEND:20270111T140000Z\r
        ORGANIZER;CN=Tom Weber:mailto:tom@example.com\r
        ATTENDEE;PARTSTAT=ACCEPTED:mailto:anna@example.com\r
        ATTENDEE;CN="Mia K.";PARTSTAT=NEEDS-ACTION:mailto:mia@example.com\r
        ATTENDEE;CUTYPE=ROOM;CN=Room 4:mailto:room4@example.com\r
        LOCATION:https://zoom.us/j/123456\r
        END:VEVENT\r

        """
        let list = CalDAVEvents.appointments([resource(events, tz: false)], source: source, from: date("2027-01-11", utc), to: date("2027-01-12", utc), zone: utc)
        XCTAssertEqual(list.map(\.title), ["Planning"], "declined by the user and cancelled ones are left out")
        XCTAssertEqual(list.first?.attendees, ["Tom Weber", "Mia K."], "the organizer, the other people, no room, not the user")
        XCTAssertNotNil(list.first?.videoURL)
    }

    // MARK: EventKit and the cache together

    func testAnAppointmentInBothCountsOnceAsEventKits() {
        let start = date("2027-01-11 10:00", utc)
        let fromEventKit = CalendarAppointment(id: "ek-1", title: "Planning", start: start, end: start.addingTimeInterval(3600), isAllDay: false,
                                               calendarName: "Work", calendarID: "EK-WORK", externalID: "planning-uid")
        let fromCache = CalendarAppointment(id: "planning-uid|1", title: "Planning", start: start, end: start.addingTimeInterval(3600), isAllDay: false,
                                            calendarName: "Work", calendarID: "caldav:acc:/cal/work/", externalID: "planning-uid")
        let other = CalendarAppointment(id: "other|1", title: "Lunch", start: start.addingTimeInterval(7200), end: start.addingTimeInterval(9000), isAllDay: false,
                                        calendarName: "Work", calendarID: "caldav:acc:/cal/work/", externalID: "other")
        let merged = CalendarHub.merged(eventKit: [fromEventKit], cached: [fromCache, other])
        XCTAssertEqual(merged.map(\.calendarID), ["EK-WORK", "caldav:acc:/cal/work/"])
        XCTAssertEqual(merged.first?.id, "ek-1", "EventKit's keeps its seriesID and key: links to it stay")
    }
}

/// Without a CalDAV account nothing changes for Apple's calendars: the one reading gives EventKit's appointments
/// exactly (same order, same `seriesID` and `key`, so `AppointmentLinks` keep finding them), the hub reads nothing,
/// asks no server and writes no file.
@MainActor
final class CalendarHubWithoutCalDAVTests: XCTestCase {
    private func appointment(_ id: String, external: String?, start: TimeInterval, allDay: Bool = false) -> CalendarAppointment {
        let date = Date(timeIntervalSince1970: 1_800_000_000 + start)
        return CalendarAppointment(id: id, title: id, start: date, end: date.addingTimeInterval(1800), isAllDay: allDay,
                                   calendarName: "Work", calendarID: "EK-\(id)", externalID: external, repeats: external == "series")
    }

    func testEventKitsAppointmentsPassUnchanged() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CalendarHubNone-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        var asked = 0
        let hub = CalendarHub(folder: folder, accounts: { [] }, makeProvider: { _ in asked += 1; return nil })
        hub.postsChanges = false
        await hub.refresh()
        XCTAssertEqual(asked, 0, "no account: no provider, no network")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "no account: no cache file")
        XCTAssertFalse(CalendarHub.hasCalendars)
        XCTAssertEqual(CalendarAccess.canRead, CalendarAccess.status == .granted, "the access is EventKit's alone")

        // What EventKit gives (in its order, an unsorted all-day one, a series, one without an external id) comes out
        // the same: before the hub, `CalendarAccess.appointments` was EventKit's reading.
        let before = [appointment("b", external: "series", start: 3600), appointment("a", external: nil, start: 0, allDay: true),
                      appointment("c", external: "", start: 7200), appointment("d", external: "series", start: 86400)]
        let after = CalendarHub.merged(eventKit: before, cached: CalendarHub.cachedAppointments(from: .distantPast, to: .distantFuture))
        XCTAssertEqual(after, before)
        XCTAssertEqual(after.map(\.key), before.map(\.key))
        XCTAssertEqual(after.map(\.seriesID), before.map(\.seriesID))
        // And the app's reading is EventKit's reading.
        let day = Calendar.current.startOfDay(for: Date())
        let window = (day.addingTimeInterval(-180 * 86400), day.addingTimeInterval(365 * 86400))
        XCTAssertEqual(CalendarAccess.appointments(from: window.0, to: window.1), CalendarAccess.eventKitAppointments(from: window.0, to: window.1))
    }
}

/// The calendars of a CalDAV account read into the cache against the server in memory: shown, hidden, offline, the
/// cache after a new start, an account removed.
@MainActor
final class CalendarHubTests: XCTestCase {
    private var server: MemoryCalDAVServer!
    private var folder: URL!
    private var hub: CalendarHub!
    private let account = SyncAccount(id: "acc", kind: .caldav, name: "Test Cloud", serverURL: URL(string: "https://caldav.test" + MemoryCalDAVServer.home),
                                      username: "test", changedAt: Date(timeIntervalSince1970: 0))

    override func setUp() async throws {
        server = MemoryCalDAVServer()
        server.addCollection("events", name: "Events", components: ["VEVENT"], color: "#63DA38")
        server.addCollection("tasks", name: "Tasks")
        let today = Calendar.current.startOfDay(for: Date())
        let c = Calendar.current.dateComponents([.year, .month, .day], from: today)
        let day = String(format: "%04d%02d%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        server.put("events", "standup.ics", "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\nUID:hub-standup\r\nSUMMARY:Hub Standup\r\nDTSTART:\(day)T100000\r\nDTEND:\(day)T110000\r\nRRULE:FREQ=WEEKLY\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n")
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("CalendarHubTests-\(UUID().uuidString)")
        hub = makeHub()
    }

    override func tearDown() async throws {
        // The reading of the whole app forgets this test's appointments.
        hub.forget("acc")
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeHub() -> CalendarHub {
        let hub = CalendarHub(folder: folder, accounts: { [account] in [account] }, makeProvider: { [server] account in
            CalDAVCalendarProvider(accountID: account.id, accountName: account.name, client: CalDAVClient(transport: server!.session(username: "test", password: "test")),
                                   home: account.serverURL!, user: account.username)
        })
        hub.postsChanges = false
        return hub
    }

    func testAppointmentsComeInAndAreReadWithEventKits() async {
        await hub.refresh()
        let today = Calendar.current.startOfDay(for: Date())
        let found = CalendarHub.cachedAppointments(from: today, to: today.addingTimeInterval(86400))
        XCTAssertEqual(found.map(\.title), ["Hub Standup"])
        XCTAssertEqual(found.first?.calendarName, "Events")
        XCTAssertEqual(found.first?.calendarColor, "#63DA38")
        XCTAssertEqual(CalendarHub.cachedCalendars.map(\.title), ["Events"], "a to-do list is no calendar")
        XCTAssertEqual(CalendarHub.cachedCalendars.first?.account, "Test Cloud")
        let nextWeek = CalendarHub.cachedAppointments(from: today.addingTimeInterval(7 * 86400), to: today.addingTimeInterval(8 * 86400))
        XCTAssertEqual(nextWeek.count, 1, "the weekly series is rolled out")
        // The widget takes them as the app's own.
        XCTAssertEqual(WidgetSync.widgetAppointments(found).map(\.title), ["Hub Standup"])
    }

    func testHiddenOfflineAndASecondStart() async {
        await hub.refresh()
        let id = CalDAVCalendarProvider.calendarID(account: "acc", href: MemoryCalDAVServer.home + "events/")
        let today = Calendar.current.startOfDay(for: Date())
        CalendarVisibility.setHiddenNow([id])
        XCTAssertTrue(CalendarHub.cachedAppointments(from: today, to: today.addingTimeInterval(86400)).isEmpty, "hidden: left out")
        CalendarVisibility.setHiddenNow([])
        // Offline: the last state stays.
        server.failing = ["/dav/": 503]
        await hub.refresh()
        XCTAssertTrue(hub.unreachable.contains("acc"))
        XCTAssertEqual(CalendarHub.cachedAppointments(from: today, to: today.addingTimeInterval(86400)).count, 1)
        // A new start reads the cache from disk before any network.
        server.failing = [:]
        let again = makeHub()
        XCTAssertEqual(again.caches["acc"]?.calendars.first?.appointments.isEmpty, false)
        // Unchanged: nothing is read again but the versions.
        server.resetRequests()
        await again.refresh()
        XCTAssertFalse(server.requests.contains { $0.hasPrefix("REPORT") }, "an unchanged calendar is not read again")
    }

    /// End to end: on Today (`TodayCalendar`, what the page and its timeline read) and in the widget's snapshot; its
    /// calendar's "Show" off, gone from both.
    func testOnTodayAndInTheWidgetUntilHidden() async {
        await hub.refresh()
        let id = CalDAVCalendarProvider.calendarID(account: "acc", href: MemoryCalDAVServer.home + "events/")
        let today = TodayCalendar.shared
        today.refresh()
        XCTAssertEqual(today.status, .granted, "CalDAV calendars show without EventKit's access")
        XCTAssertTrue(today.appointments.contains { $0.title == "Hub Standup" && $0.calendarID == id })
        XCTAssertTrue(WidgetSync.widgetAppointments(WidgetSync.calendarAppointments()).contains { $0.title == "Hub Standup" })
        CalendarVisibility.setHiddenNow([id])
        defer { CalendarVisibility.setHiddenNow([]) }
        today.refresh()
        XCTAssertFalse(today.appointments.contains { $0.title == "Hub Standup" }, "hidden: gone from Today")
        XCTAssertFalse(WidgetSync.widgetAppointments(WidgetSync.calendarAppointments()).contains { $0.title == "Hub Standup" },
                       "hidden: gone from the widget")
    }

    func testARemovedAccountTakesItsCacheAlong() async {
        await hub.refresh()
        hub.forget("acc")
        XCTAssertNil(hub.caches["acc"])
        XCTAssertTrue(CalendarHub.cachedCalendars.isEmpty)
    }

    func testAddAllWritesIntoACalDAVCalendarOnce() async throws {
        await hub.refresh()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let event = EventSuggestion(key: "plan|1", title: "Club Plan", start: start, end: start.addingTimeInterval(3600), isAllDay: false, location: "Hall", notes: nil, line: 0)
        let id = CalDAVCalendarProvider.calendarID(account: "acc", href: MemoryCalDAVServer.home + "events/")
        let entry = UUID()
        let first = try await hub.add([event], to: id, entryID: entry)
        XCTAssertTrue(first.isEmpty)
        XCTAssertEqual(server.names("events").count, 2)
        let written = server.data("events", server.names("events").first { $0.hasPrefix("porridge-") } ?? "") ?? ""
        XCTAssertFalse(written.contains("METHOD:"), "a stored resource has no METHOD")
        XCTAssertTrue(written.contains("SUMMARY:Club Plan"))
        let second = try await hub.add([event], to: id, entryID: entry)
        XCTAssertEqual(second.map(\.key), ["plan|1"], "already there: not written twice")
        XCTAssertEqual(server.names("events").count, 2)
    }
}
