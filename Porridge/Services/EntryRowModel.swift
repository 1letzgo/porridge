import Foundation

/// The color of an entry's kind, the one rule for its icon in a list row, the bar of its page and Triage's card
/// (iPhone and Mac): to-dos green, links orange, meetings and stored files navy, every other note sky. The interfaces
/// turn it into their own brand color (`Color(_:)` on the iPhone, `NSColor(_:)` on the Mac).
enum EntryKindColor: Equatable {
    case task, link, navy, sky
}

extension Note {
    /// The color of the entry's kind (`EntryKind`, `EntryKindColor`): a to-do green whatever it holds.
    var kindColor: EntryKindColor {
        switch EntryKind(self) {
        case .todo: .task
        case .link: .link
        case .meeting, .image, .document: .navy
        case .note: .sky
        }
    }
}

/// What the footer of an entry's row in a list says, as plain values both interfaces only draw (iPhone `NoteRow`, Mac
/// `NoteCellView`): the parts in their order (each a text, a symbol and a tone), the state badge at the end, and the
/// activity of a shared bowl.
///
/// Where the two interfaces still draw a part differently, `Style` names it (`phone`, `mac`): the decision which way
/// is right is open.
@MainActor
struct EntryRowModel: Equatable {
    /// The color of a part; the views map it to their brand colors.
    enum Tone: Equatable {
        /// Grey, the footer's own color.
        case secondary
        /// Red (`BrandDangerText`): the days left in the trash, a late due day.
        case danger
        /// Green (`BrandTaskText`): today's due day, every subtask ticked.
        case task
        /// Violet as text (`BrandProject`, readable): bowl names, who changed what.
        case bowl
    }

    /// What a part says.
    enum Role: Equatable {
        /// "12 days left" in Recently Deleted.
        case trashCountdown
        /// "30 Oct 10:52", when it was last changed.
        case date
        /// In the Inbox: how long it has been waiting there.
        case inboxAge
        /// A to-do's due day.
        case dueDay
        /// A to-do repeats (iPhone, `Style.marksRepeat`).
        case repeats
        /// A to-do's reminder: a bell, with its time while it is due today.
        case reminder
        /// "2/5" subtasks ticked.
        case progress
        /// The bowls of an entry in a list that mixes them.
        case bowls
        /// A link's site.
        case domain
        /// A meeting's length.
        case duration
        /// How many speakers a meeting has.
        case speakers
        /// Someone else added or changed it in a shared bowl (Mac, `Style.activityInFooter`).
        case activity
    }

    struct Part: Equatable {
        let role: Role
        var text: String
        var symbol: String?
        var tone: Tone = .secondary
        var isBold = false
        /// The subtasks ticked (`Role.progress`), for VoiceOver.
        var progress: Todos.Progress?

        /// Left out of the iPhone's compact footer (a narrow row): the Inbox age, the site and the speakers.
        var givesWayWhenNarrow: Bool { role == .inboxAge || role == .domain || role == .speakers }
        /// One of the due day's parts (day, repeat, reminder), which the iPhone draws as one group.
        var isDuePart: Bool { role == .dueDay || role == .repeats || role == .reminder }
    }

    /// The state at the end of the footer, drawn as a small symbol in its color, never as words (owner, 2026-12-02:
    /// "Summarized etc nicht ausschreiben sondern nur kleines Icon"; iPhone, iPad and Mac): `text` is what VoiceOver
    /// says and the Mac's tooltip shows.
    struct Badge: Equatable {
        enum Kind: Equatable {
            /// Being processed: the stage ("Transcribing…"), a spinner in place of a symbol.
            case processing
            case failed
            /// A meeting waiting for its transcription, here or on another device.
            case waiting
            /// A summary with to-dos waiting to be taken on.
            case suggestedTodos
            case summarized
        }

        let kind: Kind
        /// The state in words: spoken, and the Mac's tooltip; never drawn in a row.
        let text: String
        /// The state's symbol (`Symbol`); nil while processing, where a spinner stands.
        var symbol: String?
        /// A number beside the symbol: how many to-dos are suggested.
        var count: Int?

        var isSpinning: Bool { kind == .processing }

        /// The symbols of the states, one place for iPhone, iPad and Mac.
        enum Symbol {
            static let failed = "exclamationmark.triangle.fill"
            /// Waiting for its transcription on this device: queued.
            static let waitingHere = "clock"
            /// Its recording is on another device, which transcribes it.
            static let waitingElsewhere = "laptopcomputer.and.iphone"
            static let suggestedTodos = "checklist"
            /// A summary is there: a text with a tick. Not sparkles: they stand for "let AI do this" (Summarize, ✦ AI)
            /// and for the Inbox's suggested bowl at the end of the same footer.
            static let summarized = "text.badge.checkmark"
        }
    }

    /// A row of a bowl's To-dos agenda (iPhone `AgendaRowStyle`, Mac `AgendaSlot`).
    struct Agenda: Equatable {
        /// The footer says the due day (Overdue, Later); elsewhere the block's head says it.
        var showsDueDay: Bool
    }

    /// Where the iPhone and the Mac draw the row differently today (decision open).
    struct Style: Equatable {
        /// A repeating to-do has a repeat symbol after its due day (iPhone); the Mac shows none.
        var marksRepeat: Bool
        /// The reminder's time is bold beside a late or today's due day (iPhone, the due group is bold as one); on the
        /// Mac only the day is.
        var boldsReminder: Bool
        /// The speakers as "3 speakers" (Mac) instead of a symbol of two people and "3" (iPhone).
        var speakersAsWords: Bool
        /// The shared bowl's activity as the footer's last part (Mac); the iPhone shows it on a line of its own
        /// (`EntryRowModel.activity`).
        var activityInFooter: Bool
        /// A link's site has a link symbol before it (iPhone).
        var marksSite: Bool

        static let phone = Style(marksRepeat: true, boldsReminder: true, speakersAsWords: false, activityInFooter: false, marksSite: true)
        static let mac = Style(marksRepeat: false, boldsReminder: false, speakersAsWords: true, activityInFooter: true, marksSite: false)
    }

    var parts: [Part] = []
    var badge: Badge?
    /// The shared bowl's activity on a line of its own (iPhone); nil when `Style.activityInFooter` put it in `parts`.
    var activity: String?

    /// The footer of `note`'s row.
    /// - Parameters:
    ///   - bucketNames: the bowls to name (a list that mixes bowls); empty names none.
    ///   - showsInboxAge: the Inbox's list says how long the entry has been waiting.
    ///   - agenda: a row of a bowl's To-dos agenda; nil everywhere else.
    ///   - stage: the stage of the processing going on, if any.
    ///   - suggestedTodos: the to-dos its summary suggests and that are not taken on yet.
    ///   - activity: who changed it in a shared bowl (`BowlSharing.activityLine`).
    ///   - audioIsLocal: the recording is on this device (`AudioStore.isLocal`).
    ///   - now: the time for the days left in the trash and the Inbox age.
    init(
        _ note: Note,
        bucketNames: [String] = [],
        showsInboxAge: Bool = false,
        agenda: Agenda? = nil,
        stage: String? = nil,
        suggestedTodos: Int = 0,
        activity: String? = nil,
        audioIsLocal: Bool = false,
        style: Style,
        now: Date = Date()
    ) {
        func add(_ role: Role, _ text: String, symbol: String? = nil, tone: Tone = .secondary, bold: Bool = false) {
            parts.append(Part(role: role, text: text, symbol: symbol, tone: tone, isBold: bold))
        }

        if let deletedAt = note.deletedAt {
            add(.trashCountdown, Self.daysLeft(deletedAt, now: now), tone: .danger)
        } else {
            // "30 Oct 10:52": day and time without the "at" in between. A to-do that names its bowls lets its due day
            // speak for it; the date makes room for the names. In the agenda the day column stands in for it.
            if (bucketNames.isEmpty || !note.isTodo) && agenda == nil {
                add(.date, note.updatedAt.formatted(.dateTime.day().month(.abbreviated)) + " " + note.updatedAt.formatted(.dateTime.hour().minute()))
            }
            if showsInboxAge, note.isInInbox, let waiting = Inbox.waitingLabel(since: note.createdAt, now: now) {
                add(.inboxAge, waiting, symbol: "hourglass")
            }
        }
        if note.isTodo {
            parts += Self.dueParts(note, showsDay: agenda?.showsDueDay ?? true, style: style)
            let progress = note.todoProgress
            if progress.total > 0 {
                parts.append(Part(role: .progress, text: progress.label, symbol: "checkmark.circle", tone: progress.isComplete ? .task : .secondary, progress: progress))
            }
        }
        if !bucketNames.isEmpty {
            add(.bowls, bucketNames.joined(separator: ", "), symbol: "folder", tone: .bowl)
        }
        if let domain = note.domain {
            add(.domain, domain, symbol: style.marksSite ? "link" : nil)
        }
        if note.isRecording, note.duration > 0 {
            add(.duration, note.duration.durationText)
            if note.speakers.count > 1 {
                if style.speakersAsWords {
                    add(.speakers, String(localized: "\(note.speakers.count) speakers"))
                } else {
                    add(.speakers, "\(note.speakers.count)", symbol: "person.2.fill")
                }
            }
        }
        if let activity {
            if style.activityInFooter {
                add(.activity, activity, symbol: "person.crop.circle.badge.exclamationmark", tone: .bowl, bold: true)
            } else {
                self.activity = activity
            }
        }

        // The state keeps its width; a summary with to-dos waiting to be taken on says so instead of "Summarized".
        if let stage {
            badge = Badge(kind: .processing, text: stage)
        } else if note.status == .failed {
            badge = Badge(kind: .failed, text: String(localized: "Failed", comment: "State of an entry: its transcription or page failed"), symbol: Badge.Symbol.failed)
        } else if [.recorded, .transcribing].contains(note.status), note.isRecording {
            badge = audioIsLocal
                ? Badge(kind: .waiting, text: String(localized: "Waiting for transcription"), symbol: Badge.Symbol.waitingHere)
                : Badge(kind: .waiting, text: String(localized: "Processing on another device"), symbol: Badge.Symbol.waitingElsewhere)
        } else if suggestedTodos > 0 {
            badge = Badge(kind: .suggestedTodos, text: String(localized: "\(suggestedTodos) suggested to-dos"),
                          symbol: Badge.Symbol.suggestedTodos, count: suggestedTodos)
        } else if note.summary != nil {
            badge = Badge(kind: .summarized, text: String(localized: "Summarized"), symbol: Badge.Symbol.summarized)
        }
    }

    /// The footer of `note`'s row with what the app knows now: its shared bowl's activity, where its recording is,
    /// the to-dos its summary suggests.
    static func current(
        _ note: Note,
        bucketNames: [String] = [],
        showsInboxAge: Bool = false,
        agenda: Agenda? = nil,
        stage: String? = nil,
        style: Style
    ) -> EntryRowModel {
        EntryRowModel(
            note,
            bucketNames: bucketNames,
            showsInboxAge: showsInboxAge,
            agenda: agenda,
            stage: stage,
            // Read only with a summary: without one there is nothing to suggest.
            suggestedTodos: note.summary == nil ? 0 : note.pendingTodoSuggestions(made: []).count,
            activity: BowlSharing.shared.activityLine(for: note),
            // Only asked where the badge says it.
            audioIsLocal: [.recorded, .transcribing].contains(note.status) && note.isRecording && AudioStore.isLocal(note.audioFileName),
            style: style
        )
    }

    /// "Deleted tomorrow", "12 days left".
    static func daysLeft(_ deletedAt: Date, now: Date = Date()) -> String {
        let passed = Calendar.current.dateComponents([.day], from: deletedAt, to: now).day ?? 0
        let left = max(0, NoteStore.trashDays - passed)
        return left <= 1 ? String(localized: "Deleted tomorrow") : String(localized: "\(left) days left")
    }

    /// The parts of a to-do's due day: the day ("Today", "Fri", "12 Dec"), red when late, green today, quiet otherwise,
    /// a done to-do never marked; the repeat symbol (`Style.marksRepeat`); a bell with the reminder's time while it is
    /// due today. `showsDay` false: the agenda's blocks of a day, whose column says it (repeat and bell stay). None
    /// without a due day.
    static func dueParts(_ note: Note, showsDay: Bool, style: Style) -> [Part] {
        guard let due = note.todoDue else { return [] }
        let status = note.isDone ? nil : Todos.dueStatus(due)
        let tone: Tone = status == .overdue ? .danger : status == .today ? .task : .secondary
        let bold = status == .overdue || status == .today
        var parts: [Part] = []
        if showsDay {
            parts.append(Part(role: .dueDay, text: Todos.dueLabel(due), symbol: status == .overdue ? "calendar.badge.exclamationmark" : "calendar", tone: tone, isBold: bold))
        }
        if style.marksRepeat, note.todoRepeat != nil {
            parts.append(Part(role: .repeats, text: "", symbol: "repeat", tone: tone, isBold: bold))
        }
        if note.todoReminder != nil {
            parts.append(Part(role: .reminder, text: TodoReminders.rowTime(note) ?? "", symbol: "bell", tone: tone, isBold: style.boldsReminder && bold))
        }
        return parts
    }

    /// The one detail at the end of an entry's row under its appointment (`LinkedEntryLayout`; owner, 2026-11-30: chose
    /// proposal A): a to-do's due day ("Fri"), green and bold while open, red once late, grey once done, none without a
    /// due day; any other entry the time it was made ("07:50"), or its day ("27 Nov") when that was before `now`'s day.
    static func linkedDetail(_ note: Note, now: Date = TodayClock.now, calendar: Calendar = .current) -> Part? {
        if note.isTodo {
            guard let due = note.todoDue else { return nil }
            let tone: Tone = note.isDone ? .secondary : Todos.dueStatus(due, now: now, calendar: calendar) == .overdue ? .danger : .task
            return Part(role: .dueDay, text: Todos.dueLabel(due, now: now, calendar: calendar), tone: tone, isBold: !note.isDone)
        }
        let made = note.createdAt
        let text = calendar.isDate(made, inSameDayAs: now)
            ? made.formatted(.dateTime.hour().minute())
            : made.formatted(.dateTime.day().month(.abbreviated))
        return Part(role: .date, text: text)
    }

    /// What VoiceOver says for an entry's row under its appointment (`NoteRow.Form.underAppointment`), one element for
    /// its symbol, title and detail: its kind once, "Pinned", the priority and the title, then the state of its
    /// processing (`badge`) or else its detail (`linkedDetail`: the due day spoken in full, or the time it was made).
    /// Before, the kind's label was given to the symbol and so also to the pin drawn on it: "Note, Note, …" (found by
    /// the full test run on 7c39e3d, 2026-12-01).
    static func linkedAccessibilityLabel(_ note: Note, badge: Badge?, now: Date = TodayClock.now, calendar: Calendar = .current) -> String {
        var parts = [note.kindName]
        if note.isPinned { parts.append(String(localized: "Pinned")) }
        parts.append(note.todoPriority.map { "\($0.accessibilityLabel), \(note.displayTitle)" } ?? note.displayTitle)
        if let badge {
            parts.append(badge.text)
        } else if let detail = linkedDetail(note, now: now, calendar: calendar) {
            parts.append(detail.role == .dueDay ? dueAccessibility(note) : detail.text)
        }
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// "Overdue, due Fri, repeats Daily, reminder at 9:00 AM" / "Due Today", for VoiceOver; empty without a due day.
    static func dueAccessibility(_ note: Note) -> String {
        guard let due = note.todoDue else { return "" }
        let label = Todos.dueLabel(due)
        var parts = [note.isOverdue ? String(localized: "Overdue, due \(label)") : String(localized: "Due \(label)")]
        if let rule = note.todoRepeat { parts.append(String(localized: "repeats \(rule.title)", comment: "After a comma, spoken: Due Today, repeats Daily")) }
        if let reminder = note.todoReminder { parts.append(String(localized: "reminder at \(reminder.timeText())", comment: "After a comma, spoken: Due Today, reminder at 9:00 AM")) }
        return parts.joined(separator: ", ")
    }
}
