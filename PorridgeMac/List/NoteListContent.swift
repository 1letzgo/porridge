import Foundation

/// An entry of the middle column: a note, or a bowl (the Bowls place, the archive).
enum ListItem: Hashable {
    case note(UUID)
    case project(UUID)
    /// An appointment of the day (Today), by `CalendarAppointment.key`.
    case appointment(String)
    /// A fixed row that leads somewhere (the Bowls place's smart filters, Archive and Recently Deleted).
    case link(ListLink)
    /// An empty day of the agenda while a to-do is dragged (woday stage 5): a dashed place to drop on, by its
    /// section's id.
    case daySlot(String)
    /// The head of today's card ("From Yesterday 2" with Hide; `TodayPlan.Card`).
    case todayCardHead
    /// The buttons of today's card: Move to Today / Move to Tomorrow, Pick a Day / Other Day.
    case todayCardActions
    /// The free time after a row of Today's timeline (`TimelineTrack`): by the id of the item before it, in minutes.
    case timelineGap(String)
}

/// The time column of a row of Today's timeline.
struct TimelineSlot: Hashable {
    /// "10:00", "All Day"; empty for an entry under its appointment (the column stays, so it lines up).
    var time: String
    var isOver = false
    var isRunning = false
    /// The Record button at the appointment running or next (`TodayPlan.recordKey`).
    var isRecordable = false
    /// The bar beside the time and its lines to the bars above and below (`TimelineTrack`); nil for an all-day one.
    var bar: TimelineTrack.Bar?

    /// The width of the time column ("10:00", "All Day").
    static let columnWidth: CGFloat = 52
}

/// A row of the To-dos agenda (woday stage 4; the To-dos page grouped by Due Date, a bowl's To-dos filter): the day
/// column, its words on the first row of a block only, in place of the kind's icon (E5).
struct AgendaSlot: Hashable {
    enum Tone: Hashable { case late, today, plain, quiet }

    var title: String?
    var detail: String?
    var tone: Tone = .plain
    /// The footer says the due day (Overdue, Later); elsewhere the column says it.
    var showsDueDay = false
    /// A to-do in no bowl says "Inbox" (All Bowls); with a bowl filter or in a bowl the footer names no place.
    var namesInbox = false
    /// The column is drawn (a list of `minListWidth` and more); narrower, the block has a head instead.
    var showsColumn = true

    /// The width of the day column ("Tomorrow", "Overdue").
    static let columnWidth: CGFloat = 74
    /// Below this width of the list the column gives way to a head over each block.
    static let minListWidth: CGFloat = 320
}

/// Where a fixed row of the list leads.
enum ListLink: Hashable {
    case archive, trash, newSmartFilter, newBowl
    case smartFilter(UUID)
    /// The Logbook's last row: the next `Todos.logbookPage` older done to-dos; how many are not shown yet.
    case showMoreLogbook(Int)
    /// A round done of a repeating to-do in the Logbook (`TodoDoneLog`): the to-do and when. A click opens the to-do;
    /// the round itself cannot be changed.
    case logbookRound(UUID, Date)
    /// Today's card: "And 4 More" (how many are not shown yet).
    case todayCardMore(Int)
    /// "Captured Today": "Show All 12".
    case showAllCaptured(Int)
}

/// A section of the middle column: its header and color.
struct ListSection: Hashable {
    /// `taskStrong`: the green of small text that must read on its own (the agenda's "Today").
    enum Tint: Hashable { case sky, navy, project, link, red, task, taskStrong }
    let id: String
    let title: String
    let tint: Tint
    /// A line under the header (the trash says when notes go).
    var footnote: String?
    /// How many entries the section holds, beside its title (the to-dos folder's groups).
    var count: Int?
    /// A block of the agenda while its day column says the day: the head shows nothing (a little air between the
    /// blocks) and only VoiceOver reads it (`spoken`).
    var hidesTitle = false
    /// What VoiceOver reads for the head, when not its title and count ("Wednesday, 2 December, 1 to-do").
    var spoken: String?
}

/// What the middle column shows for a page of the sidebar: sections of notes (and archived bowls), built from
/// the library the same way the iOS lists build them.
@MainActor
enum NoteListContent {
    struct Built {
        var sections: [(ListSection, [ListItem])]
        var emptyTitle: String
        var emptyMessage: String
        var emptySymbol: String
        /// The kinds a bowl holds, for its filter; empty elsewhere.
        var kindCounts: [KindFilter: Int] = [:]
        /// The appointments of a bowl (rows of All, counted in it).
        var appointmentCount = 0
        /// The entries moved in a little under the appointment they are linked to (Today, a bowl).
        var indented: Set<UUID> = []
        /// Today's timeline: the time column of its rows.
        var slots: [ListItem: TimelineSlot] = [:]
        /// Today's card, for its head and buttons.
        var card: TodayPlan.Card?
        /// The hint about late to-dos gives way while "From Yesterday" shows them.
        var hidesOverdueHint = false
        /// The To-dos agenda: the day column of its rows.
        var agenda: [ListItem: AgendaSlot] = [:]
        /// The agenda's blocks that take a dragged to-do, by their section's id (woday stage 5, `DayDrop`).
        var dayTargets: [String: DayDrop.Target] = [:]
    }

    /// What Today shows opened: the whole card, all of Captured Today.
    struct TodayOpened: Equatable {
        var wholeCard = false
        var allCaptured = false
    }

    /// `opened`: what of Today is shown opened (`TodayOpened`). `narrow`: the list is narrower than
    /// `AgendaSlot.minListWidth`, so the agenda's blocks get heads instead of the day column. `emptyDays`: a to-do is
    /// dragged, so the agenda's empty days of the week stand as places (woday stage 5).
    static func build(for state: WindowState, library: Library, opened: TodayOpened = TodayOpened(), narrow: Bool = false,
                      emptyDays: Bool = false) -> Built {
        let notes = library.notes
        switch state.page {
        case .today:
            return today(notes, day: state.todayShownDay, opened: opened)
        case .inbox:
            // Everything in no bowl, until it is filed (owner revision 9).
            let waiting = Inbox.notes(notes)
            // No appointments, not even today's (owner): they are in Today, and once filed into a bowl in their bowl.
            return Built(
                sections: waiting.isEmpty ? [] : [(ListSection(id: "inbox", title: "", tint: .sky), waiting.map { .note($0.id) })],
                emptyTitle: "Inbox Empty", emptyMessage: "Everything is filed. Drop files, mails or links here, or press ⌘N.", emptySymbol: "tray"
            )
        case .bowls:
            return bowls(notes, library: library)
        case .todos:
            // The place To-dos, a sidebar row of its own (owner revision 13; owner revision 10 had it as the To-dos side of a segment Bowls · To-dos): exactly the groups of the search's "Open To-dos" (`Todos.folder`), only open ones (owner, 2026-11-27): a to-do ticked done leaves it with Undo and stays in its bowl or the Inbox.
            if state.showsLogbook { return logbook(notes, limit: state.logbookLimit, query: state.todoSearchText) }
            // Grouped and sorted as the head's menu says (Due Date, Bowl, Priority; per device, as on the iPhone), and
            // narrowed to what its Show says (every bowl, the Inbox only, one bowl; woday stage 4).
            let grouping = TodoGrouping.current
            let names = Dictionary(library.projects.map { (Projects.key($0), $0.name) }, uniquingKeysWith: { a, _ in a })
            let show = TodoBowlFilter.current.resolved(among: library.projects)
            let folder = Todos.folder(notes, grouping: grouping, sorting: TodoSorting.current, bowlNames: names, show: show, emptyDays: emptyDays)
            // No search of its own (owner, 2026-11-29: Search finds to-dos); the Logbook keeps its field.
            var built = Built(
                sections: [], emptyTitle: "Nothing to Do",
                emptyMessage: "Open to-dos from the inbox and every bowl show up here.", emptySymbol: "checklist"
            )
            if let agenda = folder.agenda {
                // Grouped by Due Date: the agenda with its day column.
                built.sections = agendaSections(agenda, prefix: "folder", narrow: narrow, namesInbox: show == .all, into: &built.agenda,
                                                targets: &built.dayTargets)
            } else {
                built.sections = folder.groups.enumerated().map { index, group -> (ListSection, [ListItem]) in
                    let late = Todos.isOverdueGroup(group.title, grouping: grouping)
                    return (ListSection(id: "folder-\(grouping.rawValue)-\(index)-" + group.title, title: group.title, tint: late ? .red : .task, count: group.notes.count),
                            group.notes.map { .note($0.id) })
                }
            }
            if !folder.isEmpty, folder.shown == 0, let name = show.name(among: library.projects) {
                // Show narrows the page to a bowl (or the Inbox) without an open to-do; its chip in the head lets go.
                return Built(
                    sections: [], emptyTitle: String(localized: "Nothing to Do in \(name)"),
                    emptyMessage: String(localized: "Its open to-dos show up here. Click the chip above to show every bowl."), emptySymbol: "checklist"
                )
            }
            return built
        case .project(let id):
            guard let project = library.project(id) else {
                return Built(sections: [], emptyTitle: "Bowl Deleted", emptyMessage: "This bowl is gone.", emptySymbol: "folder")
            }
            let key = Projects.key(project)
            let content = notes.filter { !$0.isDeleted && $0.projectIDs.contains(key) }
            var counts: [KindFilter: Int] = [:]
            var shown: [Note] = []
            for note in content {
                guard let kind = KindFilter.allCases.first(where: { $0.matches(note) }) else { continue }
                counts[kind, default: 0] += 1
                if state.kindFilter == nil || state.kindFilter == kind { shown.append(note) }
            }
            // One flat list without headers: pinned first, then by last change; the To-dos filter by due day.
            let sorted = Projects.ordered(shown, byDue: state.kindFilter == .todos)
            // The appointments filed into the bowl (`BowlAppointments`, one per series) are rows like the entries,
            // where the date of their occurrence puts them, with the bowl's entries linked to them moved in under
            // them (`BowlListing`, as in Today); only with All.
            let calendar = TodayCalendar.shared
            let links = AppointmentLinks.shared
            let filed = calendar.status == .granted ? links.appointments(inBowl: key, among: calendar.windowAppointments()) : []
            // The To-dos filter is the agenda of the To-dos page (woday stage 4), the bowl's done to-dos in a last
            // block "Done"; the rows name no bowl.
            if state.kindFilter == .todos {
                var agenda: [ListItem: AgendaSlot] = [:]
                var targets: [String: DayDrop.Target] = [:]
                let sections = agendaSections(Todos.agenda(sorted, includesDone: true, emptyDays: emptyDays), prefix: "bowl", narrow: narrow,
                                              namesInbox: false, into: &agenda, targets: &targets)
                var built = Built(
                    sections: sections, emptyTitle: "Nothing Here Yet",
                    emptyMessage: "Add meetings, notes and links to the bowl, or drop them on it in the sidebar.",
                    emptySymbol: "folder", kindCounts: counts, appointmentCount: filed.count
                )
                built.agenda = agenda
                built.dayTargets = targets
                return built
            }
            var items: [ListItem] = []
            var indented = Set<UUID>()
            for row in links.bowlRows(sorted, appointments: state.kindFilter == nil ? filed : []) {
                switch row {
                case .note(let note):
                    items.append(.note(note.id))
                case .appointment(let appointment, let linked):
                    items.append(.appointment(appointment.key))
                    for note in linked {
                        items.append(.note(note.id))
                        indented.insert(note.id)
                    }
                }
            }
            let sections: [(ListSection, [ListItem])] = items.isEmpty ? [] : [(ListSection(id: "bucket", title: "", tint: .sky), items)]
            return Built(
                sections: sections, emptyTitle: "Nothing Here Yet",
                emptyMessage: "Add meetings, notes and links to the bowl, or drop them on it in the sidebar.",
                emptySymbol: "folder", kindCounts: counts, appointmentCount: filed.count, indented: indented
            )
        case .smartFilter(let id):
            guard let filter = SmartFilterStore.shared.filter(id) else {
                return Built(sections: [], emptyTitle: "Smart Filter Deleted", emptyMessage: "This smart filter is gone.", emptySymbol: "line.3.horizontal.decrease")
            }
            // Only a view: the entries stay in their bowl or the Inbox.
            let found = SmartFilters.results(filter.criteria, in: notes)
            return Built(
                sections: found.isEmpty ? [] : [(ListSection(id: "smart-filter", title: "", tint: .navy), found.map { .note($0.id) })],
                emptyTitle: "Nothing Matches",
                emptyMessage: "No entry fits this smart filter right now. Edit it to change what it looks for.",
                emptySymbol: "line.3.horizontal.decrease"
            )
        case .archive:
            // Archived bowls only: notes are never archived.
            let buckets = HomeList.archivedProjects(library.projects)
            let sections: [(ListSection, [ListItem])] = buckets.isEmpty ? [] : [
                (ListSection(id: "buckets", title: "Bowls", tint: .project), buckets.map { .project($0.id) })
            ]
            return Built(
                sections: sections, emptyTitle: "Nothing Archived",
                emptyMessage: "Archive a bowl from its context menu.", emptySymbol: "archivebox"
            )
        case .trash:
            let deleted = NoteStore.trashed(notes)
            return Built(
                sections: deleted.isEmpty ? [] : [(
                    ListSection(id: "trash", title: "Recently Deleted", tint: .red, footnote: "Notes are deleted after \(NoteStore.trashDays) days."),
                    deleted.map { .note($0.id) }
                )],
                emptyTitle: "Nothing Deleted", emptyMessage: "Deleted notes stay here for \(NoteStore.trashDays) days.", emptySymbol: "trash"
            )
        case .search:
            let found = search(notes, state: state)
            let query = state.searchText.isEmpty ? state.searchTags.map { "#" + $0 }.joined(separator: " ") : state.searchText
            // The bowls and smart filters whose names fit come first (as in the results under the field), so "Q4"
            // finds the bowl "Q4 Planning" even when no entry says it.
            var places: [ListItem] = []
            if state.kindFilter == nil, state.searchTags.isEmpty, let text = SearchAsk.question(state.searchText) {
                let targets = SearchAsk.targets(bowls: library.projects, filters: SmartFilterStore.shared.filters, notes: notes, places: false)
                places = SearchAsk.goTo(text, in: targets, limit: 5).compactMap { target in
                    switch target.destination {
                    case .bowl(let id): .project(id)
                    case .smartFilter(let id): .link(.smartFilter(id))
                    default: nil
                    }
                }
            }
            let entries: [(ListSection, [ListItem])] = !state.hasSearch ? [] : state.kindFilter == .todos ? dueSections(found) : dateSections(found)
            let placeSection: [(ListSection, [ListItem])] = places.isEmpty ? [] : [(ListSection(id: "search-bowls", title: String(localized: "Bowls & Smart Filters"), tint: .project), places)]
            return Built(
                // The open to-dos by when they are due; everything else by when it changed.
                sections: placeSection + entries,
                emptyTitle: state.hasSearch ? "No Results for “\(query)”" : "Search",
                emptyMessage: state.hasSearch ? "Check the spelling or try a new search." : "Type a word to search your notes, meetings and links, or pick a tag.",
                emptySymbol: "magnifyingglass"
            )
        case .chat:
            return Built(sections: [], emptyTitle: "", emptyMessage: "", emptySymbol: "bubble.left.and.bubble.right")
        }
    }

    /// Today's plan of the day shown (`TodayPlan`), at Today's clock, with this device's cards (`TodaySettings`).
    static func todayPlan(_ notes: [Note], day: Date, opened: TodayOpened = TodayOpened()) -> TodayPlan {
        let calendar = TodayCalendar.shared
        let links = AppointmentLinks.shared
        return TodayPlan.build(
            notes: notes, appointments: calendar.appointments(on: day), status: calendar.status, day: day, now: TodayClock.now,
            linked: links.linker(among: notes),
            cards: TodaySettings.current, showsAllCaptured: opened.allCaptured
        )
    }

    /// Today (or the day paged to) as on the iPhone (`TodayPlan`): today's card on top ("From Yesterday" in the
    /// morning, "Still Open Today" in the evening), then plain headings by kind (owner, 2026-12-01: "Statt der
    /// Begrüßung lieber klassische Kategorie Überschriften für appointments und todo wenn vorhanden"): "Appointments",
    /// the timeline of the appointments, each with the entries linked to it, and the to-dos with a reminder at a time
    /// of the day (owner, 2026-12-01: "Todos mit Uhrzeit in zeitstrahl"), by their time, with a time column (no now
    /// line), every appointment a row of its own (a timeline of to-dos alone without the heading); "To-dos", the other
    /// open to-dos due (on today those due before too while the morning card is hidden); "Done Today", the to-dos
    /// done that day (owner, 2026-12-01); "Captured Today". Done to-dos show only
    /// under "Done Today", and there is no "Up Next" (owner decision of 2026-11-27): later to-dos are under To-dos and on
    /// their day.
    static func today(_ notes: [Note], day: Date, opened: TodayOpened = TodayOpened()) -> Built {
        let calendar = TodayCalendar.shared
        let isToday = TodayDay.isToday(day)
        let plan = todayPlan(notes, day: day, opened: opened)
        var sections: [(ListSection, [ListItem])] = []
        var built = Built(
            sections: [], emptyTitle: isToday ? "Nothing Today" : "Nothing on This Day",
            emptyMessage: isToday ? "Today's appointments, the to-dos due and what you capture show up here." : "The day's appointments and the to-dos due on it show up here.",
            emptySymbol: "calendar"
        )
        built.card = plan.card
        built.hidesOverdueHint = plan.card?.kind == .leftover
        if calendar.status == .denied {
            sections.append((ListSection(id: "today-calendar", title: "", tint: .navy,
                                         footnote: String(localized: "Allow Porridge in System Settings under Privacy & Security, Calendars, to see your appointments here.")), []))
        }
        // Today's card: its head, three of its to-dos (then "And 4 More"), its buttons.
        if let card = plan.card {
            let shown = opened.wholeCard ? card.notes : Array(card.notes.prefix(TodayPlan.cardRows))
            var items: [ListItem] = [.todayCardHead] + shown.map { .note($0.id) }
            if shown.count < card.notes.count { items.append(.link(.todayCardMore(card.notes.count - shown.count))) }
            items.append(.todayCardActions)
            sections.append((ListSection(id: "today-card-" + card.kind.rawValue, title: "", tint: .navy), items))
        }
        var items: [ListItem] = []
        let now = TodayClock.now
        func appointment(_ appointment: CalendarAppointment, linked: [Note], slot: TimelineSlot, bars: [TimelineTrack.Bar]?) {
            let item = ListItem.appointment(appointment.key)
            items.append(item)
            var slot = slot
            slot.isRecordable = appointment.key == plan.recordKey
            slot.bar = bars?.first
            built.slots[item] = slot
            for (index, note) in linked.enumerated() {
                items.append(.note(note.id))
                built.indented.insert(note.id)
                built.slots[.note(note.id)] = TimelineSlot(time: "", bar: bars.flatMap { index + 1 < $0.count ? $0[index + 1] : nil })
            }
        }
        for item in plan.timeline {
            let mark = plan.track[item.id]
            switch item {
            case .allDay(let entry, let linked):
                appointment(entry, linked: linked, slot: TimelineSlot(time: String(localized: "All Day")), bars: nil)
            case .appointment(let entry, let linked, let isRunning, let isOver):
                let tint = TimelineTrack.tint(calendarColor: entry.calendarColor, hasBowl: AppointmentLinks.shared.bowl(for: entry) != nil)
                appointment(entry, linked: linked, slot: TimelineSlot(time: TodayPlan.time(entry.start), isOver: isOver, isRunning: isRunning),
                            bars: TimelineTrack.bars(for: item, mark: mark, tint: tint, now: now))
            case .todo(let note, let at):
                items.append(.note(note.id))
                let bar = TimelineTrack.bars(for: item, mark: mark, tint: .kind(note.kindColor), now: now)?.first
                built.slots[.note(note.id)] = TimelineSlot(time: TodayPlan.time(at), isOver: bar?.isOver == true, bar: bar)
            }
            // The free time before the next row: a quiet row of its own with the dashed line, without its length
            // (owner, 2026-12-01: "Verzichte auf die Zeitangabe zwischen Terminen").
            if case .free? = mark?.below { items.append(.timelineGap(item.id)) }
        }
        if !items.isEmpty {
            // "Appointments" over it, counting only the appointments; a timeline of to-dos alone has no heading.
            let appointments = plan.appointmentCount
            sections.append((ListSection(id: "today-timeline", title: appointments > 0 ? String(localized: "Appointments") : "",
                                         tint: .navy, count: appointments > 0 ? appointments : nil), items))
        }
        // The open ones; done to-dos stand under "Done Today" below. A day gone by calls what is left of it "Still Open".
        if !plan.todos.isEmpty {
            let isPast = TodayDay.offset(of: day) < 0
            sections.append((ListSection(
                id: "today-todos", title: isPast ? String(localized: "Still Open") : String(localized: "To-dos"),
                tint: isPast ? .red : .task, count: plan.todos.count
            ), plan.todos.map { .note($0.id) }))
        }
        // What was done on the day, the newest first (owner, 2026-12-01: "Erledigte todo sollen auch angezeigt werden,
        // aber in Done Today"): the done to-dos as rows, the rounds done of repeating ones as in the Logbook.
        if !plan.done.isEmpty {
            sections.append((ListSection(
                id: "today-done", title: isToday ? String(localized: "Done Today") : String(localized: "Done on This Day"),
                tint: .task, count: plan.done.count
            ), plan.done.map { $0.isRound ? .link(.logbookRound($0.note.id, $0.date)) : .note($0.note.id) }))
        }
        // What came in on the day, the newest first: five, then Show All.
        if !plan.captured.isEmpty {
            var items = plan.captured.map { ListItem.note($0.id) }
            if plan.capturedTotal > plan.captured.count { items.append(.link(.showAllCaptured(plan.capturedTotal))) }
            sections.append((ListSection(
                id: "today-captured", title: isToday ? String(localized: "Captured Today") : String(localized: "Captured on This Day"),
                tint: .navy, count: plan.capturedTotal
            ), items))
        }
        // Nothing on the day: the empty message; without the calendars the line about them stays instead.
        built.sections = plan.isEmpty && calendar.status != .denied ? [] : sections
        return built
    }

    /// The To-dos page's Logbook: the done to-dos by the day they were done, newest first (`Todos.logbookGroups`), the
    /// rounds done of repeating to-dos as rows of their own, the first `limit` of them and "Show More" after them; with
    /// a search in the head only those whose title or subtasks hold its words. Only a view: they stay in their bowl or
    /// the Inbox.
    static func logbook(_ notes: [Note], limit: Int, query: String = "") -> Built {
        let book = Todos.logbookGroups(notes, limit: limit, query: query)
        var sections = book.groups.enumerated().map { index, group -> (ListSection, [ListItem]) in
            (ListSection(id: "logbook-\(index)-" + group.title, title: group.title, tint: .task, count: group.entries.count),
             group.entries.map { $0.isRound ? .link(.logbookRound($0.note.id, $0.date)) : .note($0.note.id) })
        }
        if book.hasMore {
            sections.append((ListSection(id: "logbook-more", title: "", tint: .task), [.link(.showMoreLogbook(book.total - book.shown))]))
        }
        let searching = !TodoSearch.words(query).isEmpty && !Todos.logbookEntries(notes).isEmpty
        return Built(
            sections: sections, emptyTitle: searching ? "No To-dos Found" : "No Done To-dos",
            emptyMessage: searching ? "No done to-do has these words in its title or subtasks."
                : "To-dos you mark as done show up here. They stay in their bowl or the inbox.",
            emptySymbol: searching ? "magnifyingglass" : "checkmark.circle"
        )
    }

    /// The Bowls place (⌘4): every bowl like the iPhone's tab (pinned, then all in the order of Sort Bowls By), the
    /// smart filters with "New Smart Filter…", Archive and Recently Deleted. Never empty.
    static func bowls(_ notes: [Note], library: Library) -> Built {
        let bowls = HomeList.bowls(library.projects, notes: notes)
        let pinned = bowls.filter(\.isPinned)
        let others = bowls.filter { !$0.isPinned }
        var sections: [(ListSection, [ListItem])] = []
        if !pinned.isEmpty {
            sections.append((ListSection(id: "bowls-pinned", title: String(localized: "Pinned"), tint: .project), pinned.map { .project($0.id) }))
        }
        if !others.isEmpty || pinned.isEmpty {
            sections.append((
                ListSection(id: "bowls-all", title: String(localized: "All Bowls"), tint: .project, footnote: String(localized: "by \(HomeList.bowlOrder.title)")),
                others.isEmpty ? [.link(.newBowl)] : others.map { .project($0.id) }
            ))
        }
        let filters = SmartFilterStore.shared.filters
        sections.append((ListSection(id: "bowls-filters", title: String(localized: "Smart Filters"), tint: .navy),
                         filters.map { .link(.smartFilter($0.id)) } + [.link(.newSmartFilter)]))
        sections.append((ListSection(id: "bowls-more", title: "", tint: .navy), [.link(.archive), .link(.trash)]))
        return Built(sections: sections, emptyTitle: "", emptyMessage: "", emptySymbol: Places.bowlsSymbol)
    }

    /// What the search finds among the notes, those in archived bowls included; strictly a timeline.
    static func search(_ notes: [Note], state: WindowState) -> [Note] {
        var result = notes.filter { !$0.isDeleted }
        if let kind = state.kindFilter {
            // In the search the chip is "Open To-dos": not done.
            result = result.filter { kind.matchesInSearch($0) }
        }
        if !state.searchTags.isEmpty {
            let wanted = state.searchTags.map { $0.lowercased() }
            result = result.filter { note in
                let tags = Set(note.tags.map { $0.lowercased() })
                return wanted.allSatisfy(tags.contains)
            }
        }
        let text = state.searchText.trimmingCharacters(in: .whitespaces)
        if !text.isEmpty {
            // The index knows the words of every passage (transcripts included) without decoding anything.
            if let ids = NoteIndex.shared.noteIDs(matching: text) {
                result = result.filter { ids.contains($0.id) || $0.title.localizedCaseInsensitiveContains(text) || ($0.url?.localizedCaseInsensitiveContains(text) ?? false) || Documents.matches($0, query: text) }
            } else {
                result = result.filter { $0.matches(text) }
            }
        }
        return result.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Open to-dos under Overdue, Today, Upcoming and No Due Date (the shared grouping of `Todos.dueGroups`).
    static func dueSections(_ list: [Note]) -> [(ListSection, [ListItem])] {
        Todos.dueGroups(list).enumerated().map { index, group in
            let tint: ListSection.Tint = switch group.notes.first.flatMap({ TodoBridge.dueStatus(of: $0) }) {
            case .overdue?: .red
            case .today?: .task
            default: .navy
            }
            return (ListSection(id: "due-\(index)-" + group.title, title: group.title, tint: tint), group.notes.map { .note($0.id) })
        }
    }

    /// The agenda's blocks as sections: wide, each row with the day column (its words on the block's first row) and a
    /// head only VoiceOver reads; narrow (`narrow`), a head over each block ("Wed 2 Dec 2") and no column. `targets`
    /// gets what each block takes when a to-do is dropped on it (`DayDrop.target`); an empty block (a day while a to-do
    /// is dragged) is one dashed place (`ListItem.daySlot`).
    static func agendaSections(
        _ blocks: [Todos.AgendaBlock], prefix: String, narrow: Bool, namesInbox: Bool, into slots: inout [ListItem: AgendaSlot],
        targets: inout [String: DayDrop.Target]
    ) -> [(ListSection, [ListItem])] {
        blocks.map { block in
            let tone: AgendaSlot.Tone = block.isLate ? .late : block.isToday ? .today : block.kind == .done ? .quiet : .plain
            let tint: ListSection.Tint = switch tone {
            case .late: .red
            case .today: .taskStrong
            case .plain, .quiet: .navy
            }
            for (index, note) in block.notes.enumerated() {
                slots[.note(note.id)] = AgendaSlot(
                    title: index == 0 ? block.title : nil, detail: index == 0 ? block.detail : nil, tone: tone,
                    showsDueDay: block.showsDueDay, namesInbox: namesInbox, showsColumn: !narrow
                )
            }
            // The id changes with the width, so the heads are made again when the column comes or goes.
            let section = ListSection(
                id: "\(prefix)-agenda-\(narrow ? "narrow" : "wide")-" + block.id, title: block.heading, tint: tint, count: block.notes.isEmpty ? nil : block.notes.count,
                hidesTitle: !narrow, spoken: block.accessibilityLabel
            )
            if let target = DayDrop.target(for: block.kind) { targets[section.id] = target }
            if block.notes.isEmpty {
                let slot = ListItem.daySlot(section.id)
                slots[slot] = AgendaSlot(title: block.title, detail: block.date, tone: tone, showsColumn: !narrow)
                return (section, [slot])
            }
            return (section, block.notes.map { .note($0.id) })
        }
    }

    /// Notes under headings like Today, Yesterday, Previous 7 Days, months and years.
    static func dateSections(_ list: [Note]) -> [(ListSection, [ListItem])] {
        let calendar = Calendar.current
        let now = Date()
        var result: [(ListSection, [ListItem])] = []
        for note in list {
            let date = note.updatedAt
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
            let title: String
            if calendar.isDateInToday(date) {
                title = String(localized: "Today")
            } else if calendar.isDateInYesterday(date) {
                title = String(localized: "Yesterday")
            } else if days <= 7 {
                title = String(localized: "Previous 7 Days")
            } else if days <= 30 {
                title = String(localized: "Previous 30 Days")
            } else if calendar.isDate(date, equalTo: now, toGranularity: .year) {
                title = date.formatted(.dateTime.month(.wide))
            } else {
                title = date.formatted(.dateTime.year())
            }
            if result.last?.0.title == title {
                result[result.count - 1].1.append(.note(note.id))
            } else {
                result.append((ListSection(id: "date-" + title, title: title, tint: .sky), [.note(note.id)]))
            }
        }
        return result
    }

    /// The tags of the notes with how many notes have them, by name.
    static func tagCounts(_ notes: [Note]) -> [(key: String, name: String, count: Int)] {
        var names: [String: String] = [:]
        var counts: [String: Int] = [:]
        for note in notes where !note.isDeleted {
            for tag in note.tags {
                let key = tag.lowercased()
                if names[key] == nil { names[key] = tag }
                counts[key, default: 0] += 1
            }
        }
        return names.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { (key: $0, name: names[$0]!, count: counts[$0]!) }
    }
}
