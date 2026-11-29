import Foundation
import SwiftData

// MARK: - Dragging onto a day (woday stage 5)

/// A to-do dragged onto a day gets that day as its due day (woday stage 5, built with the plan's recommendation E1:
/// no "Later"): the days of Today's week strip, the blocks of the To-dos agenda (and of a bowl's To-dos filter) and,
/// on the Mac and the iPad, the sidebar's "Today". Only to-dos take a day: notes, meetings and links dragged onto a
/// day are refused with the hint "Only to-dos get a day" and never become to-dos. The day is set as from Today's
/// cards (`Undoable.moveDue`, `Todos.setDue`): a reminder moves along at its time, a repeating to-do counts from its
/// new day, and one toast ("Due Thu 3 Dec", "Moved 2 to-dos to tomorrow") takes it all back. Nothing new is stored.
@MainActor
enum DayDrop {
    /// Where a drop lands.
    enum Target: Hashable {
        /// A day ("yyyy-MM-dd"): a day of the strip, the sidebar's Today, an agenda block of one day.
        case day(String)
        /// The agenda's "Later": the first day after the agenda's week; a to-do already later than the week stays.
        case later(String)
        /// The agenda's "No Date": the due day is taken away.
        case noDate

        /// The due day the to-dos get (nil: none).
        var key: String? {
            switch self {
            case .day(let key), .later(let key): key
            case .noDate: nil
            }
        }
    }

    /// The target of an agenda block: nil for the blocks that take nothing (Overdue: no day is late on purpose; a
    /// bowl's Done).
    static func target(for kind: Todos.AgendaBlock.Kind, now: Date = TodayClock.now, calendar: Calendar = .current) -> Target? {
        let today = calendar.startOfDay(for: now)
        func key(_ offset: Int) -> String? {
            calendar.date(byAdding: .day, value: offset, to: today).map { Todos.dueKey($0, calendar: calendar) }
        }
        switch kind {
        case .overdue, .done: return nil
        case .today: return key(0).map(Target.day)
        case .tomorrow: return key(1).map(Target.day)
        case .day(let date): return .day(Todos.dueKey(date, calendar: calendar))
        case .later: return key(Todos.agendaDays + 1).map(Target.later)
        case .none: return .noDate
        }
    }

    /// What a drop of `notes` on a target would do, worked out before anything changes (for the highlight).
    struct Plan {
        /// The to-dos whose due day changes.
        var todos: [Note] = []
        /// What is not a to-do (notes, meetings, links): never takes a day.
        var refused: [Note] = []
        /// To-dos that stay as they are: done, deleted, in a bowl shared with me to view only, or already on that day.
        var unchanged: [Note] = []

        /// The drop is taken: at least one to-do gets the day.
        var accepts: Bool { !todos.isEmpty }

        /// "Only to-dos get a day": nothing would move and something dragged is not a to-do.
        var hint: String? {
            todos.isEmpty && !refused.isEmpty ? hintText : nil
        }
    }

    nonisolated static var hintText: String { String(localized: "Only to-dos get a day") }

    /// Sorts the dragged entries for a target. A drag with a to-do in a bowl shared with me to view only is taken for
    /// the others; that one stays.
    static func plan(_ notes: [Note], on target: Target, now: Date = TodayClock.now, calendar: Calendar = .current) -> Plan {
        var plan = Plan()
        let lastAgendaDay = calendar.date(byAdding: .day, value: Todos.agendaDays, to: calendar.startOfDay(for: now))
        func isLater(_ due: String?) -> Bool {
            guard let due, let day = Todos.dueDate(due, calendar: calendar), let lastAgendaDay else { return false }
            return day > lastAgendaDay
        }
        for note in notes {
            guard note.isTodo else {
                plan.refused.append(note)
                continue
            }
            guard !note.isDone, !note.isDeleted, !BowlSharing.shared.isReadOnly(note) else {
                plan.unchanged.append(note)
                continue
            }
            let due = note.todoDue
            let stays: Bool = switch target {
            case .day(let key): due == key
            case .noDate: due == nil
            // Already after the agenda's week: it is in "Later" and keeps its own day.
            case .later: isLater(due)
            }
            if stays { plan.unchanged.append(note) } else { plan.todos.append(note) }
        }
        return plan
    }

    /// Drops `notes` on `target`: the to-dos get the day with one undo toast; the rest stays. Returns whether anything
    /// was taken.
    @discardableResult
    static func perform(_ notes: [Note], on target: Target, in context: ModelContext, now: Date = TodayClock.now,
                        calendar: Calendar = .current, toast: UndoToast = .shared) -> Bool {
        let plan = plan(notes, on: target, now: now, calendar: calendar)
        guard plan.accepts else { return false }
        Undoable.moveDue(target.key, plan.todos, in: context, now: now, toast: toast)
        return true
    }

    /// "Due Thu 3 Dec" ("Moved 2 to-dos to tomorrow", "No Due Date"): what a drop says while it hovers and in its toast.
    static func label(_ target: Target, count: Int, now: Date = TodayClock.now) -> String {
        guard let key = target.key else { return TodayPlan.clearMessage(count: count) }
        return TodayPlan.moveMessage(key, count: count, now: now)
    }
}

extension TodayPlan {
    /// The toast of taking the due day away by a drop on "No Date": "No Due Date" for one, "Due date cleared for 2 to-dos".
    static func clearMessage(count: Int) -> String {
        count == 1 ? String(localized: "No Due Date") : String(localized: "Due date cleared for \(count) to-dos")
    }
}
