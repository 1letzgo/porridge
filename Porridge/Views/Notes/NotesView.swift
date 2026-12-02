import SwiftData
import SwiftUI
import UserNotifications

/// The app's root on iPhone and iPad: the places Today · Inbox · To-dos · Bowls · Search · Chat (`Place`). On a phone
/// (and an iPad window of compact width) four tabs, Today · Bowls · To-dos · Search, with a stack each (an entry opens on top of it), one page per tab;
/// Chat is a page pushed onto Search's stack ("Ask Porridge: …", Go To All Chats, Ask About This Bowl, links), the
/// Inbox one pushed onto Bowls' stack from its row on top of Bowls (owner, 2026-11-30). On an
/// iPad of regular width a split view: the sidebar lists the six places
/// (`PadSidebar`); right of it the place's own stack with
/// the same pages as on the phone (bowls and smart filters open from the Bowls page there), and, where the width
/// allows and the page lists entries, the open entry in a column beside the list (else it is pushed onto the stack, as
/// on a phone). Holds what every place shares: the Add sheet and what it starts, quick actions, links and the dialogs about
/// bowls and smart filters.
struct NotesView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(ProcessingService.self) private var processing
    /// The entries, bowls and chats, fetched once and then when something changed (`NoteStock`; a message of the
    /// sync waits for the rest of its burst, the user's own changes are there at once). No `@Query` over the store.
    private var stock: NoteStock { NoteStock.shared! }
    private var notes: [Note] { stock.notes }
    private var projects: [NoteFolder] { stock.projects }

    @State private var selection: UUID?
    /// iPad of regular width: the appointment open in the entry column (`AppointmentPage`), while no entry is. On a
    /// phone an appointment is a page of the stack (`ListRoute.appointment`).
    @State private var padAppointment: CalendarAppointment?
    /// The place in front, the one state both layouts are drawn from: the sidebar's row on an iPad of regular width,
    /// on a phone its tab (`Place.tab`; never Chat there: the chat is a page on Search's stack, `fitChatToWidth`). So
    /// turning an iPad or resizing its window keeps it. Every launch starts on Today (owner revision 5), whatever was
    /// used last; a link, a widget, a shortcut or a notification that opened the app moves on from there. Kept while
    /// the app runs, so coming back from the background keeps the tab.
    @State private var place: Place = .today
    /// The pages on each stack: those of the list column, and on a phone the open note on top. A phone has a stack
    /// per tab, an iPad of regular width one per place (`stackKey`).
    @State private var paths: [Place: [ListRoute]] = [:]
    /// A new note that is not saved yet; it is stored when it gets its first content.
    @State private var draft: Note?
    /// A new note that does not start recording: made from the keyboard (⌘N, ⇧⌘N), or with the Add sheet's Note or
    /// To-do while new notes do not record (`addTyped`). Like every note it opens without focus and keyboard.
    @State private var typedDraftID: UUID?
    /// iPad: which columns of the split view show (sidebar, list, entry). Set by the window's width
    /// (`fitColumns`): all three where they fit, else the list and the entry with the sidebar shown on demand; the
    /// sidebar button, the edge swipe and ⌃⌘S change it. The list column never goes away (never the entry alone).
    @State private var columnVisibility = NavigationSplitViewVisibility.doubleColumn
    /// iPad: the split view's width, measured (0 until it is).
    @State private var splitWidth: CGFloat = 0
    /// iPad: the whole window (safe areas included) and its safe-area insets, measured: the Add popover may reach
    /// down to the home indicator's safe area. (The split view's own height is the safe area's, 790 pt of the 834 pt
    /// window of an 11-inch iPad in landscape: less 80 pt it cut the popover after "Meeting Notes".)
    @State private var windowArea = WindowArea()
    /// iPad: the list column's width, measured (0 until it is): Today's bar makes room for "+" in a narrow column.
    @State private var listColumnWidth: CGFloat = 0
    /// iPad: the sidebar's width grows with the text size, so the places and their counts are not cut.
    @ScaledMetric(relativeTo: .body) private var sidebarWidth: CGFloat = 210
    /// iPad: Settings as a sheet over the window (on a phone a page of the stack).
    @State private var showPadSettings = false
    /// iPad: the Add sheet as a popover at the "+" of the bar.
    @State private var showAddPopover = false
    /// iPad: the system search field of the Search place has the focus (⌘F).
    @FocusState private var searchFieldFocused: Bool
    /// iPad: the system's search is presented (`SystemSearchField.isPresented`).
    @State private var searchPresented = false
    @State private var search = ""
    /// Tags picked in the search field; a note must have all of them.
    @State private var tagTokens: [TagToken] = []
    /// Kind of element the search is narrowed to.
    @State private var searchKind: SearchKind?
    /// Where the search looks (Everywhere, the Inbox, a bowl); also what "Ask" asks about (one scope, owner, 2026-12-01).
    @State private var searchScope = SearchAsk.Scope.everywhere
    /// What was searched for lately on this device, with when (`SearchAsk.RecentSearches`).
    @State private var recentSearches = SearchAsk.RecentSearches.dated()
    /// The words of the question field (Follow-up, the conversation): the search text waits in `search` meanwhile.
    @State private var question = ""
    /// Changed to give Search's field the keyboard (Follow-up).
    @State private var searchFocusRequest = 0
    /// The day the Today page shows; nil is today. Only while the app runs: opening Today starts on today.
    @State private var todayDay: Date?
    /// Counts the presses on Today (its tab, its row of the sidebar, Go To Today): each takes Today back to today, the
    /// week strip to today's week and the list to its top (owner, 2026-11-30).
    @State private var todayReturns = 0
    /// Today's day picker is open (`TodayDayPicker`).
    @State private var choosingDay = false
    @AppStorage(HomeList.bowlOrderKey) private var bowlOrder = HomeList.BowlOrder.lastChange
    /// How the To-dos page groups and sorts its to-dos (its sort menu, on this device).
    @AppStorage(TodoGrouping.key) private var todoGrouping = TodoGrouping.dueDate
    @AppStorage(TodoSorting.key) private var todoSorting = TodoSorting.dueDate
    /// Which to-dos it shows: every bowl, the Inbox only or one bowl (its menu's Show, on this device).
    @AppStorage(TodoBowlFilter.key) private var todoShow = TodoBowlFilter.all
    /// Search's answer: the chat on the card or in the conversation, All Chats, Follow-up, the source filter; kept
    /// while the app runs.
    @State private var chatNavigation = ChatNavigation()
    private var chatThreads: [ChatThread] { stock.threads }
    @State private var confirmEmptyTrash = false
    /// A `porridge://meeting` link (any app or website can open one) asks first before recording starts.
    @State private var confirmLinkMeeting = false
    @State private var showRecorder = false
    @State private var showCalendar = false
    /// Dialog for a link typed or pasted by hand.
    @State private var showAddLink = false
    /// The Add sheet ("+" of every place).
    @State private var showAdd = false
    /// What the Add sheet asked for: done once the sheet is gone (a sheet cannot open while another one closes).
    @State private var pendingAdd: AddChoice?
    /// The bowl the Add sheet's "Into:" chose (`.some(nil)`: the Inbox); nil when no Add sheet chose: the open bowl then.
    @State private var addInto: String??
    /// The Add sheet's New Appointment: the form (`AppointmentEditSheet`) for that day and bowl.
    @State private var newAppointment: NewAppointment?
    /// A template that needs a title first.
    @State private var askingTemplate: NoteTemplate?
    @State private var templateTitle = ""
    @State private var showAudioImporter = false
    @State private var showFileImporter = false
    /// The document camera is open.
    @State private var showScanner = false
    @State private var audioImportError: String?
    @State private var linkText = ""
    /// Title of the calendar appointment the next recording is made for.
    @State private var appointmentTitle: String?
    /// The appointment itself: its people are offered for the speakers later (`MeetingLinks`).
    @State private var appointment: CalendarAppointment?
    @State private var showNewProject = false
    @State private var projectName = ""
    @State private var renamingProject: NoteFolder?
    @State private var deletingProject: NoteFolder?
    /// The Inbox or a bowl is in its selection mode: several entries are changed at once (`NoteSelectionBar`).
    @State private var isSelecting = false
    @State private var chosen = Set<UUID>()
    /// A note in Recently Deleted that is about to go for good.
    @State private var deletingNow: Note?
    /// Triage: the Inbox one entry at a time (`TriageView`): full screen on a phone, a sheet on an iPad.
    @State private var showTriage = false
    @AppStorage(DailyHint.enabledKey) private var hintsEnabled = true
    /// The smart filter being made or changed (`SmartFilterEditor`).
    @State private var smartFilterDraft: SmartFilterDraft?
    @State private var renamingFilter: SmartFilter?
    @State private var deletingFilter: SmartFilter?
    @State private var filterName = ""
    /// A long press on "+" made a note: the tap that ends it opens no Add sheet.
    @State private var plusLongPressed = false
    /// The phone's tab bar (`PlaceTabBar`): the screen's width, its bottom safe area (the home indicator), and
    /// whether a software keyboard is up.
    @State private var screenWidth: CGFloat = 390
    @State private var bottomSafeArea: CGFloat = 34
    @State private var keyboardShown = false
    /// The open note's dictation, offered to the tab bar's round button while its page is in front (`TabBarAction`).
    @State private var recordSlot = TabBarRecordSlot()
    /// The time Today's round button goes by (`TabBarMeeting`): set again when an appointment's lead, start or end
    /// comes, so the button turns into Record Meeting and back by itself.
    @State private var tabBarNow = Date()

    /// The note that is open, a new one not saved yet included.
    private var selectedNote: Note? {
        guard let selection else { return nil }
        return notes.first { $0.id == selection } ?? (draft?.id == selection ? draft : nil)
    }

    /// The stack a place is on: its tab's on a phone (Chat is a page of Search's), its own on an iPad of regular width.
    private func stackKey(_ shown: Place) -> Place {
        usesSystemBars ? shown : shown.tab
    }

    /// The stack that is in front: the tab's on a phone, the place chosen in the sidebar on an iPad.
    private var activeStack: Place { stackKey(place) }

    private var currentPath: [ListRoute] { paths[activeStack] ?? [] }

    /// What the list column shows in front: the top page of the stack, else the place itself.
    private var page: ListPage { currentPath.compactMap(\.page).last ?? place.root }

    private func pathBinding(_ place: Place) -> Binding<[ListRoute]> {
        Binding(get: { paths[place] ?? [] }, set: { paths[place] = $0 })
    }

    /// iPad, regular width: the system's split view with three columns, as Notes, Reminders and Mail. The sidebar lists
    /// the places (`PadSidebar`); the list column holds the place's own stack with its pages (`placeStack`); the entry
    /// column shows the open entry, on the place Chat the conversation (`padDetail`). Every column has the system's
    /// navigation bar: titles, back button, sidebar button and the pages' actions as toolbar items. The columns lie
    /// side by side (`.balanced`): a wide window shows all three, a narrower one (portrait, a smaller window) the list
    /// and the entry, the sidebar coming in on its button and going again once a place is chosen. The system's
    /// automatic choice showed the entry column alone in portrait ("No Entry Selected" without its list).
    private var splitView: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            PadSidebar(
                notes: notes,
                selection: Binding(get: { place }, set: { chosen in
                    guard let chosen else { return }
                    choosePlace(chosen)
                    // Where the three columns do not fit, the sidebar steps aside for the place it chose.
                    if !fitsThreeColumns { columnVisibility = .doubleColumn }
                }),
                onSettings: { go(.settings) }
            )
            .navigationSplitViewColumnWidth(min: 180, ideal: min(sidebarWidth, 320), max: 340)
        } content: {
            placeStack(place)
                // One stack per place, as the phone's tabs: its pages come back from `paths` when the place does.
                .id(place)
                .navigationSplitViewColumnWidth(min: 300, ideal: 340, max: 440)
        } detail: {
            padDetail
        }
        .navigationSplitViewStyle(.balanced)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            fitColumns(to: width)
        }
        .background {
            // Safe areas ignored: the window's whole size, with the insets it keeps.
            Color.clear
                .onGeometryChange(for: WindowArea.self) { proxy in
                    WindowArea(size: proxy.size, top: proxy.safeAreaInsets.top, bottom: proxy.safeAreaInsets.bottom)
                } action: { windowArea = $0 }
                .ignoresSafeArea()
        }
        .onChange(of: columnVisibility) { _, shown in
            // The list column stays: the entry column alone is never left (a gesture or a key that hid both).
            if shown == .detailOnly { columnVisibility = .doubleColumn }
        }
        .environment(\.usesSystemBars, true)
        .sheet(isPresented: $showPadSettings) {
            PadSettingsSheet()
                .presentationSizing(.page)
        }
    }

    /// iPad: the width from which the sidebar, the list and the entry all lie side by side (landscape of the 11 and
    /// 13 inch iPads); below it the list and the entry (portrait, smaller windows).
    private static let threeColumnWidth: CGFloat = 1100

    private var fitsThreeColumns: Bool { splitWidth >= Self.threeColumnWidth }

    /// iPad: the columns for the window's width, at the start and whenever the width crosses `threeColumnWidth`
    /// (turning the iPad, resizing the window); what the sidebar button chose in between stays.
    private func fitColumns(to width: CGFloat) {
        let wasMeasured = splitWidth > 0
        let wasWide = fitsThreeColumns
        splitWidth = width
        guard !wasMeasured || wasWide != fitsThreeColumns else { return }
        columnVisibility = fitsThreeColumns ? .all : .doubleColumn
    }

    /// iPad: the entry column. The open entry (also one opened from an answer on Search), else what the list column
    /// invites to.
    private var padDetail: some View {
        NavigationStack {
            Group {
                if let note = selectedNote {
                    noteView(note, onBack: nil)
                } else if let padAppointment {
                    appointmentView(padAppointment, onBack: nil)
                } else if page == .bowls {
                    // The Bowls page lists bowls, not entries: the column invites to open one.
                    PadNoEntry(title: "Pick a Bowl", message: "Open a bowl or a smart filter to see its entries here.")
                } else {
                    PadNoEntry(title: "No Entry Selected", message: "Pick an entry from the list.")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.appBackground)
        }
    }

    /// The open entry is a page of the stack on a phone (and an iPad window of compact width); an iPad of regular
    /// width shows it in the entry column.
    private var entriesOnStack: Bool { sizeClass == .compact }

    /// iPad: the system bars (navigation bar, toolbar items) instead of the app's own bar (`ChromeBar`).
    private var usesSystemBars: Bool { sizeClass != .compact }


    /// The four places as tabs, "+" right of them: Today · Bowls · To-dos · Search (+); the Inbox is a page on Bowls'
    /// stack, Chat one on Search's. Each tab has its own stack, so it keeps where it was. "+" is no tab: it opens the
    /// Add sheet and the tab in front stays.
    private var tabs: some View {
        // The system's tab bar is hidden: it gave a big "+" no room (owner revision 6). The app's own bar
        // (`PlaceTabBar`) lies over the bottom, and the pages keep its height free (lists scroll under it). While
        // choosing several the selection bar takes its place; with the keyboard up the pages lose the room, and the
        // keyboard covers the bar.
        let layout = TabBarLayout(width: screenWidth)
        // "+" (on Search too: owner, 2026-12-01), New To-do, Record Meeting, or record on a note being edited;
        // nothing while choosing several (owner, 2026-11-28).
        let action = TabBarAction.for(tabBarSituation)
        let showsBar = action.showsBar
        let room = showsBar && !keyboardShown ? max(0, layout.contentInset - bottomSafeArea) : 0
        let selected = place.tab
        // Today and Bowls count what waits there, Bowls the Inbox's entries (the Inbox is its first row); To-dos has no
        // badge (owner).
        let badges: [Place: Int] = [.today: Places.todayCount(notes), .bowls: inboxCount]
        return TabView(selection: Binding(get: { place.tab }, set: { chooseTab($0) })) {
            ForEach(Place.tabs, id: \.self) { shown in
                // The app's own bowl is an image, not an SF Symbol (`Places.bowlsSymbol`).
                if SymbolImage.isOwn(shown.tabSymbol) {
                    Tab(shown.tabTitle, image: shown.tabSymbol, value: shown) {
                        placeStack(shown)
                            .toolbar(.hidden, for: .tabBar)
                    }
                } else {
                    Tab(shown.tabTitle, systemImage: shown.tabSymbol, value: shown) {
                        placeStack(shown)
                            .toolbar(.hidden, for: .tabBar)
                    }
                }
            }
        }
        // Each page of the stacks keeps it free (`keepsTabBarRoom`): a padding of the whole stack does not reach
        // the pages of a `NavigationStack`.
        .environment(\.tabBarRoom, room)
        // An open note offers its dictation to the round button (and leaves out its own floating stop button).
        .environment(\.tabBarRecordSlot, recordSlot)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { screenWidth = $0 }
        // The home indicator's room (the pages' own room for the bar is added inside the tabs, so it is not in here);
        // a keyboard's height is not taken.
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { inset in
            if inset < 60 { bottomSafeArea = inset }
        }
        .overlay(alignment: .bottom) {
            // Counted from the screen's bottom edge; the keyboard covers the bar instead of lifting it.
            if showsBar {
                PlaceTabBar(
                    layout: layout, selection: selected, badges: badges,
                    action: action, recording: recordSlot,
                    onSelect: { chooseTab($0) },
                    onAdd: { tapTabBarButton() },
                    onAddLongPress: { longPressAdd() }
                )
                .padding(.bottom, TabBarLayout.bottomGap)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .ignoresSafeArea()
                .transition(.opacity)
            }
        }
        // Today's round button follows the clock: Record Meeting from ten minutes before an appointment to its end.
        .task(id: "\(TodayCalendar.shared.appointments.hashValue)-\(scenePhase)") {
            while !Task.isCancelled {
                tabBarNow = Date()
                guard let next = TabBarMeeting.nextChange(TodayCalendar.shared.appointments, now: tabBarNow) else { return }
                try? await Task.sleep(for: .seconds(max(1, next.timeIntervalSinceNow + 0.5)))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            let screen = UIScreen.main.bounds
            // A software keyboard on screen; a hardware keyboard's shortcut bar alone does not count.
            keyboardShown = frame.minY < screen.maxY - 120 && frame.height > 120
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardShown = false
        }
    }

    /// A tab of the bar: its place comes to the front where it was left; the one in front goes back to its start (as
    /// with the system's tab bar; Search's also from the conversation and All Chats to the results).
    private func chooseTab(_ tab: Place) {
        if tab == place.tab {
            if !(paths[tab] ?? []).isEmpty { paths[tab] = [] }
            if tab == .search, (paths[tab] ?? []).isEmpty { withAnimation(.snappy) { chatNavigation.showResults() } }
        } else {
            place = tab
        }
        if tab == .today { returnToToday(via: "tab") }
    }

    /// A row of the iPad's sidebar: its place comes to the front; the one in front goes back to its start.
    private func choosePlace(_ chosen: Place) {
        if chosen == place {
            if !(paths[stackKey(chosen)] ?? []).isEmpty { paths[stackKey(chosen)] = [] }
        } else {
            place = chosen
        }
        if chosen == .today { returnToToday(via: "sidebar") }
    }

    /// A press on Today (owner, 2026-11-30: "Druck auf Today soll auch die Anzeige des Datums zurück springen lassen"):
    /// it shows today again, the week strip goes back to today's week (also when only the strip was paged away) and the
    /// list to its top.
    /// A command, not a wish: the strip carries out every change of `todayReturns`, whatever it thinks it shows (owner,
    /// 2026-11-30: "Springt nicht zurück"). `way` names the way in the Debug log (`StripLog`).
    private func returnToToday(via way: String) {
        // Without an animation of the whole list: the strip slides back and the list scrolls to its top themselves.
        todayDay = nil
        todayReturns += 1
        StripLog.todayPressed(way, returns: todayReturns)
    }

    private var inboxCount: Int { Places.inboxCount(notes) }

    /// Every page is a real page of the system's stack: it slides in, the swipe from the edge follows the finger,
    /// and what lies below keeps its scroll position.
    /// `shown` is a phone's tab or an iPad's place.
    private func placeStack(_ shown: Place) -> some View {
        NavigationStack(path: pathBinding(shown)) {
            listColumn(shown.root)
                .navigationDestination(for: ListRoute.self) { route in
                    switch route {
                    case .page(let next):
                        listColumn(next)
                    case .note(let id):
                        // By its id: the note stays on the page while the page slides away.
                        if let note = notes.first(where: { $0.id == id }) ?? (draft?.id == id ? draft : nil) {
                            noteView(note, onBack: { selection = nil })
                        }
                    case .appointment(let appointment):
                        appointmentView(appointment, onBack: { closeAppointment() })
                    }
                }
        }
        .environment(\.openAppointment, { openAppointment($0) })
        // What a list opens by itself (an appointment's briefing from its row's menu).
        .environment(\.openNote, { openNote($0) })
    }

    /// An appointment as a page (`AppointmentPage`), like an entry's: what it opens goes on top of it.
    private func appointmentView(_ appointment: CalendarAppointment, onBack: (() -> Void)?) -> some View {
        AppointmentPage(
            appointment: appointment, notes: notes, projects: projects,
            onRecord: { startRecording(for: $0) },
            onNewNote: { addNote(for: $0) },
            onNewTodo: { addNote(for: $0, todo: true) },
            onBack: onBack,
            onDeleted: { closeDeletedAppointment() },
            briefingBowl: projectForNew
        )
        .keepsTabBarRoom()
        .environment(\.openNote, { openNote($0) })
    }

    /// Opens an appointment from Today or its bowl as a page (owner, 2026-12-01: "Today appointments auch als View
    /// öffnen nicht als popup genauso wie zb todos"): pushed onto the stack in front on a phone (and an iPad window of
    /// compact width), in the entry column on an iPad, as an entry from the same list.
    private func openAppointment(_ appointment: CalendarAppointment) {
        selection = nil
        if entriesOnStack {
            var routes = currentPath.filter { !$0.isNote && !$0.isAppointment }
            routes.append(.appointment(appointment))
            paths[activeStack] = routes
        } else {
            padAppointment = appointment
        }
    }

    /// The appointment of the page was deleted (Delete Appointment): its page goes, on the stack and in the iPad's
    /// entry column.
    private func closeDeletedAppointment() {
        padAppointment = nil
        closeAppointment()
    }

    /// The back pill of an appointment's page: the page slides away.
    private func closeAppointment() {
        guard currentPath.last?.isAppointment == true else { return }
        paths[activeStack]?.removeLast()
    }

    private func noteView(_ note: Note, onBack: (() -> Void)?) -> some View {
        NoteDetailView(
            note: note, onClose: { close(note) },
            startsRecording: note.id == draft?.id && note.id != typedDraftID,
            onBack: onBack
        )
            .id(note.id)
            .keepsTabBarRoom()
            .environment(\.openNote, { openNote($0) })
            .environment(\.askAboutBowl, { askAbout($0) })
            .environment(\.allNotes, notes)
    }

    /// The open note is on the stack on a phone and where an iPad has no room beside the list; elsewhere it has the
    /// column beside the list.
    private func syncNoteRoute() {
        // An appointment's page stays under the entry opened from it; it moves to the entry column and back with the
        // width, as an entry does.
        var routes = currentPath.filter { !$0.isNote }
        if entriesOnStack {
            if let padAppointment {
                routes.removeAll(where: \.isAppointment)
                routes.append(.appointment(padAppointment))
                self.padAppointment = nil
            }
        } else {
            if case .appointment(let appointment)? = routes.last, selection == nil { padAppointment = appointment }
            routes.removeAll(where: \.isAppointment)
            if selection != nil { padAppointment = nil }
        }
        if entriesOnStack, let selection { routes.append(.note(selection)) }
        if routes != currentPath { paths[activeStack] = routes }
    }

    /// Goes to a page: a place's own page brings it to the front at its start (on a phone its tab, on an iPad its row
    /// of the sidebar); any other page is pushed onto the stack it belongs to (a bowl, a smart filter, Archive and
    /// Recently Deleted onto Bowls; Settings onto Today), or the stack is taken back to
    /// it when it is on it already. The chat is no page: it is Search in its conversation state (`showChatPage`). On
    /// an iPad of regular width Settings opens as a sheet.
    private func go(_ target: ListPage) {
        if target == .inbox, !usesSystemBars {
            showInboxPage()
            return
        }
        if let root = Place(root: target) {
            place = root
            paths[stackKey(root)] = []
            if root == .today { returnToToday(via: "go") }
            return
        }
        // iPad: Settings is a sheet over the window (its subpages are pushed inside it).
        if usesSystemBars, target.isSettings {
            showPadSettings = true
            return
        }
        // Settings and its subpages belong to Today's stack (its bar has the gear).
        let owner = currentPath.contains(.page(target)) ? place : target.place
        place = owner
        push(target, on: owner)
    }

    /// The chat is Search itself (owner, 2026-12-01, design A: one page; iPhone and iPad): Ask About This Bowl, Go To
    /// All Chats, the chat link, a widget or ⌘6 bring Search to the front with the conversation (or All Chats) in place
    /// of the results; the search text stays and comes back with the back pill.
    private func showChatPage() {
        place = .search
        paths[.search] = []
        if !chatNavigation.showsList { chatNavigation.openConversation(chatNavigation.openID) }
        showScopeOfOpenChat()
    }

    /// The chip shows what the open chat is about: Search's scope is the question's.
    private func showScopeOfOpenChat() {
        guard let thread = stock.thread(chatNavigation.openID) else { return }
        searchScope = SearchAsk.Scope(chatKey: thread.projectID)
    }

    /// Phone: the Inbox as a page right on Bowls (owner, 2026-11-30: no Inbox tab, its row on top of Bowls), from that
    /// row and from everything that goes to the Inbox (a link, a widget, a shortcut, a hint of Today, the
    /// search's Go To, ⌘2). Back leaves it for Bowls.
    private func showInboxPage() {
        place = .bowls
        paths[.bowls] = [.page(.inbox)]
    }

    /// iPad: a window made narrow on the place Inbox shows Bowls with that page on it; made wide again on the page, its
    /// place.
    private func fitInboxToWidth() {
        if !usesSystemBars, place == .inbox {
            showInboxPage()
        } else if usesSystemBars, place == .bowls, let index = paths[.bowls]?.firstIndex(of: .page(.inbox)) {
            paths[.bowls] = Array(paths[.bowls, default: []][..<index])
            place = .inbox
        }
    }

    private func push(_ target: ListPage, on owner: Place) {
        let key = stackKey(owner)
        if target == owner.root {
            paths[key] = []
            return
        }
        var routes = (paths[key] ?? []).filter(\.isPage)
        if let index = routes.firstIndex(of: .page(target)) {
            routes = Array(routes[...index])
        } else {
            routes.append(.page(target))
        }
        paths[key] = routes
    }

    @ViewBuilder
    private var columns: some View {
        Group {
            if sizeClass == .compact {
                tabs
            } else {
                splitView
            }
        }
        .onAppear(perform: syncNoteRoute)
        .onChange(of: selection) { syncNoteRoute() }
        .onChange(of: sizeClass) {
            fitInboxToWidth()
            syncNoteRoute()
        }
        .onChange(of: currentPath) {
            // Swiped back from the note (to a page or to the appointment it was opened from).
            if entriesOnStack, selection != nil, currentPath.last?.isNote != true { selection = nil }
        }
        .onChange(of: page) { old, new in
            guard sizeClass != .compact else { return }
            // iPad: the entry (or appointment) in the entry column belonged to the page that was left; another page
            // does not show it.
            if old != new {
                selection = nil
                padAppointment = nil
            }
            syncNoteRoute()
        }
        .onChange(of: place) { old, new in
            let (oldKey, newKey) = (stackKey(old), stackKey(new))
            // A new note left empty in the tab that was left goes with it.
            if let draft, draft.modelContext == nil, paths[oldKey]?.last == .note(draft.id) { paths[oldKey]?.removeLast() }
            // The tab in front says which note is open: the one on top of its stack, if any.
            if case .note(let id)? = paths[newKey]?.last { selection = id } else { selection = nil }
        }
    }

    var body: some View {
        // Timed for the diagnostics of the start (`StripDiagnostics`): how often and how long the root is drawn.
        StripDiagnostics.shared.measure(.notesViewBody) { content }
    }

    private var content: some View {
        // Worked out once per fetch of the entries (`NoteStock`), not at every drawing.
        let indexSignature = stock.indexSignature
        let noteIDs = stock.idSignature
        // The sheets and dialog of the entries' rows hang here, not on a row that may leave its list meanwhile.
        return smartFilterDialogs(bowlDialogs(triageAndArchive(columns.entryRowSheets(bowls: projects))))
        // The menu bar and the keyboard shortcuts (`PlaceCommands`).
        .focusedSceneValue(\.placeCommands, commandActions)
        .onChange(of: page) { old, new in
            // Another page: what was chosen there is let go, and so is the Add sheet's last "Into:".
            isSelecting = false
            chosen = []
            addInto = nil
            // Today opens on today.
            if new == .today, old != .today { todayDay = nil }
        }
        .onChange(of: selection) {
            // Leaving an empty new note leaves nothing behind, once its page has slid away.
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                if let draft, draft.id != selection, draft.modelContext == nil { self.draft = nil }
            }
        }
        .onChange(of: noteIDs) {
            if let draft, draft.modelContext != nil { self.draft = nil }
            // An entry link that came before its entry was loaded.
            if EntryLinkRouter.waiting != nil { openRequestedEntry() }
        }
        .sheet(isPresented: $showAdd, onDismiss: runPendingAdd) {
            addSheet()
        }
        .onChange(of: showAddPopover) { _, shown in
            // iPad: what the popover asked for, once it is gone (a sheet cannot open while it closes).
            guard !shown, pendingAdd != nil else { return }
            Task {
                try? await Task.sleep(for: .milliseconds(350))
                runPendingAdd()
            }
        }
        .fullScreenCoverOrSheet(isPresented: $showRecorder) {
            RecordingView(title: appointmentTitle) { result, names, live, written in
                addRecording(from: result, speakerNames: names, live: live, written: written)
            }
        }
        .fileImporter(isPresented: $showAudioImporter, allowedContentTypes: [.audio, .movie]) { result in
            importAudio(result)
        }
        .modifier(FileIntake(isPicking: $showFileImporter) { addFiles($0) })
        .fullScreenCover(isPresented: $showScanner) {
            DocumentScanner { url in
                showScanner = false
                if let url { addFiles([url]) }
            }
            .ignoresSafeArea()
        }
        .alert("Import Failed", isPresented: Binding(get: { audioImportError != nil }, set: { if !$0 { audioImportError = nil } })) {
            Button("OK") { audioImportError = nil }
        } message: {
            Text(audioImportError ?? "")
        }
        .modifier(DailyHintRefresh(notes: notes, signature: indexSignature, hintsEnabled: hintsEnabled))
        .sheet(item: $newAppointment) { request in
            AppointmentEditSheet(mode: .create(day: request.day, bowl: request.bowl))
        }
        .sheet(isPresented: $showCalendar) {
            RecordMeetingSheet(
                onPick: { appointment in startRecording(for: appointment) },
                onNew: { startRecording(titled: nil) }
            )
        }
        .alert(askingTemplate?.name ?? "", isPresented: Binding(get: { askingTemplate != nil }, set: { if !$0 { askingTemplate = nil } })) {
            TextField("Title", text: $templateTitle)
            Button("Cancel", role: .cancel) { askingTemplate = nil }
            Button("Create") {
                if let askingTemplate { addFromTemplate(askingTemplate, title: templateTitle) }
                askingTemplate = nil
            }
        } message: {
            Text("What is it about?")
        }
        .alert("Add Link", isPresented: $showAddLink) {
            TextField("https://", text: $linkText)
                .urlFieldStyle()
            Button("Cancel", role: .cancel) { linkText = "" }
            Button("Add") { addLink() }
                .disabled(LinkImport.webAddress(from: linkText) == nil)
        } message: {
            Text("The page is saved as a note and summarized.")
        }
        // The store's care at launch, the same as the Mac's (`StoreMaintenance`).
        .task { await StoreMaintenance.atLaunch(context: context, processing: processing) }
        // The share sheet offers the bowls: it reads this list, it cannot open the store.
        .task(id: shareProjects) { ShareInbox.writeProjects(shareProjects) }
        // The search index follows the notes: only what changed is cut again.
        .task(id: indexSignature) {
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            await StripDiagnostics.shared.measure(.noteIndexRefresh) { await NoteIndex.shared.refresh(notes) }
            // Inbox entries without a suggestion: a bowl guessed from where similar entries went (`BowlGuess`). Without
            // what was deleted for good while the index worked.
            BowlGuess.run(notes.stillStored, bowls: projects.filter { $0.modelContext != nil }, in: context)
            // New entries and those from other devices: what came in gets its summary (`AutoSummary`).
            processing.summarizeIncoming()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                ShareImport.importInbox(context: context, processing: processing)
                processing.summarizeIncoming()
            }
        }
        // From a widget, a control or a shortcut; on a cold launch the action waits until the list appears.
        .onReceive(NotificationCenter.default.publisher(for: .porridgeQuickAction)) { _ in runQuickAction() }
        .onAppear { runQuickAction() }
        // A `porridge://entry/<UUID>` link (another entry, a widget, another app); on a cold launch it waits until the list appears.
        .modifier(EntryLinkOpening(open: openRequestedEntry))
        // The widgets' copy of the notes, and what was ticked in a widget or added by a shortcut.
        .modifier(WidgetSyncModifier(notes: notes))
        .alert("Start Recording?", isPresented: $confirmLinkMeeting) {
            Button("Start Recording") {
                guard !showRecorder else { return }
                showCalendar = false
                startRecording(titled: nil)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A link asked Porridge to record a meeting.")
        }
        .alert("Delete All in Recently Deleted?", isPresented: $confirmEmptyTrash) {
            Button("Cancel", role: .cancel) {}
            Button("Delete All", role: .destructive) {
                if let selection, notes.first(where: { $0.id == selection })?.isDeleted == true { self.selection = nil }
                NoteStore.deletePermanently(notes.filter(\.isDeleted), in: context)
            }
        } message: {
            Text("This cannot be undone.")
        }
        .alert(
            "Delete Note Now?",
            isPresented: Binding(get: { deletingNow != nil }, set: { if !$0 { deletingNow = nil } })
        ) {
            Button("Cancel", role: .cancel) { deletingNow = nil }
            Button("Delete Now", role: .destructive) {
                if let note = deletingNow {
                    if selection == note.id { selection = nil }
                    NoteStore.deletePermanently(note, in: context)
                }
                deletingNow = nil
            }
        } message: {
            Text("This cannot be undone.")
        }
    }

    /// New bowl, renaming and deleting one (a function of its own: the body's chain is long enough).
    private func bowlDialogs(_ content: some View) -> some View {
        content
        .alert("New Bowl", isPresented: $showNewProject) {
            TextField("Name", text: $projectName)
            Button("Cancel", role: .cancel) { projectName = "" }
            Button("Create") {
                if let project = Projects.create(projectName, in: context) { go(.project(project.id)) }
                projectName = ""
            }
        }
        .alert("Rename Bowl", isPresented: .shown(renamingProject != nil, dismiss: { renamingProject = nil })) {
            TextField("Name", text: $projectName)
            Button("Cancel", role: .cancel) {
                renamingProject = nil
                projectName = ""
            }
            Button("Rename") {
                if let renamingProject { Projects.rename(renamingProject, to: projectName, in: context) }
                renamingProject = nil
                projectName = ""
            }
        }
        .alert(
            "Delete “\(deletingProject?.name ?? "")”?", isPresented: Binding(get: { deletingProject != nil }, set: { if !$0 { deletingProject = nil } }),
            presenting: deletingProject
        ) { project in
            // The bowl comes with the dialog: closing it may clear `deletingProject` before this runs.
            Button("Delete Bowl", role: .destructive) {
                leave(.project(project.id))
                // A shared bowl stops being shared first, so its entries do not leave it one by one for the others.
                BowlSharing.shared.bowlWillBeDeleted(project.id)
                Projects.delete(project, in: context)
                deletingProject = nil
            }
            Button("Cancel", role: .cancel) { deletingProject = nil }
        } message: { project in
            Text(BowlSharing.shared.isShared(project.id)
                ? "Its meetings, notes, to-dos, links and files stay and go to the Inbox. The people you shared it with lose access."
                : "Its meetings, notes, to-dos, links and files stay and go to the Inbox.")
        }
    }

    /// Triage, the selection bar's word to the undo toast, and a bowl that was just archived.
    private func triageAndArchive(_ content: some View) -> some View {
        content
        // Triage: full screen on a phone; on an iPad of regular width a page-sized sheet with the system's bar.
        .fullScreenCover(isPresented: Binding(get: { showTriage && !usesSystemBars }, set: { showTriage = $0 })) {
            TriageView()
        }
        .sheet(isPresented: Binding(get: { showTriage && usesSystemBars }, set: { showTriage = $0 })) {
            TriageView(inSheet: true)
                .presentationSizing(.page)
        }
        .onChange(of: Set(projects.filter(\.isArchived).map(\.id))) { old, new in
            // A bowl just archived (its ⋯, a swipe, another device) leaves the stacks it is open on: the list goes back
            // to the Bowls page and an entry of it open beside the list closes with it. A bowl opened from Archive is
            // archived already and stays.
            for id in new.subtracting(old) { leave(.project(id)) }
        }
        // The undo toast keeps above the selection bar (`RootView`).
        .preference(key: SelectionBarShownKey.self, value: isSelecting)
    }

    /// The smart filters' editor, renaming and deleting.
    private func smartFilterDialogs(_ content: some View) -> some View {
        content
        .sheet(item: $smartFilterDraft) { draft in
            SmartFilterEditor(draft: draft, notes: notes) { saved in
                if draft.existing == nil { go(.smartFilter(saved.id)) }
            }
        }
        .alert("Rename Smart Filter", isPresented: Binding(get: { renamingFilter != nil }, set: { if !$0 { renamingFilter = nil } })) {
            TextField("Name", text: $filterName)
            Button("Cancel", role: .cancel) { renamingFilter = nil }
            Button("Rename") {
                if let renamingFilter { SmartFilterStore.shared.rename(renamingFilter.id, to: filterName) }
                renamingFilter = nil
            }
        }
        .alert(
            "Delete “\(deletingFilter?.name ?? "")”?", isPresented: Binding(get: { deletingFilter != nil }, set: { if !$0 { deletingFilter = nil } }),
            presenting: deletingFilter
        ) { filter in
            Button("Delete Smart Filter", role: .destructive) {
                leave(.smartFilter(filter.id))
                SmartFilterStore.shared.delete(filter.id)
                deletingFilter = nil
            }
            Button("Cancel", role: .cancel) { deletingFilter = nil }
        } message: { _ in
            Text("Only the saved search is deleted. The entries stay where they are.")
        }
    }

    /// A page that is about to go (its bowl or filter deleted) leaves every stack it is on.
    private func leave(_ gone: ListPage) {
        for (owner, routes) in paths {
            if let index = routes.firstIndex(of: .page(gone)) { paths[owner] = Array(routes[..<index]) }
        }
    }

    // MARK: - List

    /// A page of a place's stack: its head and its content. The content (`pageContent`) is the same everywhere; the head
    /// is the app's own bar on a phone (`ChromeBar`: back pill, title, the actions as pills) and the system's
    /// navigation bar on an iPad of regular width (large title, back button, the same actions as toolbar items). The
    /// actions are defined once (`listActions`, `barAddButton`).
    @ViewBuilder
    private func listColumn(_ shown: ListPage) -> some View {
        if usesSystemBars {
            // The room of empty views: below the navigation bar (its safe area).
            pageContent(shown)
                .emptyStateArea()
                .background(Color.appBackground)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { listColumnWidth = $0 }
                .environment(\.highlightedEntry, selection)
                .navigationTitle(listTitle(shown))
                // Search: inline, the search field and its chips right under the bar. A large title there left an
                // empty band of its height above the field once a search ran (the results list replaced the recents).
                .navigationBarTitleDisplayMode(shown != .search && largeTitleFits(listTitle(shown)) ? .large : .inline)
                .toolbar { pageToolbar(shown) }
        } else {
            VStack(spacing: 0) {
                ChromeBar(
                    title: listTitle(shown), systemImage: listIcon(shown), tint: listTint(shown), onBack: barBack(shown),
                    // Also on today itself, where the title reads "Today": it brings the strip back to today's week.
                    onTitleTap: shown == .today ? { returnToToday(via: "title") } : nil,
                    titleHint: String(localized: "Back to today")
                ) {
                    listActions(shown)
                }
                .padding(.bottom, Look.headerGap)

                // The room of empty views: from here (the head's lower edge) to the tab bar, bars or not.
                pageContent(shown)
                    .emptyStateArea()
            }
            .background(Color.appBackground)
            .keepsTabBarRoom()
            .navigationTitle(listTitle(shown))
            // Own bar (ChromeBar) instead of the system one: title on the left as in Things, plain icons on the right.
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    /// iPad: whether the page's title fits as a large title into the list column (the system cuts it with "…" where it
    /// does not: "Recently Dele…" with the largest text sizes); else the page has the inline title, whole. Measured with
    /// the large title's font at the text size in use against the narrowest list column.
    private func largeTitleFits(_ title: String) -> Bool {
        guard typeSize.isAccessibilitySize else { return true }
        let base = UIFont.preferredFont(forTextStyle: .largeTitle, compatibleWith: UITraitCollection(preferredContentSizeCategory: typeSize.uiCategory))
        let font = UIFont.systemFont(ofSize: base.pointSize, weight: .bold)
        let width = (title as NSString).size(withAttributes: [.font: font]).width
        // The list column is at least 300 pt wide, the title keeps the bar's margins.
        return width <= 300 - 2 * 20
    }

    /// iPad: the page's actions as toolbar items at the trailing end of the list column's bar, "+" last on its own,
    /// the one prominent action (the system moves what does not fit into its overflow menu).
    /// "+" is an item of its own with the highest visibility priority (iOS 27), so the system never moves it into
    /// the overflow menu; Today's day pair ‹ › is one item (a toolbar item of its own, so the system cannot take one
    /// chevron and leave the other) right below it, "Today" (another day) below that. "Today" (another day) is always
    /// there, a symbol where the room is small (`todayBarRoom`). Before iOS 27 (no priorities) Today's bar still
    /// leaves it out by its room.
    @ToolbarContentBuilder
    private func pageToolbar(_ shown: ListPage) -> some ToolbarContent {
        // Search with its conversation or All Chats: back to the results (the system's bar has no back button there, it
        // is the place's own page).
        if shown == .search, chatNavigation.canGoBack {
            ToolbarItem(placement: .topBarLeading) {
                Button { withAnimation(.snappy) { chatNavigation.back() } } label: {
                    Label("Back", systemImage: "chevron.backward")
                }
                .help("Back")
                .accessibilityIdentifier("SearchBack")
            }
        }
        if #available(iOS 27.0, *) {
            ToolbarItemGroup(placement: .topBarTrailing) {
                listActions(shown)
            }
            if shown == .today, showsPadTodayButton {
                ToolbarItem(placement: .topBarTrailing) {
                    backToTodayButton
                }
            }
            if shown == .today {
                ToolbarItem(placement: .topBarTrailing) {
                    padDayPair
                }
                .visibilityPriority(.high)
            }
            ToolbarItem(placement: .topBarTrailing) {
                barAddButton(shown)
            }
            .visibilityPriority(ToolbarItemVisibilityPriority(higherThan: .high))
        } else {
            ToolbarItemGroup(placement: .topBarTrailing) {
                listActions(shown)
            }
            if shown == .today, showsPadTodayButton {
                ToolbarItem(placement: .topBarTrailing) {
                    backToTodayButton
                }
            }
            if shown == .today {
                ToolbarItem(placement: .topBarTrailing) {
                    padDayPair
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                barAddButton(shown)
            }
        }
    }

    /// iPad: the room of Today's trailing bar items: the list column's width less what stands at the bar's leading
    /// end. Where the list column is the window's first (the sidebar hidden), the sidebar button stands there (about
    /// 68 pt with its margin); in a window that does not fill the screen (Stage Manager, windowed apps) also the
    /// window's buttons (about 62 pt more: measured 122 pt with the sidebar button in a 916 pt window).
    /// Measured with the system's own bar: full screen in landscape (sidebar shown) about 340 pt hold "Today ‹ › +";
    /// in portrait (325 pt column, sidebar button) 257 pt hold "↺ ‹ › +"; in a window of 829 or 916 pt 212 pt held
    /// only three buttons ("‹ + ⋯").
    private var todayBarRoom: CGFloat {
        var leading: CGFloat = 0
        if columnVisibility != .all {
            leading += 68
            if isWindowed { leading += 62 }
        }
        return listColumnWidth - leading
    }

    /// iPad: the app's window does not fill the screen (its buttons stand in the leading bar).
    private var isWindowed: Bool {
        guard windowArea.size.width > 0,
              let screen = UIApplication.shared.connectedScenes.lazy.compactMap({ ($0 as? UIWindowScene)?.screen }).first
        else { return false }
        let bounds = screen.bounds.size
        return windowArea.size.width < bounds.width - 1 || windowArea.size.height < bounds.height - 1
    }

    /// iPad, Today on another day: "Today" brings back today. As the word from 300 pt of room, else as a symbol
    /// (about 44 pt), also with the largest text sizes (from xxxLarge). iOS 27: always in the bar (its priority is
    /// below the day pair's; a window of 829 pt has room for it left of ‹ ›). Before iOS 27
    /// only from 235 pt of room (today also comes back with ⌘1 or View › Today).
    private var showsPadTodayButton: Bool {
        guard todayDay != nil else { return false }
        if #available(iOS 27.0, *) { return true }
        return listColumnWidth == 0 || todayBarRoom >= 235
    }

    private var todayButtonIsSymbol: Bool {
        todayDay != nil && (todayBarRoom < 300 || typeSize >= .xxxLarge)
    }

    /// iPad: "Today", back from another day (the phone taps the title for it).
    private var backToTodayButton: some View {
        Button { returnToToday(via: "bar") } label: {
            if todayButtonIsSymbol {
                Label("Today", systemImage: "arrow.uturn.backward.circle")
            } else {
                Text("Today")
            }
        }
        .help("Back to today")
        .accessibilityLabel("Today")
        .accessibilityIdentifier("TodayBackToToday")
    }

    /// iPad: the previous and the next day as one toolbar item (one glass capsule), so they stay together. No long
    /// press menu (round 10, N2: at the accessibility sizes the system gives a bar item's long press to the large
    /// content viewer, so a hidden menu there never opened; "Today" is in the bar, the View
    /// menu and Search's Go To). The chevrons keep the size of the bar's other symbols
    /// (at most the `.large` text size). A custom view that does not fit the bar is not put into the overflow menu,
    /// it is left out, so the pair is narrow: 2 × 30 pt (the phone's halves are 38). In a window of 829 or 916 pt
    /// (list column 340 pt, the window's buttons and the sidebar button at its leading end) the bar had no room to
    /// spare at the standard size: sidebar button to 309, ‹ › 329–405, "+" 425–461, ⋯ 481–517 (20 pt gaps, 14 pt
    /// margin). With the accessibility sizes the system's sidebar button grows from 36 to 42.5 pt, the pair no longer
    /// fit by 6.5 pt and was left out ("+ ⋯", rounds 8 and 9). At 60 pt it fits with 9.5 pt to spare on today and
    /// about 3 pt on another day ("↺ ‹ › +", the symbol grown from 40 to 46.5 pt). Beyond `.large` the large
    /// content viewer shows a chevron big, as the system's bar buttons do.
    private var padDayPair: some View {
        // The owner (2026-11-29): a date picker in place of ‹ › ("statt < und > ordentlichen Date picker").
        todayDayPickerButton(inPill: false)
            .labelStyle(.iconOnly)
            .accessibilityShowsLargeContentViewer()
            .dynamicTypeSize(...DynamicTypeSize.large)
    }

    @ViewBuilder
    private func pageContent(_ shown: ListPage) -> some View {
        switch shown {
        case .bowls:
            bowlsList
        case .todos:
            OpenTodosList(
                notes: notes, projects: projects, grouping: todoGrouping, sorting: todoSorting, show: $todoShow,
                selection: $selection, isSelecting: $isSelecting, chosen: $chosen
            ) { remove($0) }
        case .logbook:
            TodoLogbook(notes: notes, projects: projects, selection: $selection) { remove($0) }
        case .project:
            if let project = project(on: shown) {
                ProjectPage(
                    project: project, notes: notes, selection: $selection, isSelecting: $isSelecting, chosen: $chosen,
                    onRemove: { remove($0) },
                    onRecord: { startRecording(for: $0) },
                    onNewNote: { addNote(for: $0) },
                    onNewTodo: { addNote(for: $0, todo: true) }
                )
                .id(project.id)
            } else {
                // Deleted on another device.
                EmptyStateView(title: "Bowl Deleted", message: "This bowl is gone.", systemImage: "folder")
            }
        case .inbox:
            InboxPlace(
                notes: notes, projects: projects, selection: $selection, isSelecting: $isSelecting, chosen: $chosen,
                onRemove: { remove($0) }
            )
        case .today:
            TodayPageHost(page: TodayPage(
                notes: notes, day: $todayDay, returns: todayReturns, selection: $selection, onRemove: { remove($0) },
                onRecord: { startRecording(for: $0) },
                onNewNote: { addNote(for: $0) },
                onNewTodo: { addNote(for: $0, todo: true) },
                onHint: { openHint($0) }
            ))
        case .smartFilter(let id):
            if let filter = SmartFilterStore.shared.filter(id) {
                SmartFilterPage(filter: filter, notes: notes, selection: $selection) { remove($0) }
                    .id(filter.id)
            } else {
                // Deleted on another device.
                EmptyStateView(title: "Smart Filter Deleted", message: "This smart filter is gone.", systemImage: "line.3.horizontal.decrease")
            }
        case .search:
            searchPage
        case .archive:
            archive
        case .trash:
            trash
        case .settings:
            SettingsView(isEmbedded: true)
                .environment(\.openListPage, { go($0) })
        case .voices:
            VoicesView()
        case .acknowledgements:
            AcknowledgementsView()
        case .calendarAccount:
            CalendarAccountView()
        case .taskAccount(let id):
            CalendarAccountView(account: id)
        }
    }

    /// The bowls with the smart filters and the Archive row (owner revision 13: no switch; the open to-dos are a place
    /// of their own). Archive and Recently Deleted are pages pushed from here.
    private var bowlsList: some View {
        BowlsPlace(
            notes: notes, projects: projects, order: bowlOrder,
            // Phone: the Inbox is no tab but the first row here (an iPad's sidebar has its own row).
            showsInbox: !usesSystemBars,
            onOpen: { go($0) },
            onNewBowl: { showNewProject = true },
            onRename: { project in
                projectName = project.name
                renamingProject = project
            },
            onDelete: { deletingProject = $0 },
            onSelect: { project in
                go(.project(project.id))
                Task { withAnimation(.snappy) { isSelecting = true } }
            },
            onAsk: { askAbout(Projects.key($0)) },
            onNewSmartFilter: { smartFilterDraft = .new(from: SmartFilterCriteria()) },
            onEditFilter: { smartFilterDraft = .edit($0) },
            onRenameFilter: { filter in
                filterName = filter.name
                renamingFilter = filter
            },
            onDeleteFilter: { deletingFilter = $0 }
        )
    }


    /// Search & Ask, one page with the chat (owner, 2026-12-01, design A): the field on top, below it the empty Search
    /// ("Recent", "Try Asking", the tags), the results with the answer card above them, the conversation (Open Chat) or
    /// All Chats. What is found opens from it, and going back returns to it.
    private var searchPage: some View {
        let tags = TagToken.counts(notes.filter { !$0.isDeleted })
        let nav = chatNavigation
        let text = nav.fieldAsks ? $question : $search
        return SearchPane(
            text: text, tokens: $tagTokens, kind: $searchKind, scope: $searchScope,
            bowls: HomeList.bowls(projects, notes: notes, order: bowlOrder),
            allBowls: projects,
            tags: tags,
            asks: nav.fieldAsks,
            showsKinds: !nav.showsList,
            continuesChat: nav.askTarget != .newChat,
            followsUp: nav.followsUp,
            canAsk: SearchAsk.question(text.wrappedValue) != nil && ChatService.shared.thinking == nil && !nav.showsList,
            onAsk: { ask(text.wrappedValue) },
            onSubmit: { keepSearch() },
            onStopAsking: { withAnimation(.snappy) { nav.followUp(false) } },
            focusRequest: searchFocusRequest,
            usesSystemField: usesSystemBars
        ) {
            if nav.showsList {
                AllChatsList(threads: chatThreads, projects: projects, openID: nav.openID) { thread in
                    withAnimation(.snappy) { nav.openFromList(thread.id) }
                    showScopeOfOpenChat()
                } onDeleted: { id in
                    if nav.openID == id { nav.closeAnswer() }
                }
            } else if nav.showsConversation {
                SearchConversation(
                    thread: stock.thread(nav.openID), notes: notes, onOpen: { openNote($0) },
                    onAllChats: {
                        withAnimation(.snappy) {
                            nav.showsConversation = false
                            nav.showsList = true
                        }
                    },
                    onDismissKeyboard: { dismissKeyboard() }
                ) {
                    searchHome(tags: tags, showsCard: false)
                }
            } else if hasQuery || (nav.sourcesOnly && cardThread != nil) {
                searchResults
            } else {
                searchHome(tags: tags, showsCard: true)
            }
        }
        // iPad: the system's search field at the top of the list column, the tags as its tokens.
        .modifier(SystemSearchField(
            isOn: usesSystemBars, text: text, tokens: nav.fieldAsks ? .constant([]) : $tagTokens, focused: $searchFieldFocused,
            isPresented: $searchPresented, prompt: nav.fieldAsks ? (nav.askTarget == .newChat ? "Ask Porridge…" : "Ask a follow-up…") : "Search or Ask"
        ) {
            if !nav.fieldAsks { keepSearch() }
        })
        // Typing a search on All Chats goes back to the results.
        .onChange(of: search) { _, typed in
            if nav.showsList, !typed.isEmpty { nav.showsList = false }
        }
        // iPad: the conversation or All Chats takes the column; a search still presented (its field emptied for asking)
        // would obscure it and take the first tap. It ends; a tap into the field (or Follow-up) presents it again.
        .onChange(of: nav.showsConversation) { _, shows in
            if shows, usesSystemBars, !searchFieldFocused { searchPresented = false }
        }
        .onChange(of: nav.showsList) { _, shows in
            if shows, usesSystemBars { searchFieldFocused = false; searchPresented = false }
        }
    }

    /// The chat on Search's card: the open one, while the results (not the conversation or All Chats) show.
    private var cardThread: ChatThread? {
        guard !chatNavigation.showsConversation, !chatNavigation.showsList else { return nil }
        return stock.thread(chatNavigation.openID)
    }

    /// The card waits as one line while the field holds another search than its question's (`SearchAsk.cardWaits`).
    private var cardWaits: Bool {
        SearchAsk.cardWaits(cardSearch: chatNavigation.cardSearch, search: search)
    }

    @ViewBuilder
    private func answerCard(_ thread: ChatThread) -> some View {
        let nav = chatNavigation
        if cardWaits {
            SearchAnswerLine(thread: thread) {
                withAnimation(.snappy) { nav.showAnswer(for: search) }
            }
        } else {
            fullAnswerCard(thread)
        }
    }

    private func fullAnswerCard(_ thread: ChatThread) -> some View {
        let nav = chatNavigation
        return SearchAnswerCard(
            thread: thread, notes: notes, projects: projects, sourcesOnly: nav.sourcesOnly, followsUp: nav.followsUp,
            onOpen: { openNote($0) },
            onFollowUp: {
                withAnimation(.snappy) { nav.followUp(!nav.followsUp) }
                if nav.followsUp {
                    searchFocusRequest += 1
                    // iPad: the system's search field takes the keyboard.
                    if usesSystemBars { Task { searchFieldFocused = true } }
                }
            },
            onSources: { withAnimation(.snappy) { nav.toggleSources() } },
            onOpenChat: { withAnimation(.snappy) { nav.openConversation(thread.id) } },
            onClose: { withAnimation(.snappy) { nav.closeAnswer() } }
        )
    }

    /// The empty Search (and a new chat's start): "Recent", "Try Asking", the tags; above them the answer card.
    private func searchHome(tags: [(key: String, name: String, count: Int)], showsCard: Bool) -> some View {
        let nav = chatNavigation
        let recent = SearchAsk.recent(searches: recentSearches, chats: chatThreads.map { ($0.id, $0.updatedAt) })
        return SearchHome(
            recent: recent, threads: chatThreads, projects: projects, tags: tags,
            onSearch: { line in
                withAnimation(.snappy) { nav.back() }
                let parsed = SearchAsk.RecentSearches.parse(line, known: tags.map(\.name))
                tagTokens = parsed.tags.map { TagToken(name: $0) }
                search = parsed.text
            },
            onChat: { id in
                withAnimation(.snappy) { nav.openConversation(id) }
                showScopeOfOpenChat()
            },
            onAllChats: {
                withAnimation(.snappy) {
                    nav.showsConversation = false
                    nav.showsList = true
                }
            },
            onClearSearches: {
                SearchAsk.RecentSearches.clear()
                recentSearches = []
            },
            onExample: { ask($0) },
            onTag: { name in
                withAnimation(.snappy) { nav.back() }
                tagTokens.append(TagToken(name: name))
                search = ""
            },
            onDismissKeyboard: { dismissKeyboard() }
        ) {
            if showsCard, let thread = cardThread { answerCard(thread) }
        }
    }

    /// What is searched for is kept as a recent search (Return in the field, or a result opened from it).
    private func keepSearch() {
        SearchAsk.RecentSearches.add(search, tags: tagTokens.map(\.name))
        recentSearches = SearchAsk.RecentSearches.dated()
    }

    /// ✦ AI › Ask About This Bowl on an entry, or the bowl's ⋯: Search with the bowl's chip and its last chat in the
    /// conversation (a new chat's start when there is none).
    private func askAbout(_ bowl: String) {
        selection = nil
        searchScope = SearchAsk.Scope(chatKey: bowl)
        chatNavigation.open(from: bowl, threads: chatThreads)
        showChatPage()
    }

    /// "✦ Ask" (or a Try Asking line): the only way to the model (owner, 2026-12-01: typing never asks, nor does
    /// Return). A new chat about the search's scope, or the open one on Follow-up and in the conversation; the answer
    /// comes on the card above the results (in the conversation, below the last question). The search text stays.
    private func ask(_ text: String) {
        guard let words = SearchAsk.question(text), ChatService.shared.thinking == nil else { return }
        dismissKeyboard()
        let thread: ChatThread
        switch chatNavigation.askTarget {
        case .continueChat(let id):
            guard let open = stock.thread(id) else { return }
            // The chip holds from this question on (earlier answers keep their sources).
            if open.projectID != searchScope.chatKey {
                open.projectID = searchScope.chatKey
                try? context.save()
            }
            thread = open
        case .newChat:
            thread = ChatService.startChat(about: searchScope, in: context)
        }
        if chatNavigation.fieldAsks { question = "" }
        withAnimation(.snappy) { chatNavigation.asked(in: thread.id, search: search) }
        let (all, bowls) = (notes, projects)
        Task { await ChatService.shared.ask(words, in: thread, notes: all, projects: bowls, context: context) }
    }

    /// A Go To row of the search.
    private func goTo(_ target: SearchAsk.Target) {
        keepSearch()
        switch target.destination {
        case .today: go(.today)
        case .inbox: go(.inbox)
        case .bowls: go(.bowls)
        case .openTodos: goToTodos()
        case .triage:
            go(.inbox)
            showTriage = !Inbox.notes(notes).isEmpty
        case .archive: go(.archive)
        case .trash: go(.trash)
        case .settings: go(.settings)
        case .allChats:
            chatNavigation.showsConversation = false
            chatNavigation.showsList = true
            showChatPage()
        case .smartFilter(let id): go(.smartFilter(id))
        case .bowl(let id): go(.project(id))
        }
    }

    /// Every open to-do: the place To-dos (owner revision 13; on a phone its own tab since the owner revision of
    /// 2026-11-27). Search's Go To, the hint about overdue to-dos, the quick action and the widgets come here.
    private func goToTodos() {
        go(.todos)
    }

    /// The hint of the day was tapped: what it is about opens.
    private func openHint(_ hint: DailyHint) {
        switch hint.kind {
        case .meetingTodos: if let id = hint.noteID { openNote(id) }
        case .overdue: goToTodos()
        case .inbox: go(.inbox)
        }
    }

    private func endSelecting() {
        withAnimation(.snappy) {
            isSelecting = false
            chosen = []
        }
    }

    /// The archive: archived bowls only. Notes are never archived.
    private var archive: some View {
        let folders = HomeList.archivedProjects(projects)
        let contents = ProjectContent.byProject(notes, appointments: AppointmentLinks.shared.appointmentCounts())
        return List(selection: $selection) {
            if !folders.isEmpty {
                Section {
                    ForEach(folders) { project in
                        ProjectRow(
                            project: project,
                            content: contents[Projects.key(project)] ?? ProjectContent(),
                            onOpen: { go(.project(project.id)) },
                            onRename: {
                                projectName = project.name
                                renamingProject = project
                            },
                            onDelete: { deletingProject = project },
                            onAsk: { askAbout(Projects.key(project)) }
                        )
                        .lastInSection(project.id == folders.last?.id)
                    }
                } header: {
                    ListHeader(title: String(localized: "Bowls"), tint: .brandProject, isFirst: true)
                }
            }
        }
        .cardList()
        .overlay {
            if folders.isEmpty {
                EmptyStateView(
                    title: "Nothing Archived",
                    message: "Archive a bowl from its ⋯ menu, with a swipe or a long press.",
                    systemImage: "archivebox"
                )
            }
        }
    }

    private var trash: some View {
        let deleted = NoteStore.trashed(notes)
        return List(selection: $selection) {
            if !deleted.isEmpty {
                Section {
                    ForEach(deleted) { note in
                        NoteListRow(note: note) { remove(note) }
                            .lastInSection(note.id == deleted.last?.id)
                    }
                } header: {
                    Text("Notes are deleted after \(NoteStore.trashDays) days.")
                        .font(.footnote)
                        .textCase(nil)
                }
            }
        }
        .cardList()
        .overlay {
            if deleted.isEmpty {
                EmptyStateView(title: "Nothing Deleted", message: "Deleted notes stay here for \(NoteStore.trashDays) days.", systemImage: "trash")
            }
        }
    }

    /// The results of Search & Ask, in the order of `SearchAsk`: the answer card when one was asked for, the places,
    /// smart filters and bowls that fit ("Go To"), then the entries by date (open to-dos by when they are due). With
    /// the card's "N Sources" chosen, exactly the answer's sources (no Go To).
    private var searchResults: some View {
        let card = cardThread
        let sourcesOnly = chatNavigation.sourcesOnly && card != nil && !cardWaits
        let sources = card.flatMap { thread in
            NoteStock.shared?.chatEntries(of: thread.id).last { $0.role == .assistant }?.sources
        } ?? []
        let found = sourcesOnly ? SearchAsk.sourceEntries(notes, sources: sources) : foundNotes
        let question = sourcesOnly ? nil : SearchAsk.question(search)
        let targets = question == nil ? [] : SearchAsk.goTo(
            search, in: SearchAsk.targets(bowls: projects, filters: SmartFilterStore.shared.filters, notes: notes)
        )
        let grouped = searchKind == .todos && !sourcesOnly
            ? Todos.dueGroups(found).map { (title: $0.title, label: String($0.title.prefix(1)), notes: $0.notes) }
            : SearchAsk.dateGroups(found)
        return List {
            if let card {
                Section {
                    answerCard(card)
                        .listRowInsets(EdgeInsets(top: Space.s, leading: Space.pageMargin, bottom: Space.s, trailing: Space.pageMargin))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }
            if !targets.isEmpty {
                Section {
                    ForEach(targets) { target in
                        Button { goTo(target) } label: {
                            SearchAskRow(title: target.title, subtitle: target.subtitle, systemImage: target.symbol, tint: tint(of: target))
                        }
                        .buttonStyle(.plain)
                        .cardListRow()
                        .lastInSection(target.id == targets.last?.id)
                        .accessibilityIdentifier("GoTo")
                    }
                } header: {
                    ListHeader(title: String(localized: "Go To"), tint: .brandNavy, isFirst: card == nil)
                }
            }
            ForEach(grouped, id: \.title) { group in
                Section {
                    ForEach(group.notes) { note in
                        Button {
                            keepSearch()
                            openNote(note.id)
                        } label: {
                            NoteRow(note: note, stage: processing.stages[note.id])
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .cardListRow()
                        .lastInSection(note.id == group.notes.last?.id)
                    }
                } header: {
                    ListHeader(title: group.title, tint: .brandSky, isFirst: card == nil && targets.isEmpty && group.title == grouped.first?.title)
                }
            }
            if found.isEmpty, question != nil {
                Section {
                    Text("No entries contain “\(search.trimmingCharacters(in: .whitespaces))”.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                        // iPad: in line with the rows above (20 pt in), and no line under it as under a last row.
                        .listRowInsets(usesSystemBars ? EdgeInsets(top: Space.rowVertical, leading: Space.pageMargin, bottom: Space.rowVertical, trailing: Space.pageMargin) : nil)
                        .listRowSeparator(usesSystemBars ? .hidden : .automatic)
                }
            }
        }
        .cardList()
        // iPad: a scroll of the results lets go of the keyboard at once (the docked keyboard covers half the column).
        .scrollDismissesKeyboard(usesSystemBars ? .immediately : .interactively)
        .overlay {
            if found.isEmpty, question == nil, card == nil {
                // Only tags or a kind chosen, and nothing fits (with typed text the line under the results says so).
                let tags = tagTokens.map { "#" + $0.name }.joined(separator: " ")
                EmptyStateView(
                    title: tags.isEmpty ? "No Results" : "No Results for “\(tags)”",
                    message: "Check the spelling or try a new search.",
                    systemImage: "magnifyingglass"
                )
            }
        }
        // iPad: the results end above the docked keyboard, so the last of them scrolls into view above it (the list
        // reached down under the keyboard as if it were not there: rows behind it, and a drag there was the keyboard's).
        .endsAboveKeyboard(usesSystemBars)
    }

    private func tint(of target: SearchAsk.Target) -> Color {
        switch target.destination {
        case .bowl: .brandProject
        case .smartFilter, .settings, .archive, .allChats: .brandNavy
        case .triage: .brandSky
        case .trash: .red
        case .openTodos: .brandTask
        case .today: .brandNavy
        case .inbox: .brandSky
        case .bowls: .brandProject
        }
    }


    private var hasQuery: Bool {
        !search.trimmingCharacters(in: .whitespaces).isEmpty || !tagTokens.isEmpty || searchKind != nil || searchScope != .everywhere
    }

    /// Opens a note; the list stays where it is.
    private func openNote(_ id: UUID) {
        Task {
            selection = id
        }
    }

    // MARK: - The bar

    /// The actions of the one-row bar of each page (iOS): what does not fit the row is the first row of the content (a
    /// bowl's sharing line) or in a menu (a bowl's ⋯).
    @ViewBuilder
    private func listActions(_ shown: ListPage) -> some View {
        switch shown {
        case .today:
            // Today pages a day back and on; a tap on the title (another day) goes back to today. The gear (Settings,
            // pushed onto Today's stack) where the Weekly Review was (owner, 2026-12-01; before, in Search's bar).
            if usesSystemBars {
                // iPad: "Today" and the day pair are items of their own (`pageToolbar`); the sidebar has the gear.
                EmptyView()
            } else {
                todayPager
                settingsButton
            }
        case .inbox:
            if isSelecting {
                doneSelectingButton
            } else {
                let isEmpty = Inbox.notes(notes).isEmpty
                // One entry at a time, full screen: File, Skip, Delete (Done for to-dos).
                Button { showTriage = true } label: {
                    Label("Triage", systemImage: "bolt.fill")
                }
                .help("Triage")
                .disabled(isEmpty)
                .accessibilityIdentifier("InboxTriage")
                // Several entries of the Inbox at once: into a bowl, done, their kind or sender, merged.
                Button { withAnimation(.snappy) { isSelecting = true } } label: {
                    Label("Select", systemImage: "checkmark.circle")
                }
                .help("Select")
                .disabled(isEmpty)
            }
        case .bowls:
            // Recently Deleted (owner revision 10) and Sort Bowls By.
            trashButton
            bowlSortMenu
        case .todos:
            // No own "+ To-do" (owner, round 9): a new to-do comes from the tab bar's round button, New To-do here
            // (owner, 2026-11-28), on a phone, from "+" › To-do (the blue toolbar item) on an iPad, or File › New To-do
            // ⇧⌘N. Select as in the Inbox: several to-dos at once
            // into a bowl, done, deleted.
            if isSelecting {
                doneSelectingButton
            } else {
                // The done to-dos (owner, 2026-11-28): a page of its own on this stack.
                Button { go(.logbook) } label: {
                    Label("Logbook", systemImage: "book.closed")
                }
                .help("Logbook")
                .accessibilityIdentifier("TodosLogbook")
                todoSortMenu
                Button { withAnimation(.snappy) { isSelecting = true } } label: {
                    Label("Select", systemImage: "checkmark.circle")
                }
                .help("Select")
                .disabled(Todos.folder(notes).isEmpty)
            }
        case .project:
            if isSelecting {
                doneSelectingButton
            } else if let project = project(on: shown) {
                // iPad: sharing the bowl as a toolbar item of its own (on a phone it is in ⋯).
                if usesSystemBars, BowlSharing.isAvailable {
                    Menu {
                        BowlShareMenuItems(project: project)
                    } label: {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    .help("Share")
                    .accessibilityIdentifier("BowlShare")
                }
                Menu {
                    BowlMenuItems(
                        project: project,
                        onSelect: { withAnimation(.snappy) { isSelecting = true } },
                        onRename: {
                            projectName = project.name
                            renamingProject = project
                        },
                        onAsk: { askAbout(Projects.key(project)) },
                        onDelete: { deletingProject = project }
                    )
                } label: {
                    Label("Bowl", systemImage: "ellipsis")
                }
                .menuStyle(.button)
                // Redrawn after the system's sharing sheet closed (its label can come back blank otherwise).
                .id(BowlShareController.shared.sheetClosings)
                .accessibilityLabel("Bowl")
                .accessibilityIdentifier("BowlMenu")
                .help("Bowl")
            }
        case .trash:
            deleteAllButton
        case .search:
            if chatNavigation.showsConversation {
                // The conversation on Search: a new chat's start (the back pill goes back to the results).
                if chatNavigation.openID != nil {
                    Button { withAnimation(.snappy) { chatNavigation.startNew() } } label: {
                        Label("New Chat", systemImage: "square.and.pencil")
                    }
                    .help("New Chat")
                    .accessibilityIdentifier("ChatNewChat")
                }
            } else if hasQuery, !chatNavigation.showsList {
                // What was searched for, kept as a smart filter.
                Button {
                    let kind: SmartFilterKind? = switch searchKind {
                    case .todos?: .openTodos
                    case .meetings?: .meetings
                    case .notes?: .notes
                    case .links?: .links
                    case .images?: .images
                    case .files?: .files
                    case nil: nil
                    }
                    smartFilterDraft = .new(from: SmartFilterCriteria.fromSearch(text: search, tags: tagTokens.map(\.name), kind: kind))
                } label: {
                    Label("Save as Smart Filter", systemImage: "line.3.horizontal.decrease.circle")
                }
                .help("Save as Smart Filter")
                .accessibilityIdentifier("SaveAsSmartFilter")
            }
        case .smartFilter(let id):
            if let filter = SmartFilterStore.shared.filter(id) {
                Menu {
                    Button { smartFilterDraft = .edit(filter) } label: { Label("Edit…", systemImage: "slider.horizontal.3") }
                    Button {
                        filterName = filter.name
                        renamingFilter = filter
                    } label: { Label("Rename", systemImage: "pencil") }
                    Divider()
                    Button(role: .destructive) { deletingFilter = filter } label: { Label("Delete", systemImage: "trash") }
                } label: {
                    Label("Smart Filter", systemImage: "ellipsis")
                }
                .menuStyle(.button)
            }
        case .archive, .logbook, .settings, .voices, .acknowledgements, .calendarAccount, .taskAccount:
            EmptyView()
        }
    }

    /// What the menu bar's commands do (`PlaceCommands`): the same actions as the bars and the Add sheet.
    private var commandActions: PlaceCommandActions {
        let open = selectedNote
        return PlaceCommandActions(
            newNote: { addFromKeyboard(todo: false) },
            newTodo: { addFromKeyboard(todo: true) },
            recordMeeting: { showCalendar = true },
            search: {
                go(.search)
                chatNavigation.showResults()
                // iPad: the system's search field takes the keyboard.
                if usesSystemBars { Task { searchFieldFocused = true } }
            },
            showPlace: { shown in
                if shown.isPageOnPhone, !usesSystemBars {
                    // Phone: the Inbox is the page on Bowls' stack, no tab of its own.
                    go(shown.root)
                } else {
                    if place != shown { place = shown }
                    // ⌘1: back to today and its week, as a press on the tab or the sidebar's row.
                    if shown == .today { returnToToday(via: "command") }
                }
            },
            showChat: { showChatPage() },
            settings: { go(.settings) },
            deleteEntry: open.flatMap { note in
                note.modelContext == nil || note.isDeleted ? nil : { remove(note) }
            },
            toggleSidebar: usesSystemBars ? {
                columnVisibility = columnVisibility == .all ? .doubleColumn : .all
            } : nil,
            sidebarShown: usesSystemBars && columnVisibility == .all
        )
    }

    /// ⌘N, ⇧⌘N: a new note or to-do opens (without focus, a tap into the title types); a search field that had the
    /// keyboard lets go.
    private func addFromKeyboard(todo: Bool) {
        addInto = nil
        searchFieldFocused = false
        addNote(todo: todo)
        typedDraftID = draft?.id
    }

    /// "+" of the tab bar: the Add sheet, into the open bowl, else the Inbox. A long press makes a note at once (the
    /// tap that ends the press opens nothing).
    private func tapAdd() {
        if plusLongPressed {
            plusLongPressed = false
            return
        }
        openAdd()
    }

    /// The round button right of the tab bar: what it does here (`TabBarAction`). "+" opens the Add sheet; on a note
    /// being edited it starts or stops that note's dictation, the same as the editor bar's mic. The tap that ends a
    /// long press on "+" does nothing, also when the new note it made already records.
    private func tapTabBarButton() {
        if plusLongPressed {
            plusLongPressed = false
            return
        }
        switch TabBarAction.for(tabBarSituation) {
        case .add: openAdd()
        case .newTodo:
            // As the Add sheet's To-do: into the Inbox (To-dos is no bowl), opened without the keyboard.
            addInto = nil
            addTyped(todo: true)
        case .recordMeeting(let appointment):
            // As the appointment row's Record Meeting.
            guard !showRecorder else { return }
            startRecording(for: appointment)
        case .record, .stopRecording: recordSlot.perform()
        case .polishing, .hidden: break
        }
    }

    /// Where one is, for the round button (`TabBarAction.for`): choosing several, the open note's dictation, the page in
    /// front of the tab's stack (an entry's page over it counts as no place of its own).
    private var tabBarSituation: TabBarSituation {
        let shown = page
        let meeting: CalendarAppointment? = shown == .today && TodayCalendar.shared.status == .granted
            ? TabBarMeeting.pick(TodayCalendar.shared.appointments, now: tabBarNow) : nil
        let place = TabBarPlace.of(
            page: shown, entryInFront: currentPath.last?.isPage == false, showsToday: todayDay == nil,
            meeting: meeting
        )
        return TabBarSituation(place: place, note: recordSlot.situation.note, isSelecting: isSelecting)
    }

    private func longPressAdd() {
        plusLongPressed = true
        addInto = nil
        addNote()
        // The tap that ends the press may land outside the button: the flag does not outlive it.
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            plusLongPressed = false
        }
    }

    /// "+" where there is no tab bar (iPad of regular width): the last toolbar item of every page in the list column,
    /// the one prominent action (sky), never in the entry column; while choosing several it gives way to Done. It opens
    /// the Add sheet as a popover at the button; a long press makes a note at once. On a phone "+" is the middle of the
    /// tab bar.
    @ViewBuilder
    private func barAddButton(_ shown: ListPage) -> some View {
        if usesSystemBars, !(isSelecting && (shown == .inbox || shown == .todos || shown.isProject)) {
            Button { tapAdd() } label: {
                Label("Add", systemImage: "plus")
                    .fontWeight(.semibold)
            }
            .prominentToolbarButton(tint: .brandSky)
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in longPressAdd() })
            .help("Add")
            .accessibilityIdentifier("PlaceAdd")
            .accessibilityAction(named: "New Note") { addNote() }
            // Only the page in front presents it (pages below on the stack keep their items).
            .popover(isPresented: Binding(get: { showAddPopover && shown == page }, set: { if !$0 { showAddPopover = false } })) {
                addSheet(inPopover: true)
            }
        }
    }

    /// Recently Deleted (owner revision 10: the trash pill in the Bowls bar, before the Deleted side of the
    /// switch): a page pushed onto the Bowls stack. When something is in it the symbol is filled.
    private var trashButton: some View {
        let hasDeleted = notes.contains(where: \.isDeleted)
        return Button { go(.trash) } label: {
            Label("Recently Deleted", systemImage: hasDeleted ? "trash.fill" : "trash")
        }
        .help("Recently Deleted")
        .accessibilityLabel("Recently Deleted")
        .accessibilityValue(hasDeleted ? String(localized: "Has entries") : String(localized: "Empty"))
        .accessibilityIdentifier("BowlsTrash")
    }

    /// Recently Deleted: everything in it goes for good, after asking.
    @ViewBuilder
    private var deleteAllButton: some View {
        if notes.contains(where: \.isDeleted) {
            Button(role: .destructive) { confirmEmptyTrash = true } label: {
                Label("Delete All", systemImage: "trash")
            }
            .help("Delete All")
            .accessibilityIdentifier("TrashDeleteAll")
        }
    }

    /// The gear: Settings, in Today's bar (phone and an iPad of compact width), a page pushed onto Today's stack. On
    /// an iPad of regular width the sidebar has it.
    private var settingsButton: some View {
        Button { go(.settings) } label: {
            Label("Settings", systemImage: "gearshape")
        }
        .help("Settings")
        .accessibilityLabel("Settings")
        .accessibilityIdentifier("PlaceSettings")
    }

    @ViewBuilder
    private var doneSelectingButton: some View {
        if usesSystemBars {
            Button { endSelecting() } label: {
                Text("Done").fontWeight(.semibold)
            }
        } else {
            Button { endSelecting() } label: {
                Text("Done").fontWeight(.semibold).padding(.horizontal, Space.m)
            }
            .buttonStyle(ChromePillButtonStyle(fill: .brandSky))
            .labelStyle(.titleOnly)
        }
    }

    /// Group By and Sort By of the To-dos page (owner, 2026-11-28, "todo auch mit mehr Funktionen"), on this device;
    /// the Mac has the same in the list's head.
    private var todoSortMenu: some View {
        Menu {
            Picker(selection: $todoGrouping) {
                ForEach(TodoGrouping.allCases, id: \.self) { Text($0.title).tag($0) }
            } label: {
                Label("Group By", systemImage: "rectangle.3.group")
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("TodosGroupBy")
            Picker(selection: $todoSorting) {
                ForEach(TodoSorting.allCases, id: \.self) { Text($0.title).tag($0) }
            } label: {
                Label("Sort By", systemImage: "arrow.up.arrow.down")
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("TodosSortBy")
            todoShowMenu
        } label: {
            Label("Group and Sort", systemImage: "arrow.up.arrow.down")
        }
        .menuStyle(.button)
        .accessibilityIdentifier("TodosSort")
        .help("Group and Sort")
    }

    /// Show (woday stage 4): All Bowls, Inbox Only, the pinned bowls, then the other bowls in "Other Bowl" (never an
    /// archived one). The one chosen stands as a chip under the page's search field.
    private var todoShowMenu: some View {
        let offered = TodoBowlFilter.offered(projects)
        let current = todoShow.resolved(among: projects)
        let choice = Binding(get: { current }, set: { todoShow = $0 })
        return Menu {
            Picker("Show", selection: choice) {
                Text("All Bowls").tag(TodoBowlFilter.all)
                Text("Inbox Only").tag(TodoBowlFilter.inbox)
                ForEach(offered.pinned) { bowl in
                    Text(bowl.name).tag(TodoBowlFilter.bowl(Projects.key(bowl)))
                }
            }
            .pickerStyle(.inline)
            if !offered.others.isEmpty {
                Picker(selection: choice) {
                    ForEach(offered.others) { bowl in
                        Text(bowl.name).tag(TodoBowlFilter.bowl(Projects.key(bowl)))
                    }
                } label: {
                    Label(offered.pinned.isEmpty ? "Bowl" : "Other Bowl", systemImage: "folder")
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("TodosShowBowl")
            }
        } label: {
            Label("Show", systemImage: "line.3.horizontal.decrease")
            Text(todoShow.resolved(among: projects).name(among: projects) ?? String(localized: "All Bowls"))
        }
        .accessibilityIdentifier("TodosShow")
    }

    /// Sort Bowls By as a menu in the Bowls bar (the same setting as Settings › General, on this device).
    private var bowlSortMenu: some View {
        Menu {
            Picker("Sort Bowls By", selection: $bowlOrder) {
                ForEach(HomeList.BowlOrder.allCases, id: \.self) { order in
                    Text(order.title).tag(order)
                }
            }
        } label: {
            Label("Sort Bowls By", systemImage: "arrow.up.arrow.down")
        }
        .menuStyle(.button)
        .accessibilityIdentifier("BowlSort")
        .help("Sort Bowls By")
    }

    /// The Add sheet, with "Into:" the place it was opened from; on an iPad of regular width a popover at "+".
    private func openAdd() {
        addInto = nil
        if usesSystemBars { showAddPopover = true } else { showAdd = true }
    }

    /// The Add sheet's content (a sheet on a phone, a popover on an iPad).
    private func addSheet(inPopover: Bool = false) -> some View {
        AddSheet(
            into: defaultInto, projects: projects, inPopover: inPopover,
            // iPadOS lays the popover over "+", just under the status bar (y 32 of 834 pt in landscape), and it may
            // reach down to the home indicator's safe area: the 11-inch iPad in landscape has 770 pt for the sheet of
            // about 740 pt. Both from the window only (`AddSheet.popoverRoom`), never from the popover's own frame.
            popoverBottom: windowArea.size.height > 0 ? windowArea.size.height - windowArea.bottom : 0,
            expectedPopoverTop: windowArea.top + 8
        ) { choice, into in
            pendingAdd = choice
            addInto = .some(into)
            showAdd = false
            showAddPopover = false
        }
    }

    /// Where the Add sheet puts things at first: the open bowl (not one shared with me to view only), else the Inbox.
    private var defaultInto: String? {
        guard let project = openProject, !BowlSharing.shared.isReadOnly(project.id) else { return nil }
        return Projects.key(project)
    }

    /// What the Add sheet asked for, once it is gone.
    private func runPendingAdd() {
        guard let choice = pendingAdd else { return }
        pendingAdd = nil
        switch choice {
        case .note: addTyped(todo: false)
        case .todo: addTyped(todo: true)
        case .meeting: showCalendar = true
        case .link: showAddLink = true
        case .scan: showScanner = true
        case .file: showFileImporter = true
        case .audio: showAudioImporter = true
        case .template(let template):
            if template.needsTitle {
                templateTitle = ""
                askingTemplate = template
            } else {
                addFromTemplate(template, title: "")
            }
        case .bowl:
            projectName = ""
            showNewProject = true
        case .appointment:
            // On the day Today shows (else today), into the bowl of "Into:".
            newAppointment = NewAppointment(day: page == .today ? shownDay : TodayClock.now, bowl: projectForNew)
        }
    }

    /// The Add sheet's Note or To-do: the new entry opens without focus and keyboard (owner, 2026-11-28; the
    /// keyboard covered the tab bar and its record button), a tap into the title or the text types. Where new notes
    /// record (Settings › Record New Notes Automatically) the note records instead, as before. Runs once the sheet or
    /// the popover is gone (`runPendingAdd`).
    private func addTyped(todo: Bool) {
        addNote(todo: todo)
        if !AppSettings.recordsNewNotes { typedDraftID = draft?.id }
    }

    /// The day picker of Today as a pill at the right of the bar (phone), where ‹ › stood (owner, 2026-11-29). The day
    /// is view state (nil is today).
    private var todayPager: some View {
        todayDayPickerButton(inPill: true)
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .font(.body.weight(.semibold))
            .foregroundStyle(listTint(.today).readable)
            .background(listTint(.today).readable.opacity(0.14), in: Capsule())
    }

    /// "Choose Day": a calendar (`TodayDayPicker`) in a popover (iPad) or a sheet of medium height (iPhone); a day
    /// chosen shows that day and its week, "Today" goes back to today.
    private func todayDayPickerButton(inPill: Bool) -> some View {
        Button { choosingDay = true } label: {
            Label("Choose Day", systemImage: "calendar")
                .frame(minWidth: inPill ? 52 : nil, minHeight: inPill ? 36 : nil)
                .contentShape(Rectangle())
        }
        .help("Choose Day")
        .accessibilityValue(TodayDay.fullDate(shownDay))
        .accessibilityIdentifier("TodayChooseDay")
        .popover(isPresented: $choosingDay) {
            TodayDayPicker(day: shownDay) { day in
                choosingDay = false
                // Without an animation of the whole list (the strip slides to the day's week itself). "Today" is a
                // press on Today like the tab's.
                if let day, !TodayDay.isToday(day) {
                    todayDay = day
                } else if day == nil {
                    returnToToday(via: "picker")
                } else {
                    todayDay = nil
                }
            }
            .presentationCompactAdaptation(.sheet)
            .presentationDetents([.medium, .large])
        }
    }

    private var shownDay: Date { todayDay ?? TodayCalendar.shared.today }

    // MARK: - Content of the list

    /// The project shown, if any (it may have been deleted on another device).
    private var openProject: NoteFolder? {
        project(on: page)
    }

    private func project(on shown: ListPage) -> NoteFolder? {
        guard case .project(let id) = shown else { return nil }
        return projects.first { $0.id == id }
    }

    /// The head of a page (`PageKind`): its title, the symbol in the colored square before it and the square's color.
    /// The pages named after what they show get the name here.
    private func pageHead(_ shown: ListPage) -> PageKind.Head {
        switch shown {
        case .today: shown.kind.head(name: todayDay.map { TodayDay.title($0) })
        case .project: shown.kind.head(name: project(on: shown)?.name, missingBowlTint: .sky)
        case .smartFilter(let id): shown.kind.head(name: SmartFilterStore.shared.filter(id)?.name)
        case .taskAccount(let id): shown.kind.head(name: TaskSyncCoordinator.shared.account(id)?.name)
        case .search where chatNavigation.showsList: shown.kind.head(name: String(localized: "All Chats"))
        case .search where chatNavigation.showsConversation: shown.kind.head(name: String(localized: "Chat"))
        default: shown.kind.head()
        }
    }

    private func listTitle(_ shown: ListPage) -> String { pageHead(shown).title }

    /// Color of the square in front of the title.
    private func listTint(_ shown: ListPage) -> Color { Color(pageHead(shown).tint) }

    /// The back pill of the bar: on every page above the place's own, the phone's Inbox page included. On Search it
    /// steps back from the conversation and All Chats to the results (to All Chats when the conversation was picked
    /// there; the chat stays on the card).
    private func barBack(_ shown: ListPage) -> (() -> Void)? {
        if shown == .search, chatNavigation.canGoBack {
            return { withAnimation(.snappy) { chatNavigation.back() } }
        }
        guard Place(root: shown) == nil || (shown == .inbox && !usesSystemBars) else { return nil }
        return { if !currentPath.isEmpty { paths[activeStack]?.removeLast() } }
    }

    /// Symbol in the colored square in front of the title (the list icon of Things).
    private func listIcon(_ shown: ListPage) -> String { shown.kind.symbol }

    /// What the search finds among the notes, those in archived bowls included.
    private var foundNotes: [Note] {
        // The index knows the words of every passage (transcripts included) without decoding anything.
        _ = NoteIndex.shared.version
        let indexed = search.isEmpty ? nil : NoteIndex.shared.noteIDs(matching: search)
        return SearchAsk.entries(
            notes, query: search, tags: tagTokens.map(\.name), kind: searchKind.map { kind in { kind.matches($0) } },
            scope: searchScope, indexMatches: indexed
        )
    }

    // MARK: - Actions

    /// Saves the link from the dialog and opens it.
    private func addLink() {
        guard let address = LinkImport.webAddress(from: linkText) else { return }
        linkText = ""
        let note = LinkImport.add(address, context: context, processing: processing)
        // In a project the new link goes into it.
        if let project = projectForNew {
            note.projectIDs = [project]
            try? context.save()
        }
        selection = note.id
    }

    /// An imported recording opens, as a new one does; in a project it goes into it.
    private func importAudio(_ result: Result<URL, Error>) {
        do {
            let note = try NoteStore.importAudio(from: result.get(), context: context, processing: processing)
            if let project = projectForNew {
                note.projectIDs = [project]
                try? context.save()
            }
            selection = note.id
        } catch {
            audioImportError = error.localizedDescription
        }
    }

    private var shareProjects: [ShareInbox.Project] {
        ShareImport.offeredBowls(projects)
    }

    /// Files picked or dropped: each becomes a file (audio a recording), the first is opened at once.
    private func addFiles(_ urls: [URL]) {
        guard let note = ShareImport.add(files: urls, project: projectForNew, context: context, processing: processing) else { return }
        selection = note.id
    }

    /// The bowl new things go into: the Add sheet's "Into:", else the one that is open (not one shared with me to
    /// view only: then the Inbox).
    private var projectForNew: String? {
        if let addInto { return addInto }
        return defaultInto
    }

    /// A new note, or a to-do: the same note with a done state, made the same way.
    private func addNote(todo: Bool = false) {
        let note = Note()
        note.source = .note
        if todo { note.todoState = .open }
        // In a project the new note goes into it.
        if let project = projectForNew {
            note.projectIDs = [project]
        }
        draft = note
        selection = note.id
    }

    /// A new note for an appointment (named after it) or a new to-do for it (due on its day, opened to type as a
    /// to-do from Add is, never recording): linked to it and in its bowl, else the one open
    /// (`AppointmentLinks.newEntry`).
    private func addNote(for appointment: CalendarAppointment, todo: Bool = false) {
        let note = AppointmentLinks.shared.newEntry(for: appointment, todo: todo, fallbackBowl: projectForNew)
        draft = note
        selection = note.id
        if todo { typedDraftID = note.id }
    }

    /// A note or to-do made from a template, opened at once. Into the template's bowl, else the bowl chosen.
    private func addFromTemplate(_ template: NoteTemplate, title: String) {
        let note = NoteTemplates.create(from: template, title: title, fallbackBowl: projectForNew, in: context)
        selection = note.id
    }

    /// Opens the entry an entry link asked for, when this device has it. On a cold start the link comes before the
    /// entries are loaded: it waits until they are (`onChange` of the notes), and is not thrown away.
    private func openRequestedEntry() {
        guard let id = EntryLinkRouter.waiting, notes.contains(where: { $0.id == id }) else { return }
        _ = EntryLinkRouter.take()
        // Straight away, not in a later task: the tab's stack takes the entry in the same update.
        selection = id
    }

    private func runQuickAction() {
        guard let (action, fromLink) = QuickActionCenter.takeRequest() else { return }
        addInto = nil
        if action == .startMeeting, fromLink {
            if !showRecorder { confirmLinkMeeting = true }
            return
        }
        switch action {
        case .newNote:
            addNote()
        case .startMeeting:
            // Taken (and so cleared) first: a Record tapped while recording must not start a later meeting.
            let pending = MeetingAlertScheduler.shared.takePendingRecord()
            guard !showRecorder else { return }
            showCalendar = false
            // Record from the alert before a meeting: the recording is made for its appointment.
            if let event = pending {
                startRecording(for: event)
            } else {
                startRecording(titled: nil)
            }
        case .openToday:
            selection = nil
            go(.today)
        case .openInbox:
            selection = nil
            go(.inbox)
        case .openBowls:
            selection = nil
            go(.bowls)
        case .openChat:
            selection = nil
            showChatPage()
        case .openTodos:
            selection = nil
            goToTodos()
        case .search(let query):
            selection = nil
            go(.search)
            chatNavigation.showResults()
            search = query
        case .openNote(let id):
            openNote(id)
        }
    }

    /// Records a meeting for a calendar appointment: the note gets its title.
    private func startRecording(for event: CalendarAppointment) {
        startRecording(titled: event.title)
        appointment = event
    }

    /// Opens the recorder once the sheet with the appointments is gone.
    private func startRecording(titled title: String?) {
        appointmentTitle = title
        appointment = nil
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            showRecorder = true
        }
    }

    /// A recorded meeting becomes a note that is transcribed with speakers.
    private func addRecording(from result: RecordingResult, speakerNames: [String], live: LiveTranscript, written: [RecordingNote]) {
        let note = Note()
        note.source = .meeting
        note.title = appointmentTitle ?? Note.defaultMeetingTitle(for: note.createdAt)
        note.titleIsCustom = appointmentTitle != nil
        appointmentTitle = nil
        if let appointment {
            MeetingLinks.remember(appointment, for: note.id)
            AppointmentLinks.shared.linkMeeting(note, to: appointment, in: context)
        }
        appointment = nil
        note.statusRaw = ProcessingStatus.recorded.rawValue
        note.audioFileName = result.fileName
        note.duration = result.duration
        note.channelCount = result.channelCount
        note.inputName = result.inputName
        note.text = RecordingNote.markdown(written)
        if result.isSplitStereo {
            note.speakerMode = .channels
            note.speakers = [
                Speaker(id: SpeakerAssigner.leftChannelID, name: speakerNames[0], colorIndex: 0),
                Speaker(id: SpeakerAssigner.rightChannelID, name: speakerNames[1], colorIndex: 1),
            ]
        }
        // Shown until the final transcript with speakers is ready.
        live.store(in: note, duration: result.duration)
        insertAndProcess(note)
    }

    /// A recorded meeting: stored, opened and transcribed.
    private func insertAndProcess(_ note: Note) {
        if let project = projectForNew { note.projectIDs = Projects.assigned(project) }
        context.insert(note)
        try? context.save()
        draft = nil
        selection = note.id
        processing.enqueue(.transcript(note.id))
    }

    /// Moves a note to the trash, or deletes it for good when it already is there.
    private func remove(_ note: Note) {
        if note.isDeleted {
            deletingNow = note
        } else {
            if selection == note.id { selection = nil }
            Undoable.trash([note], in: context)
        }
    }

    /// Puts the keyboard away, whichever field has it.
    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    /// Closes the open note (after it was deleted or recovered).
    private func close(_ note: Note) {
        selection = nil
    }

    /// Notes left empty by earlier versions (no title, text or recording) are not worth keeping.
}

/// iPad: the window's whole size and the safe-area insets at its top and bottom (`NotesView.windowArea`).
struct WindowArea: Equatable {
    var size: CGSize = .zero
    var top: CGFloat = 0
    var bottom: CGFloat = 0
}

/// The Add sheet's New Appointment, until its form is gone.
struct NewAppointment: Identifiable {
    let id = UUID()
    let day: Date
    let bowl: String?
}
