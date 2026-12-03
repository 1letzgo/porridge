import SwiftData
import SwiftUI

/// Bowls, a place without a switch (owner revision 13): on a phone first the section Inbox with its one row (owner,
/// 2026-11-30: "Inbox soll keine eigene Tabbar View mehr sein, stattdessen zeige es als eigene Kategorie ganz oben in
/// bowls", "Über pinned", "Überschrift inbox Und title auch. Keine Einträge anzeigen, gleiches Verhalten wie bei
/// bowls"), then every bowl (pinned first, then "All Bowls" in the order of Sort Bowls By, no limit), and last the
/// section Archive with its one row (owner revision 10), which opens the archived bowls. The smart filters are a place
/// of their own (`SmartPlace`, owner, 2026-12-02).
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

    var body: some View {
        let bowls = HomeList.bowls(projects, notes: notes, order: order)
        let pinned = bowls.filter(\.isPinned)
        let others = bowls.filter { !$0.isPinned }
        let contents = ProjectContent.byProject(notes, appointments: AppointmentLinks.shared.appointmentCounts())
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
                    ListHeader(title: String(localized: "pinned.bowls", defaultValue: "Pinned", comment: "Heading over the pinned bowls (plural); not the state of one"), tint: .brandProject, isFirst: !showsInbox)
                }
            }
            if !others.isEmpty {
                CardSection {
                    rows(others, contents: contents)
                } header: {
                    ListHeader(
                        title: String(localized: "All Bowls"), tint: .brandProject, isFirst: pinned.isEmpty && !showsInbox,
                        detail: order.sortedBy
                    )
                }
            }
            // The archived bowls, a page of their own (owner revision 10; before, a side of the switch). Always there,
            // the count only when something is archived.
            CardSection {
                PlaceLinkRow(
                    title: String(localized: "Archive", comment: "Noun: the place of the archived bowls"), systemImage: "archivebox.fill", tint: .brandNavy,
                    count: HomeList.archivedProjects(projects).count
                ) { onOpen(.archive) }
                    .lastInSection(true)
                    .accessibilityIdentifier("BowlsArchive")
            } header: {
                ListHeader(title: String(localized: "Archive", comment: "Noun: the place of the archived bowls"), tint: .brandNavy)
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
                        .font(.rowCount)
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

/// A fixed row that leads somewhere (Archive): a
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
                        .font(.rowCount)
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
