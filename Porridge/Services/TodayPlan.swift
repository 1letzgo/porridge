import Foundation

/// The clock of Today: the now line, which appointment runs, which are over, and which day is today. In a debug build
/// it can be fixed, so that a morning, noon or evening can be looked at and tested at any hour: the launch argument
/// `-todayNow 2026-11-30T20:15` (the device's zone), or the Mac driver's `now <HH:mm>`. A release build always has the
/// real time.
enum TodayClock {
    static var now: Date {
        #if DEBUG
        if let fixed { return fixed }
        #endif
        return Date()
    }

    #if DEBUG
    /// The fixed time, if any (`-todayNow`, or set by a test driver).
    nonisolated(unsafe) static var fixed: Date? = UserDefaults.standard.string(forKey: "todayNow").flatMap { parse($0) }
    #endif

    /// "yyyy-MM-dd'T'HH:mm" in `calendar`'s zone (the form of a to-do's reminder); nil for anything else.
    static func parse(_ text: String, calendar: Calendar = .current) -> Date? {
        // A day that does not exist ("2026-13-30") is no time, not one the calendar rolls over to.
        guard let reminder = TodoReminder(text.trimmingCharacters(in: .whitespaces)), let date = reminder.date(calendar: calendar),
              Todos.dueKey(date, calendar: calendar) == reminder.day else { return nil }
        return date
    }
}

/// What the Today page shows of a day, free of views and of the shared calendar, so it can be tested: one timeline
/// of the day's appointments and the to-dos with a reminder at a time of that day, mixed by time, with the now line
/// (today only), and under it "Any Time": the other open to-dos of the day. iPhone, iPad and Mac build their lists
/// from it.
struct TodayPlan {
    enum Item: Identifiable {
        /// An appointment of the whole day, with the entries linked to it (moved in under it).
        case allDay(CalendarAppointment, linked: [Note])
        /// An appointment at a time; `isRunning` today between its start and end, `isOver` once it ended.
        case appointment(CalendarAppointment, linked: [Note], isRunning: Bool, isOver: Bool)
        /// An open to-do whose reminder rings at this time of the day.
        case todo(Note, at: Date)
        /// The line of now (today only).
        case now(Date)
        /// Appointments over for more than an hour, folded into one row (today only, from two on).
        case earlier(count: Int)

        var id: String {
            switch self {
            case .allDay(let appointment, _), .appointment(let appointment, _, _, _): "appointment-" + appointment.key
            case .todo(let note, _): "todo-" + note.id.uuidString
            case .now: "now"
            case .earlier: "earlier"
            }
        }
    }

    /// All-day appointments first, then appointments and to-dos with a time by their time (an appointment before a
    /// to-do of the same minute), the now line among them.
    var timeline: [Item] = []
    /// The open to-dos of the day without a time on it, in the order of `Todos.byDue` (on today the late ones too).
    var anyTime: [Note] = []
    /// The appointment a Record button stands at (Mac): today the one running (of several the one begun last), else
    /// the next one.
    var recordKey: String?
    /// How many appointments the row "N Earlier Appointments" holds (0: none folded).
    var earlierCount = 0

    /// Nothing on the day: no appointment, no to-do (the now line alone is nothing).
    var isEmpty: Bool {
        anyTime.isEmpty && timeline.allSatisfy { if case .now = $0 { true } else { false } }
    }

    /// The entries moved in under appointments.
    var linkedNotes: [Note] {
        timeline.flatMap { item -> [Note] in
            switch item {
            case .allDay(_, let linked), .appointment(_, let linked, _, _): linked
            default: []
            }
        }
    }

    /// How long after its end an appointment folds into "Earlier Appointments".
    static let foldAfter: TimeInterval = 3600
    /// From how many such appointments on they fold.
    static let foldFrom = 2

    /// The plan of `day` at `now`. `appointments` are the day's (declined ones already left out), used only when
    /// `status` is granted; `linked` gives the entries linked to an appointment. `showsEarlier`: the folded appointments
    /// are shown again after their row.
    static func build(
        notes: [Note], appointments: [CalendarAppointment], status: CalendarAccess.Status, day: Date, now: Date,
        calendar: Calendar = .current, linked: (CalendarAppointment) -> [Note] = { _ in [] }, showsEarlier: Bool = false
    ) -> TodayPlan {
        let isToday = TodayDay.isToday(day, now: now, calendar: calendar)
        let dayKey = Todos.dueKey(day, calendar: calendar)
        let shownAppointments = status == .granted ? appointments : []
        let open = TodayTodos.open(notes, on: day, now: now, calendar: calendar)
        let openIDs = Set(open.map(\.id))

        // Today, appointments over for more than an hour fold, from two on.
        let foldable = isToday ? shownAppointments.filter { !$0.isAllDay && $0.end.addingTimeInterval(foldAfter) <= now } : []
        let folded = foldable.count >= foldFrom ? Set(foldable.map(\.key)) : []

        // The entries under each appointment, each only once. Under a folded appointment an open to-do of the day is
        // not hidden with it: it stays in the timeline or under Any Time.
        var underAppointments = Set<UUID>()
        var linkedByKey: [String: [Note]] = [:]
        for appointment in shownAppointments {
            var list = TodayTodos.shown(linked(appointment)).filter { !underAppointments.contains($0.id) }
            if folded.contains(appointment.key) { list = list.filter { !openIDs.contains($0.id) } }
            linkedByKey[appointment.key] = list
            underAppointments.formUnion(list.map(\.id))
        }

        // Things at a time: (when, appointment before to-do, order as given, item, folded).
        var timed: [(at: Date, rank: Int, order: Int, item: Item, isFolded: Bool)] = []
        var plan = TodayPlan()
        var allDay: [Item] = []
        for (index, appointment) in shownAppointments.enumerated() {
            let notes = linkedByKey[appointment.key] ?? []
            if appointment.isAllDay {
                allDay.append(.allDay(appointment, linked: notes))
                continue
            }
            let isRunning = isToday && appointment.start <= now && now < appointment.end
            timed.append((appointment.start, 0, index,
                          .appointment(appointment, linked: notes, isRunning: isRunning, isOver: appointment.end <= now),
                          folded.contains(appointment.key)))
        }
        for (index, note) in open.enumerated() where !underAppointments.contains(note.id) {
            // A reminder on another day than the one shown (a late to-do's) puts it under Any Time.
            if let reminder = note.todoReminder, reminder.day == dayKey, let at = reminder.date(calendar: calendar) {
                timed.append((at, 1, index, .todo(note, at: at), false))
            } else {
                plan.anyTime.append(note)
            }
        }
        timed.sort { ($0.at, $0.rank, $0.order) < ($1.at, $1.rank, $1.order) }

        plan.timeline = allDay
        // The now line follows everything that began by now (a running appointment stands above it); without anything
        // at a time there is no line.
        var nowShown = !isToday || timed.isEmpty
        var earlierShown = false
        for entry in timed {
            if !nowShown, entry.at > now {
                plan.timeline.append(.now(now))
                nowShown = true
            }
            if entry.isFolded {
                if !earlierShown {
                    plan.timeline.append(.earlier(count: folded.count))
                    earlierShown = true
                }
                if !showsEarlier { continue }
            }
            plan.timeline.append(entry.item)
        }
        if !nowShown { plan.timeline.append(.now(now)) }
        plan.earlierCount = folded.count

        if isToday {
            let timedAppointments = shownAppointments.filter { !$0.isAllDay }
            let running = timedAppointments.filter { $0.start <= now && now < $0.end }
            plan.recordKey = (running.max { $0.start < $1.start } ?? timedAppointments.first { $0.start > now })?.key
        }
        return plan
    }

    /// "10:00" (or "10:00 AM"), as the device writes times.
    static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}
