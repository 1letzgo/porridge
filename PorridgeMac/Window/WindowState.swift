import Foundation
import Observation

/// What the sidebar of a window shows; the Mac form of the list pages of iOS (`ListPage`). The places Today, Inbox,
/// Recipes, Bowls and Search come first in the sidebar (⌘1–5), Archive and Recently Deleted last (⌘6, ⌘7). Search and
/// Chat are one place, the sidebar's row Search (owner, 2026-12-04: "Auch auf dem mac wollen wir chat und search in der
/// sidebar als gemeinsame view haben. entferne die suche aus der topbar"): `.search` its results, `.chat` its
/// conversation state (All Chats). Not kept across a restart (a restored window starts on Today), so no stored page can
/// name one that is gone.
enum SidebarPage: Hashable, Codable {
    /// The day's appointments with what is linked to them, and the to-dos due (`TodayCalendar`, `TodayTodos`).
    case today
    /// What is new or in no bowl.
    case inbox
    /// Every bowl like the iPhone's Bowls place, Archive and Recently Deleted (`NoteListContent`).
    case bowls
    /// Smart, a sidebar row of its own after the Inbox where To-dos was (owner, 2026-12-02: "Statt To-dos eigenen Tab
    /// zu geben, entferne diese. Stattdessen sollen die Smart Filters aus Buckets in eine eigene View 'Smart' wandern
    /// und den Platz einnehmen."): the smart filters, each a row under it in the sidebar as the bowls under Bowls, and
    /// "New Recipe". View › Smart (⌘3) and the command bar lead here.
    case smart
    /// The Search place in its conversation state (no sidebar row of its own; the row Search stays chosen): All Chats
    /// in the list column under the place's field, the open chat in the detail, the field asking in it. Reached by Open
    /// Chat on the answer card, a recent chat, All Chats, Ask About This Bowl and `porridge://chat`.
    case chat
    /// One bowl with everything in it.
    case project(UUID)
    /// A saved search (`SmartFilter`): the entries that fit it, wherever they are.
    case smartFilter(UUID)
    case archive
    case trash
    /// The Search place (⌘5, ⌘K, ⌘F outside a note's text): the field "Search or Ask" on top of the list column, the
    /// answer card and the results under it (`SearchColumnViewController`), or all results (⇧↩, `searchShowsAll`).
    case search

    /// What kind of page it is: its title, symbol and color (`PageKind`), as on the iPhone.
    var kind: PageKind {
        switch self {
        case .today: .today
        case .inbox: .inbox
        case .bowls: .bowls
        case .smart: .smart
        case .chat: .chat
        case .project: .project
        case .smartFilter: .smartFilter
        case .archive: .archive
        case .trash: .trash
        case .search: .search
        }
    }

    /// New things go into the open bowl; in the archive and the trash nothing is created.
    var allowsCreating: Bool { self != .archive && self != .trash }

    /// The Search place: its results or its conversation state; both show the place's field.
    var isSearchPlace: Bool { self == .search || self == .chat }

    var projectID: UUID? {
        if case .project(let id) = self { id } else { nil }
    }

    var smartFilterID: UUID? {
        if case .smartFilter(let id) = self { id } else { nil }
    }
}

/// The state of one main window: the page of the sidebar, the open note, the search. Every window and tab has
/// its own; the views follow it through Observation.
@MainActor
@Observable
final class WindowState {
    var page: SidebarPage = .today {
        didSet {
            guard page != oldValue else { return }
            openAppointment = nil
            // The search text stays through the Search place (results and chats alike) and goes when it is left.
            if oldValue.isSearchPlace, !page.isSearchPlace {
                clearSearch()
                searchShowsAll = false
            }
            kindFilter = nil
            if page != .inbox { isTriaging = false }
            // Today opens on today.
            todayDay = nil
            // What others added or changed in a shared bowl is seen as far as the bowl goes, on the way in and out.
            BowlSharing.shared.markVisited(oldValue.projectID)
            BowlSharing.shared.markVisited(page.projectID)
        }
    }
    /// The notes selected in the list; the detail shows one when it is exactly one.
    var selection: [UUID] = [] {
        didSet {
            // An entry chosen takes the detail column from an open appointment.
            if !selection.isEmpty { openAppointment = nil }
        }
    }
    /// The appointment open in the detail column (a click on its row in Today or a bowl), while no entry is
    /// (`AppointmentDetailViewController`).
    var openAppointment: CalendarAppointment?
    /// A new note that is not saved yet; it is stored when it gets its first content.
    var draft: Note?
    /// A new note should start dictating once it shows (Settings: "Record new notes").
    var draftStartsRecording = false

    var searchText = ""
    /// The Search place shows all results (⇧↩, "Show All Results", a `porridge://search` link): the list of the
    /// entries with the kinds, the tags and Save as Recipe instead of the results with the commands.
    var searchShowsAll = false
    /// Tags picked for the search; a note must have all of them.
    var searchTags: [String] = []
    /// Narrows a bowl's list or the search to one kind.
    var kindFilter: KindFilter?

    /// The day Today shows; nil is today. Not kept: a window starts on today, and goes back to it when the day turns.
    var todayDay: Date?
    /// The day Today shows, today as its start.
    var todayShownDay: Date { todayDay ?? TodayCalendar.shared.today }

    /// Counts the presses on Today (its row of the sidebar, View › Today ⌘1, Go to Today): each takes the week strip
    /// back to today's week and the list to its top (`returnToToday`).
    private(set) var todayReturns = 0

    /// A press on Today (owner, 2026-11-30: "Druck auf Today soll auch die Anzeige des Datums zurück springen lassen"):
    /// Today in front, on today, its strip on today's week (also when only the strip was swiped away), its list at the
    /// top. Only on this action: a rebuilt list or a new day do not run it.
    func returnToToday() {
        page = .today
        todayDay = nil
        todayReturns += 1
    }

    /// Pages Today a day on or back (`TodayDay.step`); today is kept as nil.
    func stepToday(by days: Int) {
        let next = TodayDay.step(todayShownDay, by: days)
        todayDay = TodayDay.isToday(next) ? nil : next
    }

    /// The Inbox in triage: J/K go through it, F files the entry (into its suggested bowl, else the bowl menu), D ticks
    /// a to-do, ⌫ deletes it.
    var isTriaging = false

    /// What the Inbox rail shows (woday stage 6, the inspector's third mode): its scope and its Filter. Kept with the
    /// window's state (`RestoredState`), never in the model.
    var railScope: RailScope = .inbox
    var railKind: SmartFilterKind?
    /// The entries last chosen in the rail. While they are the selection, the list's rows do not light up (and the
    /// rail's do not once the list or anything else chose): the table clicked last wins.
    var railSelection: [UUID]?

    /// Which chat shows; nil is a new one that is not kept until its first question.
    var chatID: UUID?
    /// What a new chat is about (`Projects.key`); nil is all bowls. Search or Ask's ⌘↩ asks about it.
    var chatScope: String?
    /// The chat on Search or Ask's answer card (owner, 2026-12-01, design A: the answer above the results); nil: none.
    var answerID: UUID?
    /// Follow-up on the card (or in the Chat place): the next ⌘↩ asks in that chat.
    var answerFollowsUp = false
    /// "N Sources" on the card: the entries of the results are exactly the answer's sources.
    var answerSourcesOnly = false

    /// The note open in the detail, a new one not saved yet included.
    var openNoteID: UUID? { selection.count == 1 ? selection.first : nil }

    var hasSearch: Bool {
        !searchText.trimmingCharacters(in: .whitespaces).isEmpty || !searchTags.isEmpty || kindFilter != nil
    }

    func clearSearch() {
        searchText = ""
        searchTags = []
    }

    /// The bowl new things go into: the one that is open (not one shared with me to view only: then the inbox).
    var projectForNew: String? {
        guard let id = page.projectID, !BowlSharing.shared.isReadOnly(id) else { return nil }
        return id.uuidString
    }

    func open(_ id: UUID) {
        selection = [id]
    }

    /// Shows a note where it lives (its bowl, the inbox or the trash) and opens it; for notes reached
    /// from elsewhere, like the sources of a chat answer.
    func reveal(_ note: Note) {
        if note.isDeleted {
            page = .trash
        } else if let bucket = note.projectIDs.compactMap(UUID.init(uuidString:)).first {
            page = .project(bucket)
        } else {
            page = .inbox
        }
        selection = [note.id]
    }

    /// Opening the chat from a bowl or the inbox: the last chat about it is taken up again, otherwise a new one starts.
    func openChat(threads: [ChatThread]) {
        openChat(about: projectForNew, threads: threads)
    }

    /// The chat about a bowl (`Projects.key`; nil: all bowls): the last one about it, else a new one (AI › Ask About
    /// This Bowl).
    func openChat(about project: String?, threads: [ChatThread]) {
        chatScope = project
        chatID = threads.first { $0.projectID == project }?.id
        page = .chat
    }
}
