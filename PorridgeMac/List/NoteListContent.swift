import Foundation

/// An entry of the middle column: a note, or a bowl (the Bowls place, the archive).
enum ListItem: Hashable {
    case note(UUID)
    case project(UUID)
    /// An appointment of the day (Today), by `CalendarAppointment.key`.
    case appointment(String)
    /// A fixed row that leads somewhere (the Smart place's smart filters, the Bowls place's Archive and Recently Deleted).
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

/// A row of the agenda (woday stage 4; a bowl's To-dos filter, until 2026-12-02 also the To-dos page): the ordinary
/// row under its block's head, its footer without the day the head says. From 2026-11-29 to 2026-12-02 a day column
/// of 74 pt stood in place of the kind's icon and the heads were empty (except in a list under 320 pt); the owner
/// missed the headings (2026-12-02: "Todo View fehlen die Überschriften", "Ja, Mac auch").
struct AgendaSlot: Hashable {
    /// The footer says the due day (Overdue, Later); elsewhere the block's head says it.
    var showsDueDay = false
}

/// Where a fixed row of the list leads.
enum ListLink: Hashable {
    case archive, trash, newBowl
    case smartFilter(UUID)
    /// A round done of a repeating to-do in Today's "Done Today" (`TodoDoneLog`): the to-do and when. A click opens the
    /// to-do; the round itself cannot be changed.
    case logbookRound(UUID, Date)
    /// Today's card: "And 4 More" (how many are not shown yet).
    case todayCardMore(Int)
    /// "Captured Today": "Show All 12".
    case showAllCaptured(Int)
}

/// A section of the middle column: its header and color.
struct ListSection: Hashable {
    /// `quiet`: grey (a bowl's agenda's "Done").
    enum Tint: Hashable { case sky, navy, project, link, red, task, quiet }
    let id: String
    let title: String
    let tint: Tint
    /// A line under the header (the trash says when notes go).
    var footnote: String?
    /// How many entries the section holds, beside its title (the to-dos folder's groups).
    var count: Int?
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
        /// A bowl's To-dos agenda: how its rows' footers read.
        var agenda: [ListItem: AgendaSlot] = [:]
        /// The agenda's blocks that take a dragged to-do, by their section's id (woday stage 5, `DayDrop`).
        var dayTargets: [String: DayDrop.Target] = [:]
    }

    /// What Today shows opened: the whole card, all of Captured Today.
    struct TodayOpened: Equatable {
        var wholeCard = false
        var allCaptured = false
    }

    /// `opened`: what of Today is shown opened (`TodayOpened`). `emptyDays`: a to-do is dragged, so the agenda's empty
    /// days of the week stand as places (woday stage 5).
    static func build(for state: WindowState, library: Library, opened: TodayOpened = TodayOpened(), emptyDays: Bool = false) -> Built {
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
                emptyTitle: String(localized: "Inbox Empty"), emptyMessage: String(localized: "Everything is filed. Drop files, mails or links here, or press ⌘N."), emptySymbol: "tray"
            )
        case .bowls:
            return bowls(notes, library: library)
        case .smart:
            return smart()
        case .project(let id):
            guard let project = library.project(id) else {
                return Built(sections: [], emptyTitle: String(localized: "Bowl Deleted"), emptyMessage: String(localized: "This bowl is gone."), emptySymbol: "folder")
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
            // The To-dos filter is the agenda (woday stage 4), the bowl's done to-dos in a last block "Done"; the rows
            // name no bowl.
            if state.kindFilter == .todos {
                var agenda: [ListItem: AgendaSlot] = [:]
                var targets: [String: DayDrop.Target] = [:]
                let sections = agendaSections(Todos.agenda(sorted, includesDone: true, emptyDays: emptyDays), prefix: "bowl", into: &agenda, targets: &targets)
                var built = Built(
                    sections: sections, emptyTitle: String(localized: "Nothing Here Yet"),
                    emptyMessage: String(localized: "Add meetings, notes and links to the bowl, or drop them on it in the sidebar."),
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
                sections: sections, emptyTitle: String(localized: "Nothing Here Yet"),
                emptyMessage: String(localized: "Add meetings, notes and links to the bowl, or drop them on it in the sidebar."),
                emptySymbol: "folder", kindCounts: counts, appointmentCount: filed.count, indented: indented
            )
        case .smartFilter(let id):
            guard let filter = SmartFilterStore.shared.filter(id) else {
                return Built(sections: [], emptyTitle: String(localized: "Recipe Deleted"), emptyMessage: String(localized: "This recipe is gone."), emptySymbol: "line.3.horizontal.decrease")
            }
            // Only a view: the entries stay in their bowl or the Inbox.
            let found = SmartFilters.results(filter.criteria, in: notes)
            return Built(
                sections: found.isEmpty ? [] : [(ListSection(id: "smart-filter", title: "", tint: .navy), found.map { .note($0.id) })],
                emptyTitle: String(localized: "Nothing Matches"),
                emptyMessage: String(localized: "No entry fits this recipe right now. Edit it to change what it looks for."),
                emptySymbol: "line.3.horizontal.decrease"
            )
        case .archive:
            // Archived bowls only: notes are never archived.
            let buckets = HomeList.archivedProjects(library.projects)
            let sections: [(ListSection, [ListItem])] = buckets.isEmpty ? [] : [
                (ListSection(id: "buckets", title: String(localized: "Bowls"), tint: .project), buckets.map { .project($0.id) })
            ]
            return Built(
                sections: sections, emptyTitle: String(localized: "Nothing Archived"),
                emptyMessage: String(localized: "Archive a bowl from its context menu."), emptySymbol: "archivebox"
            )
        case .trash:
            let deleted = NoteStore.trashed(notes)
            return Built(
                sections: deleted.isEmpty ? [] : [(
                    ListSection(id: "trash", title: String(localized: "Recently Deleted"), tint: .red, footnote: String(localized: "Notes are deleted after \(NoteStore.trashDays) days.")),
                    deleted.map { .note($0.id) }
                )],
                emptyTitle: String(localized: "Nothing Deleted"), emptyMessage: String(localized: "Deleted notes stay here for \(NoteStore.trashDays) days."), emptySymbol: "trash"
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
            let placeSection: [(ListSection, [ListItem])] = places.isEmpty ? [] : [(ListSection(id: "search-bowls", title: String(localized: "Bowls & Recipes"), tint: .project), places)]
            return Built(
                // The open to-dos by when they are due; everything else by when it changed.
                sections: placeSection + entries,
                emptyTitle: state.hasSearch ? String(localized: "No Results for “\(query)”") : String(localized: "Search"),
                emptyMessage: state.hasSearch ? String(localized: "Check the spelling or try a new search.") : String(localized: "Type a word to search your notes, meetings and links, or pick a tag."),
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
            sections: [], emptyTitle: isToday ? String(localized: "Nothing Today") : String(localized: "Nothing on This Day"),
            emptyMessage: isToday ? String(localized: "Today's appointments, the to-dos due and what you capture show up here.") : String(localized: "The day's appointments and the to-dos due on it show up here."),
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
                appointment(entry, linked: linked, slot: TimelineSlot(time: String(localized: "time.allDayShort", defaultValue: "All Day",
                    comment: "Very narrow time column of Today, about 6 characters a line: at most two lines, parted by a line break")), bars: nil)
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
        // aber in Done Today"): the done to-dos as rows, the rounds done of repeating ones as rows of their own.
        if !plan.done.isEmpty {
            sections.append((ListSection(
                id: "today-done", title: isToday ? String(localized: "Done Today") : String(localized: "Done on This Day"),
                // Direction 3: what is done steps back, in grey.
                tint: .quiet, count: plan.done.count
            ), plan.done.map { $0.isRound ? .link(.logbookRound($0.note.id, $0.date)) : .note($0.note.id) }))
        }
        // What came in on the day, the newest first: five, then Show All.
        if !plan.captured.isEmpty {
            var items = plan.captured.map { ListItem.note($0.id) }
            if plan.capturedTotal > plan.captured.count { items.append(.link(.showAllCaptured(plan.capturedTotal))) }
            sections.append((ListSection(
                id: "today-captured", title: isToday ? String(localized: "Captured Today") : String(localized: "Captured on This Day"),
                // Direction 3: what came in, in the sky of notes.
                tint: .sky, count: plan.capturedTotal
            ), items))
        }
        // Nothing on the day: the empty message; without the calendars the line about them stays instead.
        built.sections = plan.isEmpty && calendar.status != .denied ? [] : sections
        return built
    }

    /// The Bowls place (⌘4): every bowl like the iPhone's tab (pinned, then all in the order of Sort Bowls By), Archive
    /// and Recently Deleted. Never empty.
    static func bowls(_ notes: [Note], library: Library) -> Built {
        let bowls = HomeList.bowls(library.projects, notes: notes)
        let pinned = bowls.filter(\.isPinned)
        let others = bowls.filter { !$0.isPinned }
        var sections: [(ListSection, [ListItem])] = []
        if !pinned.isEmpty {
            sections.append((ListSection(id: "bowls-pinned", title: String(localized: "pinned.bowls", defaultValue: "Pinned", comment: "Heading over the pinned bowls (plural); not the state of one"), tint: .project), pinned.map { .project($0.id) }))
        }
        if !others.isEmpty || pinned.isEmpty {
            sections.append((
                ListSection(id: "bowls-all", title: String(localized: "All Bowls"), tint: .project, footnote: HomeList.bowlOrder.sortedBy),
                others.isEmpty ? [.link(.newBowl)] : others.map { .project($0.id) }
            ))
        }
        sections.append((ListSection(id: "bowls-more", title: "", tint: .navy), [.link(.archive), .link(.trash)]))
        return Built(sections: sections, emptyTitle: "", emptyMessage: "", emptySymbol: Places.bowlsSymbol)
    }

    /// The Smart place (⌘3, owner, 2026-12-02: where To-dos was): the smart filters, each with how many entries fit.
    /// New Smart Filter is the "+" button of the list's head (owner, 2026-12-03: "New smart filter als Button oben in
    /// Navbar statt Listen Eintrag"; before, the list's last row). Without a filter the list says so, with a line about
    /// what one is, and points at that button.
    static func smart() -> Built {
        let filters = SmartFilterStore.shared.filters
        return Built(
            sections: filters.isEmpty ? [] : [(
                ListSection(id: "smart-filters", title: String(localized: "All Recipes", comment: "Heading over every recipe (saved filter), like All Bowls; Recipes stays English"), tint: .navy, count: filters.count),
                filters.map { .link(.smartFilter($0.id)) }
            )],
            emptyTitle: String(localized: "No Recipes"),
            emptyMessage: String(localized: "A recipe gathers every entry that fits it, wherever it is filed. Make one with + above."),
            emptySymbol: PageKind.smart.symbol
        )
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
            // The id has the English heading whatever the app's language.
            let (tint, name): (ListSection.Tint, String) = switch group.notes.first.flatMap({ TodoBridge.dueStatus(of: $0) }) {
            case .overdue?: (.red, "Overdue")
            case .today?: (.task, "Today")
            case .later?: (.navy, "Upcoming")
            case nil: (.navy, "No Due Date")
            }
            return (ListSection(id: "due-\(index)-" + name, title: group.title, tint: tint), group.notes.map { .note($0.id) })
        }
    }

    /// The agenda's blocks as sections, each under a head as the other sections of the list ("Overdue 1" red, "Today 3",
    /// "Mon 7 Dec 1", "No Date 7" in the to-dos' green, a bowl's "Done" grey; as iPhone and iPad, `AgendaBlockHead`),
    /// the rows with the kind's icon. `targets` gets what each block takes when a to-do is dropped on it
    /// (`DayDrop.target`); an empty block (a day while a to-do is dragged) is one dashed place under its head
    /// (`ListItem.daySlot`).
    static func agendaSections(
        _ blocks: [Todos.AgendaBlock], prefix: String, into slots: inout [ListItem: AgendaSlot],
        targets: inout [String: DayDrop.Target]
    ) -> [(ListSection, [ListItem])] {
        blocks.map { block in
            let tint: ListSection.Tint = block.isLate ? .red : block.kind == .done ? .quiet : .task
            for note in block.notes {
                slots[.note(note.id)] = AgendaSlot(showsDueDay: block.showsDueDay)
            }
            let section = ListSection(
                id: "\(prefix)-agenda-" + block.id, title: block.heading, tint: tint, count: block.notes.isEmpty ? nil : block.notes.count,
                spoken: block.accessibilityLabel
            )
            if let target = DayDrop.target(for: block.kind) { targets[section.id] = target }
            if block.notes.isEmpty { return (section, [.daySlot(section.id)]) }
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
            // The section's id has the English heading whatever the app's language.
            let name: String
            if calendar.isDateInToday(date) {
                title = String(localized: "Today"); name = "Today"
            } else if calendar.isDateInYesterday(date) {
                title = String(localized: "Yesterday"); name = "Yesterday"
            } else if days <= 7 {
                title = String(localized: "Previous 7 Days"); name = "Previous 7 Days"
            } else if days <= 30 {
                title = String(localized: "Previous 30 Days"); name = "Previous 30 Days"
            } else if calendar.isDate(date, equalTo: now, toGranularity: .year) {
                title = date.formatted(.dateTime.month(.wide))
                name = date.formatted(.dateTime.month(.wide).locale(Locale(identifier: "en")))
            } else {
                title = date.formatted(.dateTime.year())
                name = date.formatted(.dateTime.year().locale(Locale(identifier: "en")))
            }
            let id = "date-" + name
            if result.last?.0.id == id {
                result[result.count - 1].1.append(.note(note.id))
            } else {
                result.append((ListSection(id: id, title: title, tint: .sky), [.note(note.id)]))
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
