import SwiftUI
import UIKit

/// Where one is on the phone, as far as the round button right of the tab bar cares (`TabBarAction.for`): the place in
/// front, an open note that takes dictation, choosing several.
struct TabBarSituation: Equatable {
    /// The page in front (`TabBarPlace.of`).
    var place: TabBarPlace = .page
    /// An entry's page in front with its Note tab, which takes dictation (`NoteDetailView`: editable, no job running):
    /// its dictation's phase; nil without such a page.
    var note: InlineDictation.Phase?
    /// Choosing several (Inbox, To-dos, a bowl: `NoteSelectionBar`).
    var isSelecting = false

    /// A page with nothing of its own for the button.
    static let page = TabBarSituation()

    static func editingNote(_ phase: InlineDictation.Phase) -> TabBarSituation {
        TabBarSituation(note: phase)
    }
}

/// The page in front, as far as the round button cares (owner, 2026-11-28).
enum TabBarPlace: Equatable {
    /// Any other page: the Inbox, a bowl ("+" adds into it), Bowls, Search, Settings, an entry that takes no
    /// dictation, …
    case page
    /// The To-dos page: "+" makes a to-do.
    case todos
    /// Today, showing today, with an appointment running or about to begin (`TabBarMeeting.pick`).
    case meeting(CalendarAppointment)
    /// The chat page with a conversation open or All Chats: a new chat can begin.
    case chat
    /// The Search page itself (not Settings or a page pushed on its stack): the button goes to the chat (owner,
    /// 2026-11-28: "Nutze den "+" auf Search um zu Chat zu Wechseln").
    case search

    /// `page` the page in front of the tab's stack; `entryInFront` an entry's page lies over it (its own offer to
    /// record is the note's, `TabBarSituation.note`); `showsToday` Today is not paged to another day; `meeting` the
    /// appointment for Record Meeting (`TabBarMeeting.pick`); `chatHasConversation` a chat is open or All Chats shows
    /// (at a new chat's start New Chat would change nothing).
    static func of(
        page: ListPage, entryInFront: Bool, showsToday: Bool, meeting: CalendarAppointment?, chatHasConversation: Bool
    ) -> TabBarPlace {
        guard !entryInFront else { return .page }
        switch page {
        case .todos: return .todos
        case .today:
            if showsToday, let meeting { return .meeting(meeting) }
            return .page
        case .chat: return chatHasConversation ? .chat : .page
        case .search: return .search
        default: return .page
        }
    }
}

/// Which appointment Today's round button records (owner, 2026-11-28): one that is running, else one that begins
/// within `lead`; of several running the one that began last, of several about to begin the first. All-day and
/// declined appointments do not count. Neither Today's rows nor Record Meeting have a time before the start of their
/// own (they offer Record Meeting until the end), so the lead is the owner's ten minutes. The calendar is only read.
enum TabBarMeeting {
    static let lead: TimeInterval = 10 * 60

    static func pick(_ appointments: [CalendarAppointment], now: Date) -> CalendarAppointment? {
        let timed = appointments.filter { !$0.isAllDay && !$0.isDeclined && $0.end > now }
        if let running = timed.filter({ $0.start <= now }).max(by: { ($0.start, $0.id) < ($1.start, $1.id) }) {
            return running
        }
        return timed
            .filter { $0.start.addingTimeInterval(-lead) <= now }
            .min { ($0.start, $0.id) < ($1.start, $1.id) }
    }

    /// The next moment `pick` can change: an appointment's lead begins, it starts or it ends; nil when none is left.
    static func nextChange(_ appointments: [CalendarAppointment], now: Date) -> Date? {
        appointments
            .filter { !$0.isAllDay && !$0.isDeclined }
            .flatMap { [$0.start.addingTimeInterval(-lead), $0.start, $0.end] }
            .filter { $0 > now }
            .min()
    }
}

/// What the round button right of the phone's tab bar does (owner, 2026-11-28: "+" does different things in different
/// places of the app). Decided here alone, from the situation of the page in front; another place is one more line in
/// `for(_:)`. Precedence: choosing several, then a note's dictation (stop while it runs, then record), then the place.
/// iPad of regular width and the Mac have no tab bar.
enum TabBarAction: Equatable {
    /// "+": the Add sheet (into the open bowl, else the Inbox), a long press makes a note at once.
    case add
    /// To-dos: a new to-do at once (as the Add sheet's To-do), into the Inbox.
    case newTodo
    /// Today: Record Meeting for the appointment running or about to begin (as its row's Record Meeting).
    case recordMeeting(CalendarAppointment)
    /// The chat page: a new conversation (as the bar's New Chat).
    case newChat
    /// Search: to the chat page (as the Chat pill in Search's bar); nothing is sent, the search text stays in Search.
    case openChat
    /// The open note's dictation (the editor bar's mic): starts it.
    case record
    /// Its dictation runs: stops it (as the floating stop button did before).
    case stopRecording
    /// Its dictation stopped and the final text is being made: nothing to tap.
    case polishing
    /// Choosing several: the selection bar takes the whole tab bar's place, so nothing jumps.
    case hidden

    static func `for`(_ situation: TabBarSituation) -> TabBarAction {
        if situation.isSelecting { return .hidden }
        switch situation.note {
        case .idle?: return .record
        case .recording?: return .stopRecording
        case .polishing?: return .polishing
        case nil: break
        }
        switch situation.place {
        case .page: return .add
        case .todos: return .newTodo
        case .meeting(let appointment): return .recordMeeting(appointment)
        case .chat: return .newChat
        case .search: return .openChat
        }
    }

    /// A check mark with a plus where the system has it (iOS 26), else the Add sheet's To-do symbol.
    static let todoSymbol = UIImage(systemName: "checkmark.circle.badge.plus") != nil ? "checkmark.circle.badge.plus" : "checklist"

    /// The symbol: "+", a to-do with a plus, the app's record symbol (`mic.fill`, as the Meeting tile and the dictation
    /// button), compose (as the bar's New Chat), the chat's (`Places.chatSymbol`, as Search's Chat pill), stop.
    var symbol: String {
        switch self {
        case .add, .hidden: "plus"
        case .newTodo: Self.todoSymbol
        case .record, .polishing, .recordMeeting: "mic.fill"
        case .newChat: "square.and.pencil"
        case .openChat: Places.chatSymbol
        case .stopRecording: "stop.fill"
        }
    }

    var label: String {
        switch self {
        case .add, .hidden: String(localized: "Add")
        case .newTodo: String(localized: "New To-do")
        case .recordMeeting: String(localized: "Record Meeting")
        case .newChat: String(localized: "New Chat")
        case .openChat: String(localized: "Chat")
        case .record: String(localized: "Record")
        case .stopRecording: String(localized: "Stop Recording")
        case .polishing: String(localized: "Polishing")
        }
    }

    var hint: String {
        switch self {
        case .add, .hidden: String(localized: "Adds a note, to-do, meeting, link or file")
        case .newTodo: String(localized: "Adds a to-do to the Inbox")
        case .recordMeeting(let appointment): String(localized: "Records \(appointment.title)")
        case .newChat: String(localized: "Starts a new conversation")
        case .openChat: String(localized: "Opens the chat")
        case .record: String(localized: "Dictates into this note")
        case .stopRecording: String(localized: "Stops and puts the text into the note")
        case .polishing: ""
        }
    }

    /// `PlaceAdd` stays the identifier of "+" (the UI tests); the note's record button is `PlaceRecord` in every phase.
    var identifier: String {
        switch self {
        case .add, .hidden: "PlaceAdd"
        case .newTodo: "PlaceNewTodo"
        case .recordMeeting: "PlaceRecordMeeting"
        case .newChat: "PlaceNewChat"
        // `PlaceChat` is the Chat pill in Search's bar, which stays.
        case .openChat: "PlaceOpenChat"
        case .record, .stopRecording, .polishing: "PlaceRecord"
        }
    }

    /// Red while recording, as the dictation's stop button; else the bar's sky.
    var isRecording: Bool { self == .stopRecording }

    /// The circle's color when not recording (owner, 2026-11-28): New To-do in the to-dos' green (`brandTask`, as the
    /// boxes, the To-dos row and the Add sheet's To-do), every other action in the bar's sky. Both take the navy symbol
    /// (`brandOnFill`).
    var tint: Color { self == .newTodo ? .brandTask : .brandSky }

    var isEnabled: Bool { self != .polishing && self != .hidden }

    /// Whether the tab bar shows at all: not while choosing several.
    var showsBar: Bool { self != .hidden }

    /// Only "+" makes a note on a long press (also in a bowl, into it); New To-do has none.
    var hasLongPress: Bool { self == .add }
}

/// The open note's offer to record from the tab bar's button: `NoteDetailView` puts its dictation here while its page is
/// in front and takes dictation, and takes it back when it leaves (another page pushed over it, back, another tab).
/// Offers are kept by the page that made them (not the note: a page of the same note can come and go while it is
/// pushed); the latest one still there is the one in front.
@MainActor
@Observable
final class TabBarRecordSlot {
    private struct Offer {
        let page: UUID
        let dictation: InlineDictation
        let toggle: () -> Void
    }

    private var offers: [Offer] = []

    /// `page` stands for one note page (its own id, made once per page).
    func offer(_ page: UUID, dictation: InlineDictation, toggle: @escaping () -> Void) {
        let offer = Offer(page: page, dictation: dictation, toggle: toggle)
        if let index = offers.firstIndex(where: { $0.page == page }) {
            offers[index] = offer
        } else {
            offers.append(offer)
        }
    }

    /// Only that page's offer goes; one made by a page coming in stays.
    func withdraw(_ page: UUID) {
        offers.removeAll { $0.page == page }
    }

    /// The dictation of the note in front (observed: its phase and levels).
    var dictation: InlineDictation? { offers.last?.dictation }

    /// The note in front with its dictation's phase (`TabBarSituation.note`), else a page.
    var situation: TabBarSituation {
        guard let dictation else { return .page }
        return .editingNote(dictation.phase)
    }

    /// The loudest channel now, 0…1, for the pulse behind the stop button.
    var level: CGFloat { CGFloat(dictation?.recorder.levels.max() ?? 0) }

    func perform() { offers.last?.toggle() }
}

extension EnvironmentValues {
    /// The phone's tab bar (and an iPad window of compact width): where an open note offers its dictation to the round
    /// button. Nil elsewhere (iPad of regular width).
    @Entry var tabBarRecordSlot: TabBarRecordSlot?
}
