import SwiftUI

/// Where one is on the phone, as far as the round button right of the tab bar cares (`TabBarAction.for`): the place in
/// front, an open note that takes dictation, choosing several.
struct TabBarSituation: Equatable {
    /// The page in front (`TabBarPlace`).
    var place: TabBarPlace = .page
    /// An entry's page in front with its Note tab, which takes dictation (`NoteDetailView`: editable, no job running):
    /// its dictation's phase; nil without such a page.
    var note: InlineDictation.Phase?
    /// Choosing several (Inbox, a bowl: `NoteSelectionBar`).
    var isSelecting = false

    /// A page with nothing of its own for the button.
    static let page = TabBarSituation()

    static func editingNote(_ phase: InlineDictation.Phase) -> TabBarSituation {
        TabBarSituation(note: phase)
    }
}

/// The page in front, as far as the round button cares (owner, 2026-11-28). Every page has "+", Today too (owner,
/// 2026-12-04: "Auf today, den "+" button wieder auf + setzen und nicht record"; from 2026-11-28 Today's button was
/// Record Meeting while an appointment ran or was about to begin). Recording a meeting stays where it is offered
/// otherwise: the appointment's row (its mic, menu and page), the Add sheet's Meeting, the meeting alerts, the
/// shortcuts. Another place is one more case here and one more line in `TabBarAction.for`.
enum TabBarPlace: Equatable {
    /// Any page: Today, the Inbox, a bowl ("+" adds into it), Bowls, Recipes, Search (owner, 2026-12-01: "Auf Search
    /// dann auch wieder "+" Button zeigen"; before, Chat), Settings, an entry that takes no dictation, …
    case page
}

/// What the round button right of the phone's tab bar does (owner, 2026-11-28: "+" does different things in different
/// places of the app). Decided here alone, from the situation of the page in front; another place is one more line in
/// `for(_:)`. Precedence: choosing several, then a note's dictation (stop while it runs, then record), then the place.
/// iPad of regular width and the Mac have no tab bar.
enum TabBarAction: Equatable {
    /// "+": the Add sheet (into the open bowl, else the Inbox), a long press makes a note at once.
    case add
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
        }
    }

    /// The symbol: "+", the app's record symbol (`mic.fill`, as the Meeting tile and the dictation button), stop.
    var symbol: String {
        switch self {
        case .add, .hidden: "plus"
        case .record, .polishing: "mic.fill"
        case .stopRecording: "stop.fill"
        }
    }

    var label: String {
        switch self {
        case .add, .hidden: String(localized: "Add")
        case .record: String(localized: "Record", comment: "Verb: start a recording")
        case .stopRecording: String(localized: "Stop Recording")
        case .polishing: String(localized: "Polishing")
        }
    }

    var hint: String {
        switch self {
        case .add, .hidden: String(localized: "Adds a note, to-do, meeting, link or file")
        case .record: String(localized: "Dictates into this note")
        case .stopRecording: String(localized: "Stops and puts the text into the note")
        case .polishing: ""
        }
    }

    /// `PlaceAdd` stays the identifier of "+" (the UI tests); the note's record button is `PlaceRecord` in every phase.
    var identifier: String {
        switch self {
        case .add, .hidden: "PlaceAdd"
        case .record, .stopRecording, .polishing: "PlaceRecord"
        }
    }

    /// Red while recording, as the dictation's stop button; else the bar's sky.
    var isRecording: Bool { self == .stopRecording }

    var isEnabled: Bool { self != .polishing && self != .hidden }

    /// Whether the tab bar shows at all: not while choosing several.
    var showsBar: Bool { self != .hidden }

    /// Only "+" makes a note on a long press (also in a bowl, into it).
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
