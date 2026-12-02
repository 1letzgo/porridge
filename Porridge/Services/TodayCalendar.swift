import Foundation
import Observation

/// Today's appointments for the Today card and page, read again when a calendar changes, the day turns or the
/// app comes back. Declined invitations are left out.
@MainActor
@Observable
final class TodayCalendar {
    static let shared = TodayCalendar()

    private(set) var appointments: [CalendarAppointment] = []
    /// Whether appointments can be shown: EventKit's access, or calendars of CalDAV accounts in the cache (`granted`
    /// then even without EventKit's).
    private(set) var status: CalendarAccess.Status = CalendarAccess.canRead ? .granted : CalendarAccess.status
    /// The start of the current day; it moves when the day turns, and the Today page goes back to it then.
    private(set) var today = Calendar.current.startOfDay(for: TodayClock.now)
    /// Changes when a debug build's clock is set (`setClockForTesting`), so Today is drawn again for the new time.
    private(set) var clockVersion = 0
    /// Counts the calendar's changes, so the appointments of other days are read again.
    private var version = 0

    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    /// The appointments of other days paged to on the Today page, read once per change of the calendar.
    @ObservationIgnored private var otherDays: [Date: [CalendarAppointment]] = [:]

    private init() {
        let center = NotificationCenter.default
        // Read again at once, or once Today's week strip came to rest (EventKit reports its sync right after a start,
        // often several times, while the strip may be dragged; `DayStripMotion`).
        observers.append(center.addObserver(forName: CalendarAccess.changedNotification, object: CalendarAccess.eventStore, queue: .main) { _ in
            MainActor.assumeIsolated {
                DayStripMotion.shared.afterMotion("calendar-refresh") { TodayCalendar.shared.refresh() }
            }
        })
        observers.append(center.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        })
        refresh()
        // The strip's dots need the bowls' window: read in the background from the start.
        if CalendarAccess.canRead { loadWindow() }
    }

    func refresh() {
        StripDiagnostics.shared.measure(.calendarRefresh) { read() }
    }

    private func read() {
        lastRefresh = (ProcessInfo.processInfo.systemUptime, CalendarAccess.status)
        status = CalendarAccess.canRead ? .granted : CalendarAccess.status
        let day = Calendar.current.startOfDay(for: TodayClock.now)
        if day != today { today = day }
        var read = CalendarAccess.appointments(on: day).filter { !$0.isDeclined }
        #if DEBUG
        // Appointments added for a test stay through every reading, and show as if the calendar were allowed.
        if !testing.isEmpty {
            status = .granted
            read += testingAppointments
        }
        #endif
        if read != appointments { appointments = read }
        otherDays = [:]
        // The window read before stays until the new reading is in (`loadWindow`), on the Mac too (it read a year and
        // a half of the calendar on the main thread at every change; code review, 2026-11-30).
        version += 1
    }

    /// `refresh()`, unless the calendar was read less than two seconds ago with the same access on the same day: right
    /// after the start Today's appearing and the app becoming active asked again, and each reading drew Today again and
    /// read the bowls' window (a year and a half of the calendar) again on the main thread, while the week strip may
    /// already be dragged (owner, 2026-11-30, from the iPhone 17 Pro Max: "Direkt zum starten ist das Scrollen in der
    /// Wochenmitte noch Hackelig"). A change of the calendar or of the day, and pulling to refresh, read at once.
    func refreshIfStale() {
        if let lastRefresh, ProcessInfo.processInfo.systemUptime - lastRefresh.at < 2,
           CalendarAccess.status == lastRefresh.status, Calendar.current.startOfDay(for: TodayClock.now) == today { return }
        refresh()
    }

    /// When the calendar was last read (system uptime) and the access it had then.
    @ObservationIgnored private var lastRefresh: (at: TimeInterval, status: CalendarAccess.Status)?

    /// The appointments of a day: today's as kept, another day's read from the calendar (declined ones left out).
    func appointments(on day: Date, calendar: Calendar = .current) -> [CalendarAppointment] {
        let start = calendar.startOfDay(for: day)
        guard start != today else { return appointments }
        _ = version
        if let known = otherDays[start] { return known }
        let read = CalendarAccess.appointments(on: start, calendar: calendar).filter { !$0.isDeclined }
        otherDays[start] = read
        return read
    }

    /// The appointments from `windowDaysBack` days back to `windowDaysAhead` days ahead, for the bowls' Appointments
    /// (`BowlAppointments`) and the dots of Today's week strip: read once per change of the calendar and per day,
    /// declined ones left out. On the iPhone and iPad the reading (a year and a half of the calendar, every event made an
    /// appointment) runs in the background, not on the main thread right after a start (owner, 2026-11-30, from the
    /// iPhone 17 Pro Max: "Das erste Scrollen der wochenliste direkt nach appstart ist immer noch langsam"): until it is
    /// in, the reading before stands (empty at the start), and the views that asked are drawn again when it came, once
    /// the week strip rests. The Mac reads it in the background as well (code review, 2026-11-30).
    func windowAppointments() -> [CalendarAppointment] {
        _ = version
        _ = windowStamp
        if let window, window.day == today, window.version == version { return window.items }
        guard CalendarAccess.canRead else {
            // Without the calendars there is nothing to read (a debug build's test appointments only).
            return testingAppointments
        }
        loadWindow()
        return window?.items ?? []
    }

    /// The appointments of each day in the window, by its key (`DayStrip.appointmentCounts`): on the iPhone and iPad
    /// counted with the reading, in the background.
    func windowAppointmentsByDay() -> [String: Int] {
        let items = windowAppointments()
        if CalendarAccess.canRead, let counts = window?.counts { return counts }
        return DayStrip.appointmentCounts(items)
    }

    /// Changes whenever the window was read again.
    var windowToken: Int { version << 24 | windowStamp & 0xFFFFFF }

    nonisolated static let windowDaysBack = 180
    nonisolated static let windowDaysAhead = 365
    @ObservationIgnored private var window: (day: Date, version: Int, items: [CalendarAppointment], counts: [String: Int]?)?
    /// Changes when a reading of the window came in (iPhone, iPad), so the views that asked for it are drawn again.
    private(set) var windowStamp = 0
    /// The calendar's version a reading in the background is under way for.
    @ObservationIgnored private var loadingVersion: Int?

    private var testingAppointments: [CalendarAppointment] {
        #if DEBUG
        // Calendars hidden in Settings leave them out too (`CalendarVisibility`).
        let hidden = CalendarVisibility.hiddenNow
        return testing.filter { !hidden.contains($0.calendarID) }
        #else
        []
        #endif
    }

    /// The window from the calendar, on the thread it is called on.
    private nonisolated static func readWindow(day: Date) -> [CalendarAppointment] {
        let calendar = Calendar.current
        let start = calendar.date(byAdding: .day, value: -windowDaysBack, to: day) ?? day
        let end = calendar.date(byAdding: .day, value: windowDaysAhead, to: day) ?? day
        return CalendarAccess.appointments(from: start, to: end).filter { !$0.isDeclined }
    }

    private func readWindowNow(day: Date) -> [CalendarAppointment] {
        Self.readWindow(day: day) + testingAppointments
    }

    /// Reads the window in the background, once per version of the calendar; what was read is taken in once the week
    /// strip rests (`DayStripMotion`).
    private func loadWindow() {
        guard loadingVersion != version else { return }
        let version = version
        let day = today
        loadingVersion = version
        Task.detached(priority: .userInitiated) {
            let began = ProcessInfo.processInfo.systemUptime
            let read = TodayCalendar.readWindow(day: day)
            let counts = DayStrip.appointmentCounts(read)
            let took = ProcessInfo.processInfo.systemUptime - began
            await MainActor.run {
                StripDiagnostics.shared.event(.calendarWindowRead, length: took)
                DayStripMotion.shared.afterMotion("calendar-window") {
                    TodayCalendar.shared.windowRead(read, counts: counts, day: day, version: version)
                }
            }
        }
    }

    private func windowRead(_ read: [CalendarAppointment], counts: [String: Int], day: Date, version: Int) {
        if loadingVersion == version { loadingVersion = nil }
        // A newer reading is asked for (the calendar changed again, or the day turned): this one is not taken.
        guard version == self.version, day == today else { return }
        StripDiagnostics.shared.measure(.calendarWindowApply) {
            let testing = testingAppointments
            window = (day, version, read + testing, testing.isEmpty ? counts : nil)
            StripDiagnostics.shared.count("window_appointments", read.count)
            windowStamp &+= 1
        }
    }

    /// An appointment by its occurrence (`CalendarAppointment.key`): of the day shown, else of the bowls' window.
    func appointment(key: String, on day: Date) -> CalendarAppointment? {
        if let found = appointments(on: day).first(where: { $0.key == key }) ?? windowAppointments().first(where: { $0.key == key }) {
            return found
        }
        // The window is still being read: this one asks the calendar itself.
        if window?.version != version { return readWindowNow(day: today).first { $0.key == key } }
        return nil
    }

    #if DEBUG
    /// For looking at the Today page without touching a calendar: an appointment only in memory.
    func addForTesting(_ appointment: CalendarAppointment) {
        testing.append(appointment)
        refresh()
    }

    @ObservationIgnored private var testing: [CalendarAppointment] = []

    /// The appointments added for a test, for editing them in memory (`MemoryEventEditor.testRun`).
    var testingForEditing: [CalendarAppointment] { testing }

    /// The appointments added for a test as edited in memory; the day and the bowls' window are read again.
    func replaceForTesting(_ appointments: [CalendarAppointment]) {
        testing = appointments
        refresh()
    }

    /// The calendars of the appointments added for a test (id, name), for Settings and the meeting alerts.
    var testCalendars: [(id: String, title: String, account: String)] {
        var seen = Set<String>()
        return testing.compactMap { appointment in
            guard !appointment.calendarID.isEmpty, seen.insert(appointment.calendarID).inserted else { return nil }
            return (id: appointment.calendarID, title: appointment.calendarName, account: "Test")
        }
    }

    /// Fixes Today's clock (`TodayClock`), nil for the real time, and reads the day again.
    func setClockForTesting(_ date: Date?) {
        TodayClock.fixed = date
        clockVersion += 1
        refresh()
    }
    #endif

    /// Asks for the calendars, once.
    func requestAccess() async {
        if CalendarAccess.status == .notDetermined { _ = await CalendarAccess.requestAccess() }
        MeetingLinks.forgetLookups()
        refresh()
    }

    /// The next appointment that has not ended, if any (all-day ones not counted).
    func next(now: Date = TodayClock.now) -> CalendarAppointment? {
        appointments.first { !$0.isAllDay && $0.end > now }
    }
}

/// The day the Today page shows: paged a day at a time, as view state only (not kept, back to today at launch and
/// when the day turns). Days are their start in the device calendar.
enum TodayDay {
    /// Whether `today` begins another calendar day than the one seen before (`seen`; nil: nothing seen yet). A day
    /// chosen in Today (the strip, ‹ ›) goes back to today only then, not each time today is read or set again.
    static func isNewDay(_ today: Date, after seen: Date?, calendar: Calendar = .current) -> Bool {
        guard let seen else { return false }
        return !calendar.isDate(today, inSameDayAs: seen)
    }

    /// The day `days` after (or before) `day`, by the calendar, so a day of 23 or 25 hours is still one day.
    static func step(_ day: Date, by days: Int, calendar: Calendar = .current) -> Date {
        let start = calendar.startOfDay(for: day)
        return calendar.date(byAdding: .day, value: days, to: start).map { calendar.startOfDay(for: $0) } ?? start
    }

    /// Whole days from today to `day` (negative before today).
    static func offset(of day: Date, now: Date = TodayClock.now, calendar: Calendar = .current) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: day)).day ?? 0
    }

    static func isToday(_ day: Date, now: Date = TodayClock.now, calendar: Calendar = .current) -> Bool {
        calendar.isDate(day, inSameDayAs: now)
    }

    /// The page's title: "Today", "Tomorrow", "Yesterday", otherwise the short weekday and date ("Wed 25 Nov"), so it
    /// fits the one-row bar beside ‹ › and "+"; with the year when it is another one; in the device's locale.
    static func title(_ day: Date, now: Date = TodayClock.now, calendar: Calendar = .current, locale: Locale = .current) -> String {
        switch offset(of: day, now: now, calendar: calendar) {
        case 0: return String(localized: "Today")
        case 1: return String(localized: "Tomorrow")
        case -1: return String(localized: "Yesterday")
        default: break
        }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        let sameYear = calendar.component(.year, from: day) == calendar.component(.year, from: now)
        formatter.setLocalizedDateFormatFromTemplate(sameYear ? "EEEdMMM" : "EEEdMMMy")
        return formatter.string(from: day)
    }

    /// The whole date for VoiceOver and tooltips ("Wednesday, 25 November 2026").
    static func fullDate(_ day: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        formatter.dateStyle = .full
        formatter.timeStyle = .none
        return formatter.string(from: day)
    }
}

/// What the Today page shows of the to-dos: only what is open. On today the open ones due today or before (the late
/// ones come along), on another day the open ones due on exactly that day. Done to-dos never show in Today (owner
/// decision, 2026-11-24): a to-do ticked there leaves the list (with the undo toast); it stays in its bowl or the
/// Inbox.
enum TodayTodos {
    static func open(_ notes: [Note], now: Date = TodayClock.now, calendar: Calendar = .current) -> [Note] {
        open(notes, on: now, now: now, calendar: calendar)
    }

    static func open(_ notes: [Note], on day: Date, now: Date = TodayClock.now, calendar: Calendar = .current) -> [Note] {
        let isToday = TodayDay.isToday(day, now: now, calendar: calendar)
        let key = Todos.dueKey(day, calendar: calendar)
        return Todos.byDue(notes.filter { note in
            guard note.isTodo, !note.isDone, !note.isDeleted, let due = note.todoDue else { return false }
            if !isToday { return due == key }
            return Todos.dueStatus(due, now: now, calendar: calendar).map { $0 != .later } ?? false
        })
    }

    /// The entries linked to an appointment as Today lists them under it: done to-dos left out like everywhere in Today.
    static func shown(_ linked: [Note]) -> [Note] {
        linked.filter { !($0.isTodo && $0.isDone) }
    }
}
