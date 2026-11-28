import SwiftUI

/// Where one is on the phone, as far as the round button right of the tab bar cares (`TabBarAction.for`).
enum TabBarSituation: Equatable {
    /// A page of a tab: its list, a bowl, Settings, the chat page, …
    case page
    /// An entry's page in front with its Note tab, which takes dictation (`NoteDetailView`: editable, no job running);
    /// `phase` is its dictation's.
    case editingNote(InlineDictation.Phase)
}

/// What the round button right of the phone's tab bar does (owner, 2026-11-28: "+" does different things in different
/// places of the app; while editing a note it is the record button). Decided here alone, from the situation of the page
/// in front; another place is one more line in `for(_:)`. iPad of regular width and the Mac have no tab bar.
enum TabBarAction: Equatable {
    /// "+": the Add sheet, a long press makes a note at once.
    case add
    /// The open note's dictation (the editor bar's mic): starts it.
    case record
    /// Its dictation runs: stops it (as the floating stop button did before).
    case stopRecording
    /// Its dictation stopped and the final text is being made: nothing to tap.
    case polishing

    static func `for`(_ situation: TabBarSituation) -> TabBarAction {
        switch situation {
        case .page: .add
        case .editingNote(.idle): .record
        case .editingNote(.recording): .stopRecording
        case .editingNote(.polishing): .polishing
        }
    }

    /// The symbol: "+", the app's record symbol (`mic.fill`, as the Meeting tile and the dictation button), stop.
    var symbol: String {
        switch self {
        case .add: "plus"
        case .record, .polishing: "mic.fill"
        case .stopRecording: "stop.fill"
        }
    }

    var label: String {
        switch self {
        case .add: String(localized: "Add")
        case .record: String(localized: "Record")
        case .stopRecording: String(localized: "Stop Recording")
        case .polishing: String(localized: "Polishing")
        }
    }

    var hint: String {
        switch self {
        case .add: String(localized: "Adds a note, to-do, meeting, link or file")
        case .record: String(localized: "Dictates into this note")
        case .stopRecording: String(localized: "Stops and puts the text into the note")
        case .polishing: ""
        }
    }

    /// `PlaceAdd` stays the identifier of "+" (the UI tests); the record button is `PlaceRecord` in every phase.
    var identifier: String { self == .add ? "PlaceAdd" : "PlaceRecord" }

    /// Red while recording, as the dictation's stop button; else the bar's sky.
    var isRecording: Bool { self == .stopRecording }

    var isEnabled: Bool { self != .polishing }

    /// Only "+" makes a note on a long press.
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
