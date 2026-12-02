import EventKit
import Foundation
import SwiftData

// Editing calendar appointments in Porridge (owner, 2026-12-02: "Wir wollen Kalendereinträge auch bearbeiten
// können"): an appointment's title, time, place, notes, calendar and alert in Porridge's own form, deleting it, and a
// new one from "+". The calendar is written only by the user's Save or Delete, never by itself. Tests and test runs
// never touch a real calendar: they edit the appointments kept in memory (`MemoryEventEditor`).

/// The alerts offered: none, at the time of the event, or a time before it (seconds, as `EKAlarm.relativeOffset`).
enum AppointmentAlert {
    static let choices: [TimeInterval?] = [nil, 0, -5 * 60, -15 * 60, -30 * 60, -3600, -86400]

    /// "None", "At time of event", "15 minutes before", "1 hour before", "1 day before".
    static func title(_ offset: TimeInterval?) -> String {
        guard let offset else { return String(localized: "None") }
        let minutes = Int((-offset / 60).rounded())
        switch minutes {
        case ..<1: return String(localized: "At time of event")
        case 1: return String(localized: "1 minute before")
        case 2..<60: return String(localized: "\(minutes) minutes before")
        case 60: return String(localized: "1 hour before")
        case 1440: return String(localized: "1 day before")
        default:
            if minutes % 1440 == 0 { return String(localized: "\(minutes / 1440) days before") }
            if minutes % 60 == 0 { return String(localized: "\(minutes / 60) hours before") }
            return String(localized: "\(minutes) minutes before")
        }
    }

    /// The choices with `current` among them (an alert set elsewhere, "45 minutes before", stays choosable).
    static func choices(keeping current: TimeInterval?) -> [TimeInterval?] {
        choices.contains(current) ? choices : choices + [current]
    }
}

/// What the form edits. All day: `start` is the first day, `end` the last day (both their start).
struct AppointmentDraft: Equatable {
    var title: String
    var isAllDay: Bool
    var start: Date
    var end: Date
    var location: String
    var notes: String
    var calendarID: String
    var alert: TimeInterval?

    enum Problem: Error, Equatable {
        case emptyTitle
        case endsBeforeStart
        case noCalendar

        var message: String {
            switch self {
            case .emptyTitle: String(localized: "The appointment needs a title.")
            case .endsBeforeStart: String(localized: "The appointment ends before it starts.")
            case .noCalendar: String(localized: "Choose a calendar.")
            }
        }
    }

    /// The appointment as the form starts with it; notes and alert are not part of `CalendarAppointment` and come
    /// from the calendar (`CalendarEventEditor.draft(for:)`).
    init(_ appointment: CalendarAppointment, notes: String = "", alert: TimeInterval? = nil, calendar: Calendar = .current) {
        title = appointment.title
        isAllDay = appointment.isAllDay
        start = appointment.start
        // A whole day ends at the start of the next (or at its last second in EventKit): the last day is the one before.
        end = appointment.isAllDay
            ? calendar.startOfDay(for: max(appointment.start, appointment.end.addingTimeInterval(-1)))
            : appointment.end
        location = appointment.location ?? ""
        self.notes = notes
        calendarID = appointment.calendarID
        self.alert = alert
    }

    init(title: String, isAllDay: Bool, start: Date, end: Date, location: String = "", notes: String = "", calendarID: String, alert: TimeInterval? = nil) {
        self.title = title
        self.isAllDay = isAllDay
        self.start = start
        self.end = end
        self.location = location
        self.notes = notes
        self.calendarID = calendarID
        self.alert = alert
    }

    /// A new appointment on `day`: an hour from the next full hour where `day` is today (and the hour still on it),
    /// else 9:00–10:00; no title yet.
    static func new(on day: Date, now: Date = Date(), calendarID: String, calendar: Calendar = .current) -> AppointmentDraft {
        let dayStart = calendar.startOfDay(for: day)
        var start = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: dayStart) ?? dayStart
        if calendar.isDate(day, inSameDayAs: now) {
            let hour = calendar.dateInterval(of: .hour, for: now)?.end ?? now
            if calendar.isDate(hour, inSameDayAs: now) { start = hour }
        }
        return AppointmentDraft(title: "", isAllDay: false, start: start, end: start.addingTimeInterval(3600), calendarID: calendarID)
    }

    var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// What keeps it from being saved, if anything: no title, an end before the start (all day: a last day before the
    /// first), no calendar.
    func problem(calendar: Calendar = .current) -> Problem? {
        if trimmedTitle.isEmpty { return .emptyTitle }
        if isAllDay {
            if calendar.startOfDay(for: end) < calendar.startOfDay(for: start) { return .endsBeforeStart }
        } else if end < start {
            return .endsBeforeStart
        }
        if calendarID.isEmpty { return .noCalendar }
        return nil
    }

    func validate(calendar: Calendar = .current) throws {
        if let problem = problem(calendar: calendar) { throw problem }
    }

    /// The moments as an appointment has them: all day from the first day's start to the start of the day after the
    /// last; else as typed.
    func interval(calendar: Calendar = .current) -> (start: Date, end: Date) {
        guard isAllDay else { return (start, end) }
        let first = calendar.startOfDay(for: start)
        let last = calendar.startOfDay(for: max(start, end))
        return (first, calendar.date(byAdding: .day, value: 1, to: last) ?? last.addingTimeInterval(86400))
    }

    /// The time changed (all day, start or end).
    func timeChanged(from other: AppointmentDraft) -> Bool {
        isAllDay != other.isAllDay || start != other.start || end != other.end
    }
}

/// Which occurrences of a repeating appointment a change or a deletion is for.
enum EditSpan: Equatable {
    case thisEvent
    case futureEvents

    var eventKit: EKSpan { self == .thisEvent ? .thisEvent : .futureEvents }

    /// "This Event Only", "All Future Events".
    var title: String {
        self == .thisEvent ? String(localized: "This Event Only") : String(localized: "All Future Events")
    }

    /// The spans to ask for when saving; empty: nothing to ask (one appointment, not a series). A single occurrence
    /// cannot move to another calendar (EventKit refuses it), so then only All Future Events.
    static func forSaving(_ appointment: CalendarAppointment, original: AppointmentDraft, draft: AppointmentDraft) -> [EditSpan] {
        guard appointment.isRecurring else { return [] }
        if draft.calendarID != original.calendarID { return [.futureEvents] }
        return [.thisEvent, .futureEvents]
    }

    /// The spans to ask for when deleting; empty: nothing to ask.
    static func forDeleting(_ appointment: CalendarAppointment) -> [EditSpan] {
        appointment.isRecurring ? [.thisEvent, .futureEvents] : []
    }
}

/// Whether Porridge may change an appointment, and why not. Where it may not, the actions are not offered.
enum AppointmentEditability: Equatable {
    case editable
    /// A calendar without the right to change it (subscribed, birthdays, holidays, shared to view only).
    case readOnlyCalendar
    /// An invitation: people are invited and I am not the organizer.
    case invitation
    /// A calendar of a CalDAV account: Porridge does not write those yet.
    case otherProvider
    /// Not found in the calendar (no access, deleted meanwhile).
    case notFound

    var canEdit: Bool { self == .editable }

    static func judge(isCalDAV: Bool, calendarAllowsChanges: Bool, hasAttendees: Bool, isOrganizer: Bool) -> AppointmentEditability {
        if isCalDAV { return .otherProvider }
        if !calendarAllowsChanges { return .readOnlyCalendar }
        if hasAttendees && !isOrganizer { return .invitation }
        return .editable
    }

    /// An appointment of a CalDAV account (`CalDAVCalendarProvider.calendarID`).
    static func isCalDAV(_ appointment: CalendarAppointment) -> Bool {
        appointment.calendarID.hasPrefix("caldav:")
    }
}

/// What went wrong writing; the calendar stays as it was.
enum AppointmentEditError: LocalizedError, Equatable {
    case notFound
    case notEditable
    case invalid(AppointmentDraft.Problem)
    case writing(String)

    var errorDescription: String? {
        switch self {
        case .notFound: String(localized: "The appointment is no longer in your calendar.")
        case .notEditable: String(localized: "This appointment cannot be changed in Porridge.")
        case .invalid(let problem): problem.message
        case .writing(let message): String(localized: "The appointment could not be saved. Nothing was changed. (\(message))")
        }
    }
}

/// Writes appointments. Behind a protocol so that tests and test runs use `MemoryEventEditor` and never a real calendar.
@MainActor
protocol CalendarEventEditor: AnyObject {
    /// The calendars a new or moved appointment may go into (writable ones only).
    func writableCalendars() -> [CalendarChoice]
    func defaultCalendarID() -> String?
    func editability(of appointment: CalendarAppointment) -> AppointmentEditability
    /// The form's start: the appointment with its notes and alert; nil when it is not found.
    func draft(for appointment: CalendarAppointment) -> AppointmentDraft?
    func create(_ draft: AppointmentDraft) throws -> CalendarAppointment
    /// Writes what changed from `original` to `draft`; returns the appointment as it is now.
    func update(_ appointment: CalendarAppointment, from original: AppointmentDraft, to draft: AppointmentDraft, span: EditSpan) throws -> CalendarAppointment
    /// Deletes it (or it and the following occurrences); returns whether occurrences of its series remain.
    func delete(_ appointment: CalendarAppointment, span: EditSpan) throws -> Bool
}

/// The edits the app makes: the editor writes, then the links to entries and the bowl follow the appointment.
@MainActor
enum AppointmentEditing {
    /// The editor of this run: the system's calendars, or in a debug build's test run the appointments in memory.
    static var editor: CalendarEventEditor {
        #if DEBUG
        if isTestRun { return MemoryEventEditor.testRun }
        #endif
        return EventStoreEditor.shared
    }

    #if DEBUG
    /// Test data (`PORRIDGE_TEST_DATA`) or an empty store (`-emptyStore YES`): never a real calendar.
    static var isTestRun: Bool {
        DataLocation.testFolder != nil || UserDefaults.standard.bool(forKey: "emptyStore")
    }
    #endif

    static func canEdit(_ appointment: CalendarAppointment, editor: CalendarEventEditor? = nil) -> Bool {
        (editor ?? self.editor).editability(of: appointment).canEdit
    }

    /// "New Appointment" is offered: there is a calendar to write into.
    static func canCreate(editor: CalendarEventEditor? = nil) -> Bool {
        !(editor ?? self.editor).writableCalendars().isEmpty
    }

    /// Saves the form (after the user's Save and, for a series, the span chosen); the entries linked to it and its
    /// bowl follow it, also to another day.
    @discardableResult
    static func save(_ appointment: CalendarAppointment, from original: AppointmentDraft, to draft: AppointmentDraft, span: EditSpan,
                     editor: CalendarEventEditor? = nil, links: AppointmentLinks? = nil) throws -> CalendarAppointment {
        let editor = editor ?? self.editor
        if let problem = draft.problem() { throw AppointmentEditError.invalid(problem) }
        guard editor.editability(of: appointment).canEdit else { throw AppointmentEditError.notEditable }
        let updated = try editor.update(appointment, from: original, to: draft, span: span)
        (links ?? .shared).appointmentWasChanged(from: appointment, to: updated, span: span)
        if links == nil { calendarChanged() }
        return updated
    }

    /// Creates a new appointment (after the user's Save), filed into `bowl` (the bowl it was made on).
    @discardableResult
    static func create(_ draft: AppointmentDraft, bowl: String?, in context: ModelContext?, editor: CalendarEventEditor? = nil,
                       links: AppointmentLinks? = nil) throws -> CalendarAppointment {
        let editor = editor ?? self.editor
        if let problem = draft.problem() { throw AppointmentEditError.invalid(problem) }
        let created = try editor.create(draft)
        if let bowl, let context { (links ?? .shared).setBowl(bowl, for: created, notes: [], in: context) }
        if links == nil { calendarChanged() }
        return created
    }

    /// Deletes it (after the user's confirmation); the links to entries go, the entries stay. The bowl's filing goes
    /// with the last occurrence of the series.
    static func delete(_ appointment: CalendarAppointment, span: EditSpan, editor: CalendarEventEditor? = nil, links: AppointmentLinks? = nil) throws {
        let editor = editor ?? self.editor
        guard editor.editability(of: appointment).canEdit else { throw AppointmentEditError.notEditable }
        let remains = try editor.delete(appointment, span: span)
        (links ?? .shared).appointmentWasDeleted(appointment, span: span, seriesRemains: remains)
        if links == nil { calendarChanged() }
    }

    /// Today and the bowls read the calendar again at once (EventKit's own notice comes a little later); not for tests,
    /// which pass their own links.
    private static func calendarChanged() {
        EventStoreEditor.shared.forgetEditability()
        TodayCalendar.shared.refresh()
    }
}

// MARK: - Links

extension AppointmentLedger {
    /// The appointment changed (`old` → `new`): the entries linked to it follow it (its key and the snapshot of title
    /// and time), also to another day; with All Future Events the links to later occurrences of the series move by the
    /// same time. A series that got a new identifier (EventKit splits a series changed from a later occurrence on)
    /// keeps its bowl.
    func rekeying(from old: CalendarAppointment, to new: CalendarAppointment, span: EditSpan, now: Date = Date()) -> AppointmentLedger {
        var result = self
        let shift = new.start.timeIntervalSince(old.start)
        let length = new.end.timeIntervalSince(new.start)
        for (id, link) in notes {
            guard let ref = link.ref, ref.seriesID == old.seriesID else { continue }
            var moved: AppointmentRef?
            if ref.matches(old) {
                moved = AppointmentRef(new)
            } else if span == .futureEvents, ref.start > old.start {
                var later = ref
                later.seriesID = new.seriesID
                later.title = new.title
                later.isAllDay = new.isAllDay
                later.start = ref.start.addingTimeInterval(shift)
                later.end = later.start.addingTimeInterval(length)
                later.key = AppointmentRef.key(seriesID: later.seriesID, start: later.start)
                moved = later
            }
            if let moved, moved != ref { result.notes[id] = NoteLink(ref: moved, changedAt: now) }
        }
        if new.seriesID != old.seriesID, let bowl = bowls[old.seriesID]?.bowl, bowls[new.seriesID]?.bowl == nil {
            result.bowls[new.seriesID] = BowlLink(bowl: bowl, changedAt: now)
        }
        return result
    }

    /// The appointment was deleted: the links of the entries to it go (with All Future Events also those to later
    /// occurrences); the entries stay where they are. Its series leaves its bowl once no occurrence remains.
    func forgettingAppointment(_ old: CalendarAppointment, span: EditSpan, seriesRemains: Bool, now: Date = Date()) -> AppointmentLedger {
        var result = self
        for (id, link) in notes {
            guard let ref = link.ref, ref.seriesID == old.seriesID else { continue }
            if ref.matches(old) || (span == .futureEvents && ref.start > old.start) {
                result.notes[id] = NoteLink(ref: nil, changedAt: now)
            }
        }
        if !seriesRemains, bowls[old.seriesID]?.bowl != nil {
            result.bowls[old.seriesID] = BowlLink(bowl: nil, changedAt: now)
        }
        return result
    }
}

extension AppointmentLinks {
    /// `AppointmentLedger.rekeying`, kept and synced.
    func appointmentWasChanged(from old: CalendarAppointment, to new: CalendarAppointment, span: EditSpan, now: Date = Date()) {
        replaceLedger(ledger.rekeying(from: old, to: new, span: span, now: now))
    }

    /// `AppointmentLedger.forgettingAppointment`, kept and synced.
    func appointmentWasDeleted(_ old: CalendarAppointment, span: EditSpan, seriesRemains: Bool, now: Date = Date()) {
        replaceLedger(ledger.forgettingAppointment(old, span: span, seriesRemains: seriesRemains, now: now))
    }
}

// MARK: - The system's calendars

/// The real editor: the system's event store (`CalendarAccess.eventStore`), with full access only.
@MainActor
final class EventStoreEditor: CalendarEventEditor {
    static let shared = EventStoreEditor()

    private var store: EKEventStore { CalendarAccess.eventStore }
    private var granted: Bool { CalendarAccess.status == .granted }
    /// Editability by occurrence, until the calendar changes (rows ask at every drawing).
    private var known: [String: AppointmentEditability] = [:]
    private var observer: NSObjectProtocol?

    private init() {
        observer = NotificationCenter.default.addObserver(forName: CalendarAccess.changedNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { EventStoreEditor.shared.forgetEditability() }
        }
    }

    func forgetEditability() {
        known = [:]
    }

    func writableCalendars() -> [CalendarChoice] {
        guard granted else { return [] }
        return store.calendars(for: .event).filter(\.allowsContentModifications)
            .sorted { ($0.source?.title ?? "", $0.title) < ($1.source?.title ?? "", $1.title) }
            .map { CalendarChoice(id: $0.calendarIdentifier, title: $0.title, color: CalendarAccess.colorHex($0.cgColor)) }
    }

    func defaultCalendarID() -> String? {
        guard granted, let calendar = store.defaultCalendarForNewEvents, calendar.allowsContentModifications else {
            return writableCalendars().first?.id
        }
        return calendar.calendarIdentifier
    }

    /// The occurrence in the store: by its identifier and start, among the events of its days.
    private func event(for appointment: CalendarAppointment) -> EKEvent? {
        guard granted, !appointment.id.isEmpty, !AppointmentEditability.isCalDAV(appointment) else { return nil }
        let day = Calendar.current.startOfDay(for: appointment.start)
        let predicate = store.predicateForEvents(withStart: day.addingTimeInterval(-86400), end: max(appointment.end, day).addingTimeInterval(86400), calendars: nil)
        let events = store.events(matching: predicate).filter { $0.eventIdentifier == appointment.id }
        if let same = events.first(where: { $0.startDate == appointment.start }) ?? events.first { return same }
        return appointment.isRecurring ? nil : store.event(withIdentifier: appointment.id)
    }

    func editability(of appointment: CalendarAppointment) -> AppointmentEditability {
        if AppointmentEditability.isCalDAV(appointment) { return .otherProvider }
        if let found = known[appointment.key] { return found }
        let result: AppointmentEditability
        if let event = event(for: appointment) {
            let isOrganizer = event.organizer?.isCurrentUser ?? !event.hasAttendees
            result = .judge(isCalDAV: false, calendarAllowsChanges: event.calendar?.allowsContentModifications ?? false,
                            hasAttendees: event.hasAttendees, isOrganizer: isOrganizer)
        } else {
            result = .notFound
        }
        known[appointment.key] = result
        return result
    }

    func draft(for appointment: CalendarAppointment) -> AppointmentDraft? {
        guard let event = event(for: appointment) else { return nil }
        let alert = event.alarms?.first(where: { $0.absoluteDate == nil })?.relativeOffset
        return AppointmentDraft(appointment, notes: event.notes ?? "", alert: alert)
    }

    func create(_ draft: AppointmentDraft) throws -> CalendarAppointment {
        guard granted else { throw AppointmentEditError.notFound }
        let event = EKEvent(eventStore: store)
        apply(draft, original: nil, to: event)
        try write { try store.save(event, span: .thisEvent, commit: true) }
        return CalendarAccess.appointment(event)
    }

    func update(_ appointment: CalendarAppointment, from original: AppointmentDraft, to draft: AppointmentDraft, span: EditSpan) throws -> CalendarAppointment {
        guard let event = event(for: appointment) else { throw AppointmentEditError.notFound }
        apply(draft, original: original, to: event)
        try write { try store.save(event, span: appointment.isRecurring ? span.eventKit : .thisEvent, commit: true) }
        return CalendarAccess.appointment(event)
    }

    func delete(_ appointment: CalendarAppointment, span: EditSpan) throws -> Bool {
        guard let event = event(for: appointment) else { throw AppointmentEditError.notFound }
        try write { try store.remove(event, span: appointment.isRecurring ? span.eventKit : .thisEvent, commit: true) }
        guard appointment.isRecurring else { return false }
        return !store.calendarItems(withExternalIdentifier: appointment.seriesID).isEmpty
    }

    /// Writes; on an error nothing half done stays (`reset`, as `EventStoreWriter.add`).
    private func write(_ body: () throws -> Void) throws {
        do {
            try body()
        } catch {
            store.reset()
            throw AppointmentEditError.writing(error.localizedDescription)
        }
    }

    /// Only what changed from `original` (all of it for a new one), so what Porridge does not show (more alarms, the
    /// URL, the invitees) stays as it is.
    private func apply(_ draft: AppointmentDraft, original: AppointmentDraft?, to event: EKEvent) {
        if original?.trimmedTitle != draft.trimmedTitle { event.title = draft.trimmedTitle }
        if original.map(draft.timeChanged(from:)) ?? true {
            let calendar = Calendar.current
            event.isAllDay = draft.isAllDay
            // All day: EventKit's end is the last day, not the day after.
            event.startDate = draft.isAllDay ? calendar.startOfDay(for: draft.start) : draft.start
            event.endDate = draft.isAllDay ? calendar.startOfDay(for: max(draft.start, draft.end)) : draft.end
        }
        if original?.location != draft.location {
            let place = draft.location.trimmingCharacters(in: .whitespacesAndNewlines)
            event.location = place.isEmpty ? nil : place
        }
        if original?.notes != draft.notes { event.notes = draft.notes.isEmpty ? nil : draft.notes }
        if original?.calendarID != draft.calendarID || original == nil {
            event.calendar = store.calendar(withIdentifier: draft.calendarID) ?? store.defaultCalendarForNewEvents
        }
        if original == nil || original?.alert != draft.alert {
            event.alarms = draft.alert.map { [EKAlarm(relativeOffset: $0)] }
        }
    }
}

// MARK: - In memory

/// Appointments only in memory: the unit tests' and, in a debug build's test run, those added for the test
/// (`TodayCalendar.addForTesting`). A real calendar is never touched.
@MainActor
final class MemoryEventEditor: CalendarEventEditor {
    var read: () -> [CalendarAppointment]
    var write: ([CalendarAppointment]) -> Void
    var calendars: () -> [CalendarChoice]
    /// Calendars that may not be changed.
    var readOnlyCalendarIDs: Set<String> = []
    /// Appointments I am invited to by someone else (by id); also any with people invited (`attendees`).
    var invitationIDs: Set<String> = []
    /// Notes and alert by appointment id (`CalendarAppointment` has neither).
    private(set) var details: [String: (notes: String, alert: TimeInterval?)] = [:]
    /// Tests: the next write fails with it, nothing changed.
    var failure: Error?

    init(read: @escaping () -> [CalendarAppointment], write: @escaping ([CalendarAppointment]) -> Void, calendars: @escaping () -> [CalendarChoice]) {
        self.read = read
        self.write = write
        self.calendars = calendars
    }

    /// With its own list, for tests.
    convenience init(appointments: [CalendarAppointment], calendars: [CalendarChoice]) {
        let box = Box(appointments)
        self.init(read: { box.items }, write: { box.items = $0 }, calendars: { calendars })
    }

    private final class Box {
        var items: [CalendarAppointment]
        init(_ items: [CalendarAppointment]) { self.items = items }
    }

    var appointments: [CalendarAppointment] { read() }

    func writableCalendars() -> [CalendarChoice] {
        calendars().filter { !readOnlyCalendarIDs.contains($0.id) }
    }

    func defaultCalendarID() -> String? { writableCalendars().first?.id }

    func editability(of appointment: CalendarAppointment) -> AppointmentEditability {
        guard read().contains(where: { $0.id == appointment.id && $0.start == appointment.start }) else { return .notFound }
        let invited = invitationIDs.contains(appointment.id) || !appointment.attendees.isEmpty
        return .judge(isCalDAV: AppointmentEditability.isCalDAV(appointment), calendarAllowsChanges: !readOnlyCalendarIDs.contains(appointment.calendarID),
                      hasAttendees: invited, isOrganizer: !invited)
    }

    func draft(for appointment: CalendarAppointment) -> AppointmentDraft? {
        guard let found = read().first(where: { $0.id == appointment.id && $0.start == appointment.start }) else { return nil }
        let detail = details[found.id]
        return AppointmentDraft(found, notes: detail?.notes ?? "", alert: detail?.alert)
    }

    func create(_ draft: AppointmentDraft) throws -> CalendarAppointment {
        try failIfAsked()
        let id = "memory-" + UUID().uuidString
        let (start, end) = draft.interval()
        let calendar = calendars().first { $0.id == draft.calendarID }
        let created = CalendarAppointment(
            id: id, title: draft.trimmedTitle, start: start, end: end, isAllDay: draft.isAllDay,
            calendarName: calendar?.title ?? "", calendarID: draft.calendarID, externalID: id,
            location: Self.place(draft.location), repeats: false, calendarColor: calendar?.color
        )
        details[id] = (draft.notes, draft.alert)
        write(read() + [created])
        return created
    }

    func update(_ appointment: CalendarAppointment, from original: AppointmentDraft, to draft: AppointmentDraft, span: EditSpan) throws -> CalendarAppointment {
        try failIfAsked()
        var all = read()
        guard let index = all.firstIndex(where: { $0.id == appointment.id && $0.start == appointment.start }) else { throw AppointmentEditError.notFound }
        let (start, end) = draft.interval()
        let shift = start.timeIntervalSince(appointment.start)
        let length = end.timeIntervalSince(start)
        let calendar = calendars().first { $0.id == draft.calendarID }
        func edited(_ item: CalendarAppointment, start: Date) -> CalendarAppointment {
            CalendarAppointment(
                id: item.id, title: draft.trimmedTitle, start: start, end: start.addingTimeInterval(length), isAllDay: draft.isAllDay,
                calendarName: calendar?.title ?? item.calendarName, calendarID: draft.calendarID, attendees: item.attendees,
                videoURL: item.videoURL, isDeclined: item.isDeclined, externalID: item.externalID, location: Self.place(draft.location),
                repeats: item.repeats, calendarColor: calendar?.color ?? item.calendarColor
            )
        }
        let updated = edited(all[index], start: start)
        all[index] = updated
        details[appointment.id] = (draft.notes, draft.alert)
        if appointment.isRecurring && span == .futureEvents {
            for (other, item) in all.enumerated() where other != index && item.seriesID == appointment.seriesID && item.start > appointment.start {
                all[other] = edited(item, start: item.start.addingTimeInterval(shift))
            }
        }
        write(all)
        return updated
    }

    func delete(_ appointment: CalendarAppointment, span: EditSpan) throws -> Bool {
        try failIfAsked()
        var all = read()
        guard all.contains(where: { $0.id == appointment.id && $0.start == appointment.start }) else { throw AppointmentEditError.notFound }
        all.removeAll { item in
            (item.id == appointment.id && item.start == appointment.start)
                || (appointment.isRecurring && span == .futureEvents && item.seriesID == appointment.seriesID && item.start > appointment.start)
        }
        write(all)
        return all.contains { $0.seriesID == appointment.seriesID }
    }

    private func failIfAsked() throws {
        if let failure {
            self.failure = nil
            throw AppointmentEditError.writing(failure.localizedDescription)
        }
    }

    private static func place(_ text: String) -> String? {
        let place = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return place.isEmpty ? nil : place
    }

    #if DEBUG
    /// A test run's: the appointments added for the test (`TodayCalendar.addForTesting`) and their calendars, else
    /// "Work" and "Home".
    static let testRun = MemoryEventEditor(
        read: { TodayCalendar.shared.testingForEditing },
        write: { TodayCalendar.shared.replaceForTesting($0) },
        calendars: {
            let known = TodayCalendar.shared.testCalendars.map { calendar in
                CalendarChoice(id: calendar.id, title: calendar.title,
                               color: TodayCalendar.shared.testingForEditing.first { $0.calendarID == calendar.id }?.calendarColor)
            }
            return known.isEmpty ? [CalendarChoice(id: "cal-work", title: "Work", color: "#1BADF8"), CalendarChoice(id: "cal-home", title: "Home", color: "#63DA38")] : known
        }
    )
    #endif
}
