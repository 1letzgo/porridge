import EventKit
import Foundation

/// A calendar appointment, as shown in the Record Meeting picker and in the meeting alert. Porridge changes the calendar
/// only through its own form, after the user's Save or Delete (`AppointmentEditing`); it never answers invitations.
struct CalendarAppointment: Identifiable, Hashable, Codable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let calendarName: String
    /// `EKCalendar.calendarIdentifier`; the settings pick which calendars alert.
    var calendarID: String = ""
    /// The other people invited (the user not among them), as names to offer for the speakers.
    var attendees: [String] = []
    /// The link of a video call (Zoom, Meet, Teams, …) found in the appointment.
    var videoURL: URL?
    /// The user declined the invitation.
    var isDeclined = false
    /// `EKEvent.calendarItemExternalIdentifier`: the same on every device and for every occurrence of a series
    /// (falls back to the event's identifier here). Links to entries and bowls are kept by it (`AppointmentLinks`).
    /// Optional so that appointments remembered before it decode.
    var externalID: String?
    /// Where it takes place (`EKEvent.location`), if it says.
    var location: String?
    /// One occurrence of a repeating appointment (optional so that appointments remembered before it decode).
    var repeats: Bool?
    /// Its calendar's color ("#1BADF8", sRGB), for the bar of Today's timeline (`TimelineTrack`); optional so that
    /// appointments remembered before it decode.
    var calendarColor: String?

    var isRecurring: Bool { repeats == true }

    /// The series (or the single appointment), the same on every device.
    var seriesID: String { externalID.flatMap { $0.isEmpty ? nil : $0 } ?? id }
    /// This occurrence of the appointment, the same on every device.
    var key: String { AppointmentRef.key(seriesID: seriesID, start: start) }
}

/// Reads appointments from the calendars on this device.
enum CalendarAccess {
    private static let store = EKEventStore()

    enum Status {
        case granted
        case denied
        case notDetermined
    }

    static var status: Status {
        #if DEBUG
        // A run on test data (`PORRIDGE_TEST_DATA`) never reads the owner's calendars: as if not allowed (appointments
        // added for a test still show, `TodayCalendar.addForTesting`).
        if DataLocation.testFolder != nil { return .denied }
        #endif
        return switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .granted
        case .notDetermined: .notDetermined
        default: .denied
        }
    }

    static func requestAccess() async -> Bool {
        #if DEBUG
        // Never asked in a test run: `status` says denied there.
        if DataLocation.testFolder != nil { return false }
        #endif
        return (try? await store.requestFullAccessToEvents()) ?? false
    }

    /// Posted by EventKit when a calendar changed (here or synced); the alerts plan again.
    static var changedNotification: Notification.Name { .EKEventStoreChanged }
    static var eventStore: EKEventStore { store }

    /// A calendar was shown or hidden (`CalendarVisibilityStore`): everything that reads the calendar reads it again,
    /// as after a change of the calendar itself.
    @MainActor
    static func visibilityChanged() {
        MeetingLinks.forgetLookups()
        NotificationCenter.default.post(name: changedNotification, object: store, userInfo: [hubKey: true])
    }

    /// Set in the change notice posted for Porridge's own calendar changes (the CalDAV cache, a calendar shown or
    /// hidden): Reminders did not change (`TaskSyncCoordinator` leaves it alone).
    static let hubKey = "porridgeCalendarHub"

    /// The CalDAV calendars' cache changed (`CalendarHub`): everything that reads the calendar reads it again.
    @MainActor
    static func hubChanged() {
        MeetingLinks.forgetLookups()
        NotificationCenter.default.post(name: changedNotification, object: store, userInfo: [hubKey: true])
    }

    /// Appointments can be read: EventKit's access, or calendars of CalDAV accounts in the cache.
    static var canRead: Bool { status == .granted || CalendarHub.hasCalendars }

    static func todaysAppointments() -> [CalendarAppointment] {
        appointments(on: Date())
    }

    /// The appointments of one day, all-day ones first.
    static func appointments(on day: Date, calendar: Calendar = .current) -> [CalendarAppointment] {
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return [] }
        return appointments(from: start, to: end)
            .sorted { ($0.isAllDay ? 0 : 1, $0.start) < ($1.isAllDay ? 0 : 1, $1.start) }
    }

    /// The appointments between two moments, not cancelled ones: EventKit's (with its access) and the CalDAV
    /// calendars' from their cache (`CalendarHub`), an appointment in both once (EventKit's).
    static func appointments(from start: Date, to end: Date) -> [CalendarAppointment] {
        CalendarHub.merged(eventKit: eventKitAppointments(from: start, to: end), cached: CalendarHub.cachedAppointments(from: start, to: end))
    }

    /// EventKit's appointments alone; empty without access.
    static func eventKitAppointments(from start: Date, to end: Date) -> [CalendarAppointment] {
        guard status == .granted else { return [] }
        // Timed for the strip's diagnostics when read on the main thread (`StripDiagnostics`).
        if Thread.isMainThread {
            return MainActor.assumeIsolated { StripDiagnostics.shared.measure(.calendarRead) { read(from: start, to: end) } }
        }
        return read(from: start, to: end)
    }

    private static func read(from start: Date, to end: Date) -> [CalendarAppointment] {
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        // Calendars hidden in Settings are not read (`CalendarVisibility`).
        let hidden = CalendarVisibility.hiddenNow
        return store.events(matching: predicate)
            .filter { $0.status != .canceled && !hidden.contains($0.calendar?.calendarIdentifier ?? "") }
            .sorted { $0.startDate < $1.startDate }
            .map(appointment)
    }

    /// The calendars with events, for the settings: identifier, title and the account they belong to (EventKit's,
    /// then those of CalDAV accounts).
    static func eventCalendars() -> [(id: String, title: String, account: String)] {
        #if DEBUG
        // Test runs: the calendars of the appointments added for the test.
        if DataLocation.testFolder != nil || UserDefaults.standard.bool(forKey: "emptyStore") {
            return MainActor.assumeIsolated { TodayCalendar.shared.testCalendars } + CalendarHub.cachedCalendars
        }
        #endif
        return eventKitCalendars() + CalendarHub.cachedCalendars
    }

    /// Calendars in the order people expect: by account, then by name ("Ärzte" beside "Arbeit", not after "Zoo").
    static func isOrdered(_ a: (account: String, title: String), _ b: (account: String, title: String)) -> Bool {
        let accounts = a.account.localizedStandardCompare(b.account)
        return (accounts == .orderedSame ? a.title.localizedStandardCompare(b.title) : accounts) == .orderedAscending
    }

    /// EventKit's calendars with events.
    static func eventKitCalendars() -> [(id: String, title: String, account: String)] {
        guard status == .granted else { return [] }
        return store.calendars(for: .event)
            .map { (id: $0.calendarIdentifier, title: $0.title, account: $0.source?.title ?? "") }
            .sorted { isOrdered(($0.account, $0.title), ($1.account, $1.title)) }
    }

    /// A calendar's color as "#1BADF8" in sRGB (only read; nil when it has none).
    static func colorHex(_ color: CGColor?) -> String? {
        guard let color, let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let converted = color.converted(to: srgb, intent: .defaultIntent, options: nil),
              let parts = converted.components, parts.count >= 3 else { return nil }
        return TimelineTrack.hex(red: Double(parts[0]), green: Double(parts[1]), blue: Double(parts[2]))
    }

    /// An event as Porridge shows it (also after an edit, `EventStoreEditor`).
    static func appointment(_ event: EKEvent) -> CalendarAppointment {
        var people = (event.attendees ?? []).filter { !$0.isCurrentUser && $0.participantType != .room && $0.participantType != .resource }
        if let organizer = event.organizer, !organizer.isCurrentUser,
           !people.contains(where: { $0.url == organizer.url }) {
            people.insert(organizer, at: 0)
        }
        let me = (event.attendees ?? []).first(where: \.isCurrentUser)
        let names = people.compactMap { MeetingAlerts.attendeeName(name: $0.name, address: $0.url.absoluteString) }
        return CalendarAppointment(
            id: event.eventIdentifier ?? UUID().uuidString,
            title: (event.title ?? "").isEmpty ? String(localized: "Untitled") : event.title,
            start: event.startDate,
            end: event.endDate,
            isAllDay: event.isAllDay,
            calendarName: event.calendar.title,
            calendarID: event.calendar.calendarIdentifier,
            attendees: MeetingAlerts.unique(names),
            videoURL: MeetingAlerts.videoLink(in: [event.url?.absoluteString, event.location, event.notes]),
            isDeclined: me?.participantStatus == .declined,
            externalID: event.calendarItemExternalIdentifier ?? event.eventIdentifier ?? "",
            location: event.location.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 },
            repeats: event.hasRecurrenceRules,
            calendarColor: colorHex(event.calendar?.cgColor)
        )
    }
}
