import Foundation

/// The clock of Today: which appointment runs, which are over, and which day is today. In a debug build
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

/// What the Today page shows of a day, free of views and of the shared calendar, so it can be tested: today a card on
/// top (in the morning "From Yesterday", in the evening "Still Open Today", never both), one timeline of the day's
/// appointments and the to-dos with a reminder at a time of that day, mixed by time (no now line and no guide line:
/// owner, 2026-11-30, "Wir wollen auf den Uhrzeit Strich auf Today komplett verzichten!"; owner, 2026-12-01: "Todos mit
/// Uhrzeit in zeitstrahl"), headed "Appointments" when it has one, under it "To-dos" (before "Any Time"; owner,
/// 2026-12-01: "Statt der Begrüßung lieber klassische Kategorie Überschriften für appointments und todo wenn
/// vorhanden"): the other open to-dos of the day, then
/// "Done Today", the to-dos done that day (owner, 2026-12-01: "Erledigte todo sollen auch angezeigt werden, aber in
/// Done Today"; not the earlier line "1 done today · Logbook"), then "Captured Today", what came in that day. iPhone, iPad and Mac build their lists from it.
struct TodayPlan {
    /// The two cards of today.
    enum CardKind: String {
        /// "From Yesterday" (or "Still Open from Earlier"): the open to-dos due before today, until the evening.
        case leftover
        /// "Still Open Today": from two hours before "Day Ends At", the open to-dos due by today.
        case evening
    }

    /// A card on top of today: its to-dos, and what its buttons do with them.
    struct Card {
        var kind: CardKind
        var notes: [Note]
        /// "From Yesterday": every one was due yesterday; else the card says "Still Open from Earlier".
        var isFromYesterday = false

        var title: String {
            switch kind {
            case .leftover: isFromYesterday ? String(localized: "From Yesterday") : String(localized: "Still Open from Earlier")
            case .evening: String(localized: "Still Open Today")
            }
        }

        /// The main button: "Move to Today", "Move to Tomorrow".
        var mainTitle: String {
            kind == .leftover ? String(localized: "Move to Today") : String(localized: "Move to Tomorrow")
        }

        /// The menu beside it: "Pick a Day", "Other Day".
        var otherTitle: String {
            kind == .leftover ? String(localized: "Pick a Day") : String(localized: "Other Day")
        }

        var systemImage: String { kind == .leftover ? "sunrise" : "moon" }

        /// The day the main button moves them to: today, or tomorrow.
        func mainKey(now: Date, calendar: Calendar = .current) -> String {
            Todos.dueKey(for: kind == .leftover ? .today : .tomorrow, now: now, calendar: calendar)
        }

        /// The quick days of the menu beside it: Tomorrow, This Weekend, Next Week (the evening's without Tomorrow,
        /// its main button); Pick Date… follows them.
        var otherChoices: [Todos.DueChoice] {
            kind == .leftover ? [.tomorrow, .thisWeekend, .nextWeek] : [.thisWeekend, .nextWeek]
        }
    }

    enum Item: Identifiable {
        /// An appointment of the whole day, with the entries linked to it (moved in under it).
        case allDay(CalendarAppointment, linked: [Note])
        /// An appointment at a time; `isRunning` today between its start and end, `isOver` once it ended.
        case appointment(CalendarAppointment, linked: [Note], isRunning: Bool, isOver: Bool)
        /// An open to-do whose reminder rings at this time of the day.
        case todo(Note, at: Date)

        var id: String {
            switch self {
            case .allDay(let appointment, _), .appointment(let appointment, _, _, _): "appointment-" + appointment.key
            case .todo(let note, _): "todo-" + note.id.uuidString
            }
        }
    }

    /// All-day appointments first, then appointments and to-dos with a time by their time (an appointment before a
    /// to-do of the same minute).
    var timeline: [Item] = []
    /// The links between the timeline's rows at a time, by item id (`TimelineTrack`): joined, or the free time between.
    var track: [String: TimelineTrack.Mark] = [:]
    /// The open to-dos of the day without a time on it ("To-dos"), in the order of `Todos.byDue` (on today the late ones
    /// too).
    var todos: [Note] = []

    /// The appointments of the timeline (all-day ones included), for the count beside "Appointments".
    var appointmentCount: Int {
        timeline.filter { if case .todo = $0 { false } else { true } }.count
    }
    /// The appointment a Record button stands at (the Mac's row, the iPhone's and iPad's mic in the row): today the one
    /// running (of several the one begun last), else the next one.
    var recordKey: String?

    /// Whether an appointment's menu and sheet offer Record Meeting (owner, 2026-11-30: "Today: warum kann ich nicht
    /// direkt ein Meeting aufnehmen aus einem Termin?"): every appointment of today, also one whose end has passed (a
    /// meeting that runs over or is recorded afterwards), and every one still to come; not one of an earlier day.
    static func offersRecording(_ appointment: CalendarAppointment, now: Date, calendar: Calendar = .current) -> Bool {
        appointment.end > now || calendar.isDate(appointment.start, inSameDayAs: now) || calendar.isDate(appointment.end, inSameDayAs: now)
    }
    /// Today's card, if one shows.
    var card: Card?
    /// What came in on the day and is not on the page already, the newest first: at most `capturedLimit` unless all
    /// are asked for. Never in the future.
    var captured: [Note] = []
    /// How many came in on the day (for "Show All 12").
    var capturedTotal = 0
    /// What was done on the day ("Done Today", "Done on This Day"; owner, 2026-12-01: "Erledigte todo sollen auch
    /// angezeigt werden, aber in Done Today"), newest first, as the Logbook lists it (`Todos.logbookEntries`): each
    /// done to-do by the moment it was done, and each round done of a repeating to-do (`@doneLog`; the to-do itself
    /// is open again for its next round).
    var done: [Todos.LogbookEntry] = []

    /// Nothing on the day: no appointment, no open to-do, no card, nothing captured, nothing done.
    var isEmpty: Bool {
        todos.isEmpty && card == nil && captured.isEmpty && timeline.isEmpty && done.isEmpty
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

    /// A card shows this many to-dos, then "And 4 More".
    static let cardRows = 3
    /// "Captured Today" shows this many, then "Show All 12".
    static let capturedLimit = 5

    /// The plan of `day` at `now`. `appointments` are the day's (declined ones already left out), used only when
    /// `status` is granted; `linked` gives the entries linked to an appointment. Every appointment of the
    /// day is a row of its own at its time, also long after it ended (owner, 2026-11-30: "wir blenden jetzt earlyer
    /// appointments aus, das war nie angefordert. wollen alle sehen"). `cards`: the settings of today's cards (nil: no cards, as on a device without
    /// them). `showsAllCaptured`: "Captured Today" without its limit.
    static func build(
        notes: [Note], appointments: [CalendarAppointment], status: CalendarAccess.Status, day: Date, now: Date,
        calendar: Calendar = .current, linked: (CalendarAppointment) -> [Note] = { _ in [] },
        cards: TodaySettings? = nil, showsAllCaptured: Bool = false
    ) -> TodayPlan {
        let isToday = TodayDay.isToday(day, now: now, calendar: calendar)
        let dayKey = Todos.dueKey(day, calendar: calendar)
        let dayStart = calendar.startOfDay(for: day)
        let isFuture = dayStart > calendar.startOfDay(for: now)
        // Today from two hours before the end of the day: the evening card takes the to-dos due by today, those of
        // To-dos and those whose time has passed (unless it is off or hidden today).
        let inEvening = isToday && cards.map { now >= $0.eveningStart(of: dayStart, calendar: calendar) } ?? false
        let eveningCard = inEvening && cards.map { $0.eveningReview && !$0.isHidden(.evening, on: dayKey) } ?? false
        let shownAppointments = status == .granted ? appointments : []
        let open = TodayTodos.open(notes, on: day, now: now, calendar: calendar)
        var plan = TodayPlan()

        // The entries under each appointment, each only once.
        var underAppointments = Set<UUID>()
        var linkedByKey: [String: [Note]] = [:]
        for appointment in shownAppointments {
            let list = TodayTodos.shown(linked(appointment)).filter { !underAppointments.contains($0.id) }
            linkedByKey[appointment.key] = list
            underAppointments.formUnion(list.map(\.id))
        }

        // Things at a time: (when, appointment before to-do, order as given, item).
        var timed: [(at: Date, rank: Int, order: Int, item: Item)] = []
        var allDay: [Item] = []
        for (index, appointment) in shownAppointments.enumerated() {
            let notes = linkedByKey[appointment.key] ?? []
            if appointment.isAllDay {
                allDay.append(.allDay(appointment, linked: notes))
                continue
            }
            let isRunning = isToday && appointment.start <= now && now < appointment.end
            timed.append((appointment.start, 0, index,
                          .appointment(appointment, linked: notes, isRunning: isRunning, isOver: appointment.end <= now)))
        }
        var passed: [(at: Date, note: Note)] = []
        for (index, note) in open.enumerated() where !underAppointments.contains(note.id) {
            // A reminder on another day than the one shown (a late to-do's) puts it under To-dos.
            if let reminder = note.todoReminder, reminder.day == dayKey, let at = reminder.date(calendar: calendar) {
                if eveningCard, at <= now {
                    passed.append((at, note))
                } else {
                    timed.append((at, 1, index, .todo(note, at: at)))
                }
            } else {
                plan.todos.append(note)
            }
        }
        if eveningCard {
            // "Still Open Today": the to-dos whose time has passed, by their time, then those of To-dos.
            let still = passed.sorted { $0.at < $1.at }.map(\.note) + plan.todos
            if !still.isEmpty {
                plan.card = Card(kind: .evening, notes: still)
                plan.todos = []
            }
        } else if isToday, let cards, !inEvening, !cards.isHidden(.leftover, on: dayKey) {
            // "From Yesterday": the late ones, until the evening; hidden, they stay red under To-dos.
            let late = plan.todos.filter { ($0.todoDue ?? dayKey) < dayKey }
            if !late.isEmpty {
                let yesterday = Todos.dueKey(TodayDay.step(dayStart, by: -1, calendar: calendar), calendar: calendar)
                plan.card = Card(kind: .leftover, notes: late, isFromYesterday: late.allSatisfy { $0.todoDue == yesterday })
                let lateIDs = Set(late.map(\.id))
                plan.todos.removeAll { lateIDs.contains($0.id) }
            }
        }
        timed.sort { ($0.at, $0.rank, $0.order) < ($1.at, $1.rank, $1.order) }

        plan.timeline = allDay + timed.map(\.item)
        plan.track = TimelineTrack.marks(plan.timeline)

        if isToday {
            let timedAppointments = shownAppointments.filter { !$0.isAllDay }
            let running = timedAppointments.filter { $0.start <= now && now < $0.end }
            plan.recordKey = (running.max { $0.start < $1.start } ?? timedAppointments.first { $0.start > now })?.key
        }

        // What was done on the day, newest first.
        let doneEnd = TodayDay.step(dayStart, by: 1, calendar: calendar)
        plan.done = Todos.logbookEntries(notes).filter { $0.date >= dayStart && $0.date < doneEnd }

        // What came in on the day (not on a day still to come).
        if !isFuture {
            let dayEnd = TodayDay.step(dayStart, by: 1, calendar: calendar)
            let onDay = { (date: Date) in date >= dayStart && date < dayEnd }
            // Not what the page shows already (in the timeline, under an appointment, in the card or To-dos), and no
            // done to-do (Today shows only what is open).
            var shown = Set(plan.linkedNotes.map(\.id))
            for item in plan.timeline { if case .todo(let note, _) = item { shown.insert(note.id) } }
            shown.formUnion(plan.todos.map(\.id))
            shown.formUnion(plan.card?.notes.map(\.id) ?? [])
            let came = notes.filter { note in
                !note.isDeleted && onDay(note.createdAt) && !(note.isTodo && note.isDone) && !shown.contains(note.id)
            }.sorted { $0.createdAt != $1.createdAt ? $0.createdAt > $1.createdAt : $0.id.uuidString < $1.id.uuidString }
            plan.capturedTotal = came.count
            plan.captured = showsAllCaptured ? came : Array(came.prefix(capturedLimit))
        }
        return plan
    }

    /// The to-dos done on a day, counted as the Logbook lists them (`Todos.logbookEntries`): each done to-do by its
    /// day done, and each round done of a repeating one (`@doneLog`). Only for today's ring in the week strip
    /// (`DayStrip`); Today lists them under "Done Today" (`done`).
    static func doneCount(_ notes: [Note], on day: (Date) -> Bool) -> Int {
        var count = 0
        for note in notes where note.isTodo && !note.isDeleted {
            if note.isDone, day(Todos.doneDate(note)) { count += 1 }
            count += note.todoDoneLog.filter(day).count
        }
        return count
    }

    /// The toast of moving to-dos to a day (`Undoable.moveDue`): "Moved 2 to-dos to today" ("… to tomorrow", "… to Thu
    /// 3 Dec"); for one "Due Today", "Due Tomorrow", "Due Thu 3 Dec".
    static func moveMessage(_ key: String, count: Int, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let day = Todos.dueDate(key, calendar: calendar) ?? now
        switch TodayDay.offset(of: day, now: now, calendar: calendar) {
        case 0: return count == 1 ? String(localized: "Due Today") : String(localized: "Moved \(count) to-dos to today")
        case 1: return count == 1 ? String(localized: "Due Tomorrow") : String(localized: "Moved \(count) to-dos to tomorrow")
        default:
            let formatter = DateFormatter()
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.locale = locale
            let sameYear = calendar.component(.year, from: day) == calendar.component(.year, from: now)
            formatter.setLocalizedDateFormatFromTemplate(sameYear ? "EEEdMMM" : "EEEdMMMy")
            let name = formatter.string(from: day)
            return count == 1 ? String(localized: "Due \(name)") : String(localized: "Moved \(count) to-dos to \(name)")
        }
    }

    /// The hint of the day as Today shows it: the one about late to-dos gives way while "From Yesterday" shows them.
    func shows(_ hint: DailyHint?) -> DailyHint? {
        guard let hint else { return nil }
        return hint.kind == .overdue && card?.kind == .leftover ? nil : hint
    }

    /// "10:00" (or "10:00 AM"), as the device writes times.
    static func time(_ date: Date) -> String {
        AppointmentTime.time(date)
    }
}

/// The line under an appointment's title, the same rule on the iPhone, the iPad and the Mac (2026-11-30, after a look at
/// proposal A; the Mac since the test run of 2026-12-01): the time ("12:30–13:30", "Now · until 13:30") is never cut;
/// the bowl's name takes the room left and is cut at its end, but keeps a few letters; where that does not fit the
/// count of linked entries goes first, then the bowl. Only where the time alone does not fit may it give way.
enum AppointmentLine {
    enum Bowl: Hashable {
        /// The whole name.
        case whole
        /// Cut at its end, with room for a few letters at least (`choose`'s `minBowl`).
        case shortened
        case none
    }

    struct Choice: Hashable {
        var bowl: Bowl
        var links: Bool
        /// The last choice: the time alone, made smaller (iPhone) or cut (Mac) when even it does not fit.
        var timeMayShrink = false
    }

    /// The choices in the order they are tried (the iPhone's `ViewThatFits` tries them in this order too).
    static let choices: [Choice] = [
        Choice(bowl: .whole, links: true),
        Choice(bowl: .shortened, links: true),
        Choice(bowl: .whole, links: false),
        Choice(bowl: .shortened, links: false),
        Choice(bowl: .none, links: true),
        Choice(bowl: .none, links: false, timeMayShrink: true),
    ]

    /// The first choice that fits `width`, from the widths the parts need whole: `bowl` nil without a bowl, `links`
    /// nil without linked entries; `minBowl` the least the cut bowl keeps (its symbol or separator and a few letters);
    /// `spacing` between two parts.
    static func choose(width: CGFloat, time: CGFloat, bowl: CGFloat?, links: CGFloat?, minBowl: CGFloat, spacing: CGFloat) -> Choice {
        for choice in choices {
            var parts = [time]
            switch choice.bowl {
            case .whole:
                guard let bowl else { continue }
                parts.append(bowl)
            case .shortened:
                guard let bowl, bowl > minBowl else { continue }
                parts.append(minBowl)
            case .none:
                break
            }
            if choice.links {
                guard let links else { continue }
                parts.append(links)
            }
            let needed = parts.reduce(0, +) + spacing * CGFloat(parts.count - 1)
            if needed <= width + 0.5 { return choice }
        }
        return choices[choices.count - 1]
    }

    /// Mac: the priority at which a table with automatic row heights holds a cell at its column's width
    /// (`Cell_Width`, 500). A part of a row that resists being cut harder than this makes the cell wider than its row.
    static let cellWidthPriority: Float = 500
    /// Mac: how hard each part of the line resists being cut: the bowl gives way first, then the links, the time last;
    /// all below `cellWidthPriority`. The time at 760 and the links at 740 widened the cell when the links were shown
    /// (381 pt in a 252 pt column), the line then measured narrower and hid them again, then wider, and so on, until
    /// AppKit gave up with an exception ("more Update Constraints in Window passes than there are views") and the app
    /// ended (Today, a running appointment with linked entries in a narrow list).
    static let bowlResistance: Float = 250
    static let linksResistance: Float = 480
    static let timeResistance: Float = 490
}

/// Mac: how hard the parts of the other list rows (an entry's, a section's head, a row that leads somewhere) resist
/// being cut, all below `AppointmentLine.cellWidthPriority`, so a row never measures wider than its column: the text
/// gives way first (cut at its end or wrapped), then the suggested bowl, then the detail under an appointment, the
/// state ("Summarized") and a count last. Parts of a fixed width (the time column, the icon, the to-do's box, the
/// picture) fit the narrowest column (252 pt) together. With the state and the detail at 750 and more, an entry under an
/// appointment in Today measured 322 pt in a 252 pt column (the "Sum…" chip cut, the box over the edge) and was laid
/// out again and again.
enum ListRowParts {
    static let textResistance: Float = 250
    static let suggestionResistance: Float = 260
    static let detailResistance: Float = 480
    static let stateResistance: Float = 490
    static let countResistance: Float = 490
}
