import Foundation

// MARK: - The agenda of a bowl's To-dos (woday stage 4)

/// A bowl's To-dos filter is an agenda (woday stage 4, iPhone, iPad and Mac, built with the plan's recommendation E5):
/// Overdue · Today · Tomorrow · each day up to today + 7 that has a to-do · Later (every day after that) · No Date,
/// the bowl's done to-dos in a last block "Done". Only a view of the due day (`todoDueDay`): nothing is stored for it,
/// "Later" is only the name of the block after the week, no state of its own. Until 2026-12-02 the To-dos page of every
/// open to-do was the same agenda; it went with the page (owner: Smart in its place).
extension Todos {
    /// How many days after today still get a block of their own; later days are in "Later".
    static let agendaDays = 7

    /// A block of the agenda: the day column's words and the to-dos under it, in the order of "Sort By".
    struct AgendaBlock: Identifiable {
        enum Kind: Hashable {
            case overdue, today, tomorrow
            /// A day from today + 2 to today + `agendaDays` (its start).
            case day(Date)
            case later
            /// Without a due day.
            case none
            /// A bowl's done to-dos (its To-dos filter only; the To-dos page has none).
            case done
        }

        let kind: Kind
        var notes: [Note]
        /// The column's first line, bold: "Overdue", "Today", "Tomorrow", "Wed", "Later", "No Date", "Done".
        let title: String
        /// The column's second line for a day ("Mon 30", "2 Dec"); nil where it is the count (Overdue, Later, No Date,
        /// Done).
        let date: String?
        /// The block as a section head (the largest text sizes, a narrow Mac list): "Overdue", "Today", "Wed 2 Dec".
        let heading: String
        /// What VoiceOver says for the head, before the count: "Wednesday, 2 December", "Today, Monday, 30 November".
        let spoken: String

        var id: String {
            switch kind {
            case .overdue: "overdue"
            case .today: "today"
            case .tomorrow: "tomorrow"
            case .day(let date): "day-\(Int(date.timeIntervalSinceReferenceDate))"
            case .later: "later"
            case .none: "none"
            case .done: "done"
            }
        }

        /// The block in an accessibility identifier ("AgendaBlock-Overdue", "AgendaBlock-Wed"): the English title
        /// whatever the app's language.
        var fixedTitle: String {
            switch kind {
            case .overdue: return "Overdue"
            case .today: return "Today"
            case .tomorrow: return "Tomorrow"
            case .day(let date):
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.dateFormat = "EEE"
                return formatter.string(from: date)
            case .later: return "Later"
            case .none: return "No Date"
            case .done: return "Done"
            }
        }

        /// The column's second line: the day's date, else how many to-dos the block holds.
        var detail: String { date ?? "\(notes.count)" }

        /// "Wednesday, 2 December, 1 to-do": the block's head for VoiceOver.
        var accessibilityLabel: String { spoken + ", " + Todos.countText(notes.count) }

        /// The column in red: the to-dos are late.
        var isLate: Bool { kind == .overdue }
        /// The column in green (bold, in the strong green that reads as text): today.
        var isToday: Bool { kind == .today }
        /// The rows say their due day in the footer only where the column does not: Overdue (each its own day, red)
        /// and Later.
        var showsDueDay: Bool { kind == .overdue || kind == .later }
    }

    /// "1 to-do", "3 to-dos".
    static func countText(_ count: Int) -> String {
        String(localized: "\(count) to-dos")
    }

    /// The to-dos (not deleted) in the blocks of the agenda, empty blocks left out, each in the order of `byDue` (due
    /// day, reminder time, priority). Done ones only with `includesDone`, in a last block
    /// "Done", the one done last first. The days count from the start of `now`'s day in `calendar`, so a day of 23 or
    /// 25 hours (daylight saving) is one day; a repeating to-do has one due day, its next round, and so one row.
    /// `emptyDays` (while a to-do is dragged, woday stage 5): every day from today to today + `agendaDays` and "No
    /// Date" stand even without a to-do, as places to drop on.
    static func agenda(
        _ todos: [Note], includesDone: Bool = false, emptyDays: Bool = false,
        now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current
    ) -> [AgendaBlock] {
        let today = calendar.startOfDay(for: now)
        var overdue: [Note] = [], none: [Note] = [], later: [Note] = [], done: [Note] = []
        var days: [Int: [Note]] = [:]
        for note in todos where note.isTodo && !note.isDeleted {
            if note.isDone {
                if includesDone { done.append(note) }
                continue
            }
            guard let key = note.todoDue, let due = dueDate(key, calendar: calendar) else {
                none.append(note)
                continue
            }
            let offset = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: due)).day ?? 0
            switch offset {
            case ..<0: overdue.append(note)
            case 0...agendaDays: days[offset, default: []].append(note)
            default: later.append(note)
            }
        }

        func format(_ template: String, _ date: Date) -> String {
            let formatter = DateFormatter()
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.locale = locale
            formatter.setLocalizedDateFormatFromTemplate(template)
            return formatter.string(from: date)
        }

        var blocks: [AgendaBlock] = []
        if !overdue.isEmpty {
            let title = String(localized: "Overdue")
            blocks.append(AgendaBlock(kind: .overdue, notes: byDue(overdue), title: title, date: nil, heading: title, spoken: title))
        }
        for offset in emptyDays ? Array(0...agendaDays) : days.keys.sorted() {
            let notes = days[offset] ?? []
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            let long = format("EEEEdMMMM", day)
            let block: AgendaBlock
            switch offset {
            case 0:
                let title = String(localized: "Today")
                block = AgendaBlock(kind: .today, notes: byDue(notes), title: title, date: format("EEEd", day), heading: title,
                                    spoken: title + ", " + long)
            case 1:
                let title = String(localized: "Tomorrow")
                block = AgendaBlock(kind: .tomorrow, notes: byDue(notes), title: title, date: format("EEEd", day), heading: title,
                                    spoken: title + ", " + long)
            default:
                block = AgendaBlock(kind: .day(day), notes: byDue(notes), title: format("EEE", day), date: format("dMMM", day),
                                    heading: format("EEEdMMM", day), spoken: long)
            }
            blocks.append(block)
        }
        if !later.isEmpty {
            let title = String(localized: "Later")
            blocks.append(AgendaBlock(kind: .later, notes: byDue(later), title: title, date: nil, heading: title, spoken: title))
        }
        if !none.isEmpty || emptyDays {
            let title = String(localized: "No Date")
            blocks.append(AgendaBlock(kind: .none, notes: byDue(none), title: title, date: nil, heading: title,
                                      spoken: String(localized: "No Due Date")))
        }
        if !done.isEmpty {
            let title = String(localized: "state.done", defaultValue: "Done", comment: "State of a to-do or a change, and the button that marks a to-do as done; not the button that closes a sheet")
            let newest = done.sorted { a, b in
                let (x, y) = (doneDate(a), doneDate(b))
                return x != y ? x > y : a.id.uuidString < b.id.uuidString
            }
            blocks.append(AgendaBlock(kind: .done, notes: newest, title: title, date: nil, heading: title, spoken: title))
        }
        return blocks
    }
}
