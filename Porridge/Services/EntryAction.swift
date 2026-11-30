import Foundation
import SwiftData

/// The actions on entries in a list that the iPhone's rows (swipes, long press, VoiceOver; `NoteListRow`) and the
/// Mac's context menu (`NoteOperations.addItems`) both offer: their titles and symbols, when they apply, and, where
/// both do the same, what they do. Which of them each interface lists, and in which order, stays its own (the Mac
/// has Copy, Suggest To-dos, Save as Template and Document Kind; the iPhone Share and its swipes); so do the actions
/// whose doing differs (Mark as Done leaves a list with the undo toast on the iPhone; Recover and Delete also change
/// the Mac's selection).
@MainActor
enum EntryAction: Equatable {
    /// Ticks or unticks a to-do; `isDone`: it is done now.
    case markDone(isDone: Bool)
    /// `isPinned`: it is pinned now.
    case pin(isPinned: Bool)
    case recover
    /// Turns a note into a to-do or back; `isTodo`: it is a to-do now.
    case convert(isTodo: Bool)
    /// Into the suggested bowl ("✦ Bowl").
    case fileIntoSuggestion(bowl: String)
    case dropSuggestion
    case delete

    /// How the title names the suggested bowl: the iPhone plainly, the Mac in quotes (decision open).
    enum Quoting {
        case plain, quoted
    }

    func title(quoting: Quoting = .plain) -> String {
        switch self {
        case .markDone(let isDone): isDone ? String(localized: "Mark as Not Done") : String(localized: "Mark as Done")
        case .pin(let isPinned): isPinned ? String(localized: "Unpin") : String(localized: "Pin")
        case .recover: String(localized: "Recover")
        case .convert(let isTodo): isTodo ? String(localized: "Convert to Note") : String(localized: "Convert to To-do")
        case .fileIntoSuggestion(let bowl):
            quoting == .quoted ? String(localized: "File into “\(bowl)”") : String(localized: "File into \(bowl)")
        case .dropSuggestion: String(localized: "Drop Suggestion")
        case .delete: String(localized: "Delete")
        }
    }

    var symbol: String {
        switch self {
        case .markDone(let isDone): isDone ? "square" : "checkmark.square"
        case .pin(let isPinned): isPinned ? "pin.slash" : "pin"
        case .recover: "arrow.uturn.backward"
        case .convert(let isTodo): isTodo ? "text.alignleft" : "checklist"
        case .fileIntoSuggestion: "sparkles"
        case .dropSuggestion: "xmark"
        case .delete: "trash"
        }
    }

    // MARK: When they apply

    /// Filing from a row or its menu: an entry of the Inbox that can be changed.
    static func canFile(_ note: Note) -> Bool {
        note.isInInbox && !note.isDeleted && !BowlSharing.shared.isReadOnly(note)
    }

    /// An open to-do that may change: it can be moved to a day (dragged, Move to Day…).
    static func movesToADay(_ note: Note, readOnly: Bool) -> Bool {
        note.isTodo && !note.isDone && !note.isDeleted && !readOnly
    }

    /// Convert to To-do / Note: any note but a saved one and a meeting.
    static func canConvert(_ note: Note) -> Bool { note.canBeTodo }

    // MARK: What they do, where both interfaces do the same

    /// Pins or unpins the entries (`pin`).
    static func setPinned(_ pinned: Bool, _ notes: [Note], in context: ModelContext) {
        NoteStore.setPinned(pinned, notes, in: context)
    }

    /// Turns the note into a to-do or back (`convert`).
    static func convert(_ note: Note, in context: ModelContext) {
        Todos.setTodo(!note.isTodo, note, in: context)
    }

    /// Files the entries into the suggested bowl, with the one undo toast (`fileIntoSuggestion`).
    static func file(_ notes: [Note], into bowl: NoteFolder, in context: ModelContext) {
        Undoable.move(notes, toBowl: Projects.key(bowl), named: bowl.name, in: context)
    }

    /// Drops the bowl suggested for the entry (`dropSuggestion`).
    static func dropSuggestion(_ note: Note, in context: ModelContext) {
        Inbox.dismissSuggestions(note, in: context)
    }
}
