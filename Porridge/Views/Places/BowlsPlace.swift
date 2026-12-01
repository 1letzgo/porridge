import SwiftData
import SwiftUI

/// Bowls, a place without a switch (owner revision 13): on a phone first the section Inbox with its one row (owner,
/// 2026-11-30: "Inbox soll keine eigene Tabbar View mehr sein, stattdessen zeige es als eigene Kategorie ganz oben in
/// bowls", "Über pinned", "Überschrift inbox Und title auch. Keine Einträge anzeigen, gleiches Verhalten wie bei
/// bowls"), then every bowl (pinned first, then "All Bowls" in the order of Sort Bowls By, no limit), then the smart
/// filters with "New Smart Filter…", always there, and last the section Archive with its one row (owner revision 10),
/// which opens the archived bowls.
struct BowlsPlace: View {
    let notes: [Note]
    let projects: [NoteFolder]
    let order: HomeList.BowlOrder
    /// The section Inbox on top: on a phone (and an iPad window of compact width), where the Inbox is no tab; an iPad's
    /// sidebar has its own row for it.
    var showsInbox = false
    var onOpen: (ListPage) -> Void
    var onNewBowl: () -> Void
    var onRename: (NoteFolder) -> Void
    var onDelete: (NoteFolder) -> Void
    /// Select Entries from a bowl's long press: its page opens choosing.
    var onSelect: (NoteFolder) -> Void
    var onAsk: (NoteFolder) -> Void
    var onNewSmartFilter: () -> Void
    var onEditFilter: (SmartFilter) -> Void
    var onRenameFilter: (SmartFilter) -> Void
    var onDeleteFilter: (SmartFilter) -> Void

    var body: some View {
        let bowls = HomeList.bowls(projects, notes: notes, order: order)
        let pinned = bowls.filter(\.isPinned)
        let others = bowls.filter { !$0.isPinned }
        let contents = ProjectContent.byProject(notes, appointments: AppointmentLinks.shared.appointmentCounts())
        let filters = SmartFilterStore.shared.filters
        List {
            if showsInbox {
                CardSection {
                    InboxBowlRow(notes: notes) { onOpen(.inbox) }
                        .lastInSection(true)
                } header: {
                    ListHeader(title: PageKind.inbox.title, tint: Place.inbox.tint, isFirst: true)
                }
            }
            if bowls.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: Space.s) {
                        Text("No Bowls Yet")
                            .font(.headline)
                        Text("A bowl holds everything about one topic.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Button(action: onNewBowl) {
                            Label("New Bowl", systemImage: "folder.badge.plus")
                                .font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.brandProject)
                        .accessibilityIdentifier("BowlsEmptyNewBowl")
                    }
                    .padding(.vertical, Space.s)
                    .cardListRow()
                    .lastInSection(true)
                } header: {
                    ListHeader(title: String(localized: "All Bowls"), tint: .brandProject, isFirst: !showsInbox)
                }
            }
            if !pinned.isEmpty {
                CardSection {
                    rows(pinned, contents: contents)
                } header: {
                    ListHeader(title: String(localized: "Pinned"), tint: .brandProject, isFirst: !showsInbox)
                }
            }
            if !others.isEmpty {
                CardSection {
                    rows(others, contents: contents)
                } header: {
                    ListHeader(
                        title: String(localized: "All Bowls"), tint: .brandProject, isFirst: pinned.isEmpty && !showsInbox,
                        detail: String(localized: "by \(order.title)")
                    )
                }
            }
            // Saved searches: only views, nothing is moved into them.
            CardSection {
                ForEach(filters) { filter in
                    SmartFilterRow(
                        filter: filter, count: SmartFilters.count(filter.criteria, in: notes),
                        onOpen: { onOpen(.smartFilter(filter.id)) }, onEdit: { onEditFilter(filter) },
                        onRename: { onRenameFilter(filter) }, onDelete: { onDeleteFilter(filter) }
                    )
                }
                PlaceLinkRow(title: String(localized: "New Smart Filter…"), systemImage: "plus", tint: .brandNavy, showsChevron: false, action: onNewSmartFilter)
                    .lastInSection(true)
                    .accessibilityIdentifier("NewSmartFilter")
            } header: {
                ListHeader(title: String(localized: "Smart Filters"), tint: .brandNavy)
            }
            // The archived bowls, a page of their own (owner revision 10; before, a side of the switch). Always there,
            // the count only when something is archived.
            CardSection {
                PlaceLinkRow(
                    title: String(localized: "Archive"), systemImage: "archivebox.fill", tint: .brandNavy,
                    count: HomeList.archivedProjects(projects).count
                ) { onOpen(.archive) }
                    .lastInSection(true)
                    .accessibilityIdentifier("BowlsArchive")
            } header: {
                ListHeader(title: String(localized: "Archive"), tint: .brandNavy)
            }
        }
        .cardList()
    }

    private func rows(_ bowls: [NoteFolder], contents: [String: ProjectContent]) -> some View {
        ForEach(bowls) { project in
            ProjectRow(
                project: project,
                content: contents[Projects.key(project)] ?? ProjectContent(),
                onOpen: { onOpen(.project(project.id)) },
                onRename: { onRename(project) },
                onDelete: { onDelete(project) },
                onAsk: { onAsk(project) },
                onSelect: { onSelect(project) }
            )
            .lastInSection(project.id == bowls.last?.id)
        }
    }
}

/// The Inbox as the one row of its section on top of Bowls (phone): as a bowl's row (`ProjectRow`), its tray in the
/// Inbox's color, "Inbox", what is in it and how many (the count of the Bowls tab's badge). It opens the Inbox page on
/// Bowls' stack. Nothing of a bowl's own: no swipes, no menu (the Inbox is not pinned, renamed, archived or shared).
/// Always there, also when the Inbox is empty, so the place is found.
struct InboxBowlRow: View {
    let notes: [Note]
    var onOpen: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let content = ProjectContent(inbox: notes)
        let count = Places.inboxCount(notes)
        Button(action: onOpen) {
            HStack(alignment: .top, spacing: Space.m) {
                ThingsRowIcon(systemImage: PageKind.inbox.symbol, tint: Place.inbox.tint)
                    .padding(.top, Space.xxs)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(PageKind.inbox.title)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(content.summary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                }
                Spacer(minLength: 0)
                if count > 0 {
                    Text("\(count)")
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cardListRow()
        .accessibilityIdentifier("BowlsInbox")
    }
}

/// The place To-dos (owner revision 13): on a phone a tab of its own, without a badge (owner revision of 2026-11-27;
/// before, the Inbox tab's To-dos side), on an iPad of regular width a place of its own in the sidebar, on the Mac a
/// sidebar row (owner revision 10 had it as the Bowls tab's To-dos side): every
/// open to-do by due day, grouped as the search's "Open To-dos". Only open ones (owner, 2026-11-27): a to-do ticked
/// done fades out and leaves the page with the undo toast; it stays in its bowl or the Inbox. Each row names its bowl.
/// Only a view: the to-dos stay where they are. "Select" in the bar chooses several (as in the Inbox): the groups stay,
/// "N Selected · Select All" is the first row and the selection bar takes the tab bar's place. No search of its own
/// (owner, 2026-11-29: Search finds to-dos). Logbook (the done ones) is a page of its own (`TodoLogbook`) from the bar. The bar's sort menu groups them by due date, bowl or priority and
/// sorts each group by due date, priority, title or creation (`TodoGrouping`, `TodoSorting`).
struct OpenTodosList: View {
    let notes: [Note]
    let projects: [NoteFolder]
    /// The page's sort menu: groups (Due Date, Bowl, Priority) and the order in them.
    var grouping: TodoGrouping = .dueDate
    var sorting: TodoSorting = .dueDate
    /// The menu's Show (woday stage 4): every bowl, the Inbox only or one bowl; kept on this device.
    @Binding var show: TodoBowlFilter
    @Binding var selection: UUID?
    @Binding var isSelecting: Bool
    @Binding var chosen: Set<UUID>
    var onRemove: (Note) -> Void
    @Environment(\.usesSystemBars) private var usesSystemBars
    @Environment(\.modelContext) private var context

    var body: some View {
        // A bowl deleted or archived since it was chosen: every bowl again.
        let shown = show.resolved(among: projects)
        // While a to-do is dragged the agenda's empty days of the week stand as places (woday stage 5).
        let folder = Todos.folder(notes, grouping: grouping, sorting: sorting, bowlNames: bowlNames, show: shown,
                                  emptyDays: DayDragState.shared.isActive && !isSelecting)
        // Grouped by Due Date the page is the agenda (`Todos.agenda`), otherwise sections with heads.
        let blocks = folder.agenda
        let groups = folder.groups
        let listed = groups.flatMap(\.notes)
        let filterName = shown.name(among: projects)
        return Group {
            if isSelecting {
                List(selection: $chosen) {
                    if usesSystemBars {
                        // iPad: "N Selected · Select All" as the list's pinned header (`PadPageBar.inList`).
                        Section {} header: {
                            NoteSelectionHeader(notes: listed, chosen: $chosen)
                                .padding(.top, Space.xs)
                                .padPinnedHeader()
                        }
                    }
                    content(blocks: blocks, groups: groups, filtered: shown != .all)
                }
                .environment(\.editMode, .constant(.active))
            } else {
                List(selection: $selection) {
                    // iPad: the chip of Show on top of the list (the phone has it above the list).
                    if usesSystemBars, let filterName {
                        Section {} header: {
                            TodoShowChip(name: filterName, isInbox: shown == .inbox) { show = .all }
                                .padding(.horizontal, Space.pageMargin)
                                .padding(.bottom, Space.s)
                                .padPinnedHeader()
                        }
                    }
                    content(blocks: blocks, groups: groups, filtered: shown != .all)
                }
            }
        }
        .cardList()
        .agendaList()
        // The agenda takes a dragged to-do on a block (woday stage 5).
        .dayDropCatcher(space: DayDropSpace.agenda, context: context)
        .overlay {
            if !isSelecting, folder.isEmpty {
                EmptyStateView(title: "Nothing to Do", message: "Open to-dos from the inbox and every bowl show up here.", systemImage: "checklist")
            } else if !isSelecting, folder.shown == 0, let filterName {
                // Show narrows the page to a bowl (or the Inbox) without an open to-do.
                EmptyStateView(
                    title: String(localized: "Nothing to Do in \(filterName)"),
                    message: String(localized: "Its open to-dos show up here. The other bowls still have some."),
                    systemImage: "checklist"
                ) {
                    Button { show = .all } label: { Text("Show All Bowls") }
                        .buttonStyle(ChunkyButtonStyle())
                        .accessibilityIdentifier("TodosShowAllBowls")
                }
            }
        }
        // Phone: the chip of Show above the list, and "N Selected · Select All" under it while choosing.
        .pageTopBar(onPad: .inList) {
            if !usesSystemBars {
                VStack(spacing: 0) {
                    if let filterName {
                        TodoShowChip(name: filterName, isInbox: shown == .inbox) { show = .all }
                            // At the rows' leading edge (the card list's 20 pt), as the Inbox's bars.
                            .padding(.horizontal, Space.pageMargin)
                            .padding(.top, Space.xxs)
                            .padding(.bottom, Space.s)
                    }
                    if isSelecting {
                        NoteSelectionHeader(notes: listed, chosen: $chosen)
                    }
                }
                .emptyStateBar()
            }
        }
        // The selection bar in the tab bar's place (`NotesView` hides the tab bar while choosing).
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if isSelecting {
                NoteSelectionBar(notes: listed, chosen: $chosen, offersDue: true)
            }
        }
        // Only open to-dos: one ticked done leaves the page, so the tick offers Undo (as in Today).
        .environment(\.ticksLeaveList, true)
    }

    /// Each bowl's name by its key: the rows name their bowl, the groups by bowl are named so.
    private var bowlNames: [String: String] {
        Dictionary(projects.map { (Projects.key($0), $0.name) }, uniquingKeysWith: { a, _ in a })
    }

    /// The agenda's blocks, or the sections of Group By Bowl or Priority. With a bowl filter the rows name no bowl.
    @ViewBuilder
    private func content(blocks: [Todos.AgendaBlock]?, groups: [(title: String, notes: [Note])], filtered: Bool) -> some View {
        let names = filtered ? [:] : bowlNames
        if let blocks {
            AgendaSections(blocks: blocks, namesInbox: !filtered) { note in
                NoteListRow(note: note, buckets: note.projectIDs.compactMap { names[$0] }) { onRemove(note) }
                    .tag(note.id)
            }
        } else {
            sections(groups, names: names)
        }
    }

    @ViewBuilder
    private func sections(_ groups: [(title: String, notes: [Note])], names: [String: String]) -> some View {
        ForEach(Array(groups.enumerated()), id: \.element.title) { index, group in
            Section {
                rows(group.notes, names: names)
            } header: {
                ListHeader(
                    title: group.title, count: group.notes.count,
                    tint: Todos.isOverdueGroup(group.title, grouping: grouping) ? .red : .brandTask, isFirst: index == 0
                )
            }
        }
    }

    private func rows(_ notes: [Note], names: [String: String]) -> some View {
        ForEach(notes) { note in
            NoteListRow(note: note, buckets: note.projectIDs.compactMap { names[$0] }) { onRemove(note) }
                .tag(note.id)
                .lastInSection(note.id == notes.last?.id)
        }
    }
}

/// A fixed row that leads somewhere (Archive, New Smart Filter…): a
/// symbol in its color, the name, a line about what is there and how many.
struct PlaceLinkRow: View {
    let title: String
    var subtitle: String?
    let systemImage: String
    let tint: Color
    var count: Int?
    var showsChevron = true
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            // With the largest text sizes the row is tall: the icon stays by the first line.
            HStack(alignment: typeSize.isAccessibilitySize ? .top : .center, spacing: Space.m) {
                ThingsRowIcon(systemImage: systemImage, tint: tint)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(title)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let subtitle {
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if let count, count > 0 {
                    Text("\(count)")
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.tertiary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cardListRow()
    }
}
