import SwiftUI

/// What the menu bar and the keyboard shortcuts of an iPad (and a hardware keyboard on a phone) reach in the window in
/// front: the existing actions of `NotesView`, handed over as a focused scene value. Modeled on the Mac's menus.
struct PlaceCommandActions {
    var newNote: () -> Void
    var newTodo: () -> Void
    var recordMeeting: () -> Void
    var search: () -> Void
    var showPlace: (Place) -> Void
    /// ⌘6: the chat, Search in its conversation state (owner, 2026-12-01: Chat and Search one page).
    var showChat: () -> Void
    var weeklyReview: () -> Void
    var settings: () -> Void
    /// Moves the open entry to Recently Deleted; nil while none is open (or it is there already).
    var deleteEntry: (() -> Void)?
    /// iPad of regular width: shows or hides the split view's sidebar through its column visibility, the one state the
    /// sidebar button and the edge swipe change too; nil where there is no sidebar (tabs).
    var toggleSidebar: (() -> Void)?
    /// Whether the sidebar shows (the menu says Hide Sidebar then).
    var sidebarShown = false
}

/// Find in Note of the open entry (`NoteDetailView`), for Entry › Find in Note ⌥⌘F.
struct NoteFindAction: Equatable {
    /// The entry it finds in: the same entry is the same value (the menu is not built again on each update).
    var id: UUID
    var run: () -> Void

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}

extension FocusedValues {
    @Entry var placeCommands: PlaceCommandActions?
    @Entry var noteFind: NoteFindAction?
}

/// The menus of the iPad's menu bar: File (New Note ⌘N, New To-do ⇧⌘N, Record Meeting ⌘R), the app's Settings… ⌘,,
/// View (Show/Hide Sidebar ⌃⌘S, through the split view's column visibility, the five places Today ⌘1, Inbox ⌘2,
/// To-dos ⌘3, Bowls ⌘4, Search ⌘5, then Chat ⌘6 (Search with the conversation: no place of its own since 2026-12-01),
/// Search or Ask… ⌘F, Weekly Review) and Entry (Find in Note ⌥⌘F, the open note's find bar; Delete, without
/// a shortcut: ⌘⌫ belongs to the text being typed, it deletes to the line's start in a title, a text or the search field;
/// a menu shortcut took that key from the text field and could cost an entry).
struct PlaceCommands: Commands {
    @FocusedValue(\.placeCommands) private var actions
    @FocusedValue(\.noteFind) private var noteFind

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Note") { actions?.newNote() }
                .keyboardShortcut("n")
                .disabled(actions == nil)
            Button("New To-do") { actions?.newTodo() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(actions == nil)
            Button("Record Meeting") { actions?.recordMeeting() }
                .keyboardShortcut("r")
                .disabled(actions == nil)
        }
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { actions?.settings() }
                .keyboardShortcut(",")
                .disabled(actions == nil)
        }
        // Not `SidebarCommands`: the system's toggle went past the split view's column visibility, so after the
        // sidebar had stepped aside for a chosen place the first ⌃⌘S did nothing.
        CommandGroup(replacing: .sidebar) {
            Button(actions?.sidebarShown == true ? "Hide Sidebar" : "Show Sidebar") { actions?.toggleSidebar?() }
                .keyboardShortcut("s", modifiers: [.command, .control])
                .disabled(actions?.toggleSidebar == nil)
        }
        CommandGroup(before: .sidebar) {
            ForEach(Array(Place.allCases.enumerated()), id: \.element) { index, shown in
                Button(shown.tabTitle) { actions?.showPlace(shown) }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
            }
            Button("Chat") { actions?.showChat() }
                .keyboardShortcut("6")
                .disabled(actions == nil)
            Divider()
            Button("Search or Ask…") { actions?.search() }
                .keyboardShortcut("f")
            Button("Weekly Review") { actions?.weeklyReview() }
            Divider()
        }
        CommandMenu("Entry") {
            // ⌥⌘F: ⌘F is Search or Ask; the note's text view leaves the system's Find and Find and Replace to this.
            Button("Find in Note") { noteFind?.run() }
                .keyboardShortcut("f", modifiers: [.command, .option])
                .disabled(noteFind == nil)
            Button("Delete") { actions?.deleteEntry?() }
                .disabled(actions?.deleteEntry == nil)
        }
    }
}
