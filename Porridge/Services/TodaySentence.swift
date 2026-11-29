import Foundation

/// The sentence of the day on top of Today, made from its plan (`TodayPlan`): its numbers are chips, and a chip leads to
/// its part of the page. Today it greets by the hour ("Good morning." until 12:00, "Good afternoon." until 18:00, then
/// "Good evening.") and says what is ahead: "Good morning. [3 appointments] and [3 to-dos] today, [2 from yesterday]."
/// or, while an appointment runs, "Good afternoon. [Lunch with Jonas] is on now, then [1 appointment] and [4 to-dos]."
/// Another day is named instead of greeted: "Thursday, 3 December: [2 appointments] and [2 to-dos]." (a day gone by:
/// "Monday, 23 November: [2 appointments], [1 to-do still open]."). Parts without anything fall away; with nothing at
/// all there is no sentence.
struct TodaySentence: Equatable {
    /// The color of a chip.
    enum Tone: Equatable {
        /// Appointments (navy).
        case appointment
        /// To-dos (green).
        case todo
        /// Late or left open (red).
        case late
    }

    /// Where a chip leads: the row of an appointment, of a to-do in the timeline, or of an entry elsewhere on the page
    /// (the card, Any Time).
    enum Target: Equatable {
        case appointment(String)
        case timelineTodo(UUID)
        case note(UUID)
    }

    enum Part: Equatable {
        case text(String)
        case chip(String, Tone, Target?)
    }

    var parts: [Part]

    /// The sentence as plain words (VoiceOver, tooltips, tests).
    var text: String {
        parts.map { part in
            switch part {
            case .text(let text): text
            case .chip(let text, _, _): text
            }
        }.joined()
    }

    /// The chips, in order.
    var chips: [(text: String, tone: Tone, target: Target?)] {
        parts.compactMap { part in
            if case .chip(let text, let tone, let target) = part { (text, tone, target) } else { nil }
        }
    }

    /// The sentence of `plan`, the plan of `day` at `now`; nil when there is nothing to say.
    static func make(plan: TodayPlan, day: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> TodaySentence? {
        let isToday = TodayDay.isToday(day, now: now, calendar: calendar)
        var appointments: [(key: String, isRunning: Bool, isOver: Bool, isAllDay: Bool, title: String)] = []
        var timedTodos: [UUID] = []
        for item in plan.timeline {
            switch item {
            case .allDay(let appointment, _):
                appointments.append((appointment.key, false, false, true, appointment.title))
            case .appointment(let appointment, _, let isRunning, let isOver):
                appointments.append((appointment.key, isRunning, isOver, false, appointment.title))
            case .todo(let note, _):
                timedTodos.append(note.id)
            case .now, .earlier:
                break
            }
        }
        // Folded into "N Earlier Appointments" (all of a day gone by): still the day's appointments; they are over.
        for appointment in plan.foldedAppointments where !appointments.contains(where: { $0.key == appointment.key }) {
            appointments.append((appointment.key, false, true, false, appointment.title))
        }
        // The to-dos of the day: at a time, under Any Time, and those the evening card took; the first one leads.
        var todoTarget: Target? = timedTodos.first.map { .timelineTodo($0) }
        var todoCount = timedTodos.count + plan.anyTime.count
        if todoTarget == nil, let first = plan.anyTime.first { todoTarget = .note(first.id) }
        if let card = plan.card, card.kind == .evening {
            todoCount += card.notes.count
            if todoTarget == nil, let first = card.notes.first { todoTarget = .note(first.id) }
        }

        guard isToday else {
            // Another day: its date, then all its appointments and the to-dos due on it.
            var chips: [Part] = []
            if !appointments.isEmpty {
                chips.append(.chip(count(appointments.count, one: "1 appointment", many: "appointments"), .appointment,
                                   appointments.first.map { .appointment($0.key) }))
            }
            let isPast = TodayDay.offset(of: day, now: now, calendar: calendar) < 0
            if todoCount > 0 {
                chips.append(isPast
                    ? .chip(count(todoCount, one: "1 to-do still open", many: "to-dos still open"), .late, todoTarget)
                    : .chip(count(todoCount, one: "1 to-do", many: "to-dos"), .todo, todoTarget))
            }
            guard !chips.isEmpty else { return nil }
            var parts: [Part] = [.text(dayName(day, now: now, calendar: calendar, locale: locale) + ": ")]
            parts += joined(chips, with: isPast ? ", " : " and ")
            parts.append(.text("."))
            return TodaySentence(parts: parts)
        }

        // Today: what is still ahead.
        let greeting = Self.greeting(now, calendar: calendar)
        let leftover = plan.card?.kind == .leftover ? plan.card : nil
        let running = appointments.last { $0.isRunning }
        var parts: [Part] = [.text(greeting + " ")]
        if let running {
            parts.append(.chip(running.title, .appointment, .appointment(running.key)))
            parts.append(.text(" " + String(localized: "is on now")))
            let then = appointments.filter { !$0.isAllDay && !$0.isOver && !$0.isRunning }
            var chips: [Part] = []
            if !then.isEmpty {
                chips.append(.chip(count(then.count, one: "1 appointment", many: "appointments"), .appointment, .appointment(then[0].key)))
            }
            if todoCount > 0 { chips.append(.chip(count(todoCount, one: "1 to-do", many: "to-dos"), .todo, todoTarget)) }
            if !chips.isEmpty {
                parts.append(.text(", " + String(localized: "then") + " "))
                parts += joined(chips, with: " and ")
            }
            if let leftover { parts += [.text(", ")] + [leftoverChip(leftover)] }
            parts.append(.text("."))
            return TodaySentence(parts: parts)
        }
        let ahead = appointments.filter { !$0.isOver }
        var chips: [Part] = []
        if !ahead.isEmpty {
            chips.append(.chip(count(ahead.count, one: "1 appointment", many: "appointments"), .appointment, .appointment(ahead[0].key)))
        }
        if todoCount > 0 { chips.append(.chip(count(todoCount, one: "1 to-do", many: "to-dos"), .todo, todoTarget)) }
        if chips.isEmpty {
            // Only what was left from before: "Good morning. [2 to-dos from yesterday]."
            guard let leftover else { return nil }
            parts.append(leftoverChip(leftover, alone: true))
        } else {
            parts += joined(chips, with: " and ")
            parts.append(.text(" " + (plan.card?.kind == .evening && ahead.isEmpty ? String(localized: "still open today") : String(localized: "today"))))
            if let leftover { parts += [.text(", "), leftoverChip(leftover)] }
        }
        parts.append(.text("."))
        return TodaySentence(parts: parts)
    }

    /// "Good morning." until 12:00, "Good afternoon." until 18:00, then "Good evening.".
    static func greeting(_ now: Date, calendar: Calendar = .current) -> String {
        let hour = calendar.component(.hour, from: now)
        if hour < 12 { return String(localized: "Good morning.") }
        if hour < 18 { return String(localized: "Good afternoon.") }
        return String(localized: "Good evening.")
    }

    /// "Thursday, 3 December" (with the year when it is another one), in the device's way of writing dates.
    static func dayName(_ day: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        let sameYear = calendar.component(.year, from: day) == calendar.component(.year, from: now)
        formatter.setLocalizedDateFormatFromTemplate(sameYear ? "EEEEdMMMM" : "EEEEdMMMMy")
        return formatter.string(from: day)
    }

    /// "1 appointment", "3 appointments".
    private static func count(_ count: Int, one: String, many: String) -> String {
        count == 1 ? one : "\(count) \(many)"
    }

    /// "2 from yesterday" ("2 from earlier" when not all were due yesterday); alone "2 to-dos from yesterday".
    private static func leftoverChip(_ card: TodayPlan.Card, alone: Bool = false) -> Part {
        let n = card.notes.count
        let text: String = switch (alone, card.isFromYesterday) {
        case (false, true): String(localized: "\(n) from yesterday")
        case (false, false): String(localized: "\(n) from earlier")
        case (true, true): n == 1 ? String(localized: "1 to-do from yesterday") : String(localized: "\(n) to-dos from yesterday")
        case (true, false): n == 1 ? String(localized: "1 to-do from earlier") : String(localized: "\(n) to-dos from earlier")
        }
        return .chip(text, .late, card.notes.first.map { .note($0.id) })
    }

    /// The chips with `separator` between them (the last with " and ").
    private static func joined(_ chips: [Part], with separator: String) -> [Part] {
        var parts: [Part] = []
        for (index, chip) in chips.enumerated() {
            if index > 0 { parts.append(.text(separator)) }
            parts.append(chip)
        }
        return parts
    }
}
