import SwiftData
import SwiftUI

/// The Logbook (owner, 2026-11-28, "todo auch mit mehr Funktionen"): the done to-dos, newest first, under the day they
/// were done (`Todos.logbookGroups`), each row naming its bowl. A page pushed onto the To-dos stack from "Logbook" in
/// its bar. Only a view: the to-dos stay in their bowl or the Inbox, nothing is archived or moved. A tap opens one; its
/// box, the swipe or the long press "Mark as Not Done" opens it again with the undo toast, and it leaves the page for
/// the To-dos page. Those in a bowl shared to view only are listed and stay as they are. The rounds done of repeating
/// to-dos (`TodoDoneLog`) are rows of their own (`LogbookRoundRow`): nothing to change there, a tap opens the to-do.
/// Its own search field (as the To-dos page's, `TodoSearch`) narrows it by title and subtasks. The first 200, then
/// "Show More" for 200 more.
struct TodoLogbook: View {
    let notes: [Note]
    let projects: [NoteFolder]
    @Binding var selection: UUID?
    var onRemove: (Note) -> Void
    @State private var limit = Todos.logbookPage
    /// What the page's field narrows the Logbook to.
    @State private var query = ""
    @Environment(\.usesSystemBars) private var usesSystemBars

    var body: some View {
        let book = Todos.logbookGroups(notes, limit: limit, query: query)
        let names = Dictionary(projects.map { (Projects.key($0), $0.name) }, uniquingKeysWith: { a, _ in a })
        // Whether there is anything at all, whatever the search says.
        let hasAny = query.isEmpty ? !book.isEmpty : !Todos.logbookGroups(notes, limit: 0).isEmpty
        return List(selection: $selection) {
            ForEach(Array(book.groups.enumerated()), id: \.element.title) { index, group in
                Section {
                    ForEach(group.entries) { entry in
                        let buckets = entry.note.projectIDs.compactMap { names[$0] }
                        Group {
                            if entry.isRound {
                                LogbookRoundRow(note: entry.note, date: entry.date, buckets: buckets)
                            } else {
                                NoteListRow(note: entry.note, buckets: buckets) { onRemove(entry.note) }
                                    .tag(entry.note.id)
                            }
                        }
                        .lastInSection(entry.id == group.entries.last?.id)
                    }
                } header: {
                    ListHeader(title: group.title, count: group.entries.count, tint: .brandTask, isFirst: index == 0)
                }
            }
            if book.hasMore {
                Section {
                    PlaceLinkRow(
                        title: String(localized: "Show More"),
                        subtitle: String(localized: "\(book.total - book.shown) older to-dos"),
                        systemImage: "ellipsis", tint: .brandTask, showsChevron: false
                    ) {
                        withAnimation(.snappy) { limit += Todos.logbookPage }
                    }
                    .lastInSection(true)
                    .accessibilityIdentifier("LogbookShowMore")
                }
            }
        }
        .cardList()
        .scrollDismissesKeyboard(.interactively)
        .overlay {
            if !hasAny {
                EmptyStateView(
                    title: "No Done To-dos",
                    message: "To-dos you mark as done show up here. They stay in their bowl or the inbox.",
                    systemImage: "checkmark.circle"
                )
            } else if book.isEmpty {
                EmptyStateView(title: "No To-dos Found", message: "No done to-do has these words in its title or subtasks.", systemImage: "magnifyingglass")
            }
        }
        // Phone: the search field above the list, as on the To-dos page.
        .pageTopBar(onPad: .inList) {
            if !usesSystemBars, hasAny {
                TodoSearchField(text: $query)
                    .padding(.horizontal, Space.pageMargin)
                    .padding(.top, Space.xxs)
                    .padding(.bottom, Space.s)
                    .emptyStateBar()
            }
        }
        // iPad: the system's field under the title (never focused by itself).
        .modifier(TodoSystemSearchField(isOn: usesSystemBars && hasAny, text: $query))
        // Only done to-dos: one unticked leaves the page, so the tick offers Undo (`Undoable.notDone`).
        .environment(\.ticksLeaveList, true)
    }
}

/// A round done of a repeating to-do in the Logbook (`TodoDoneLog`): the to-do's title struck through, a `repeat`
/// symbol with the time it was done and its bowl. Nothing to tick or swipe: the to-do itself is open again for its
/// next round. A tap opens the to-do.
struct LogbookRoundRow: View {
    let note: Note
    let date: Date
    var buckets: [String] = []
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // An entry deleted for good while this view was alive (`Note.isGoneForGood`): drawn once more before its list
        // lets go of it, it draws nothing instead of reading what it no longer has.
        if note.isGoneForGood {
            EmptyView()
        } else {
            row
        }
    }

    @ViewBuilder
    private var row: some View {
        ListRowLink(value: note.id) {
            HStack(alignment: .top, spacing: Space.m) {
                ThingsRowIcon(systemImage: note.kindSymbol, tint: .brandTask)
                    .padding(.top, Space.xxs)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(note.displayTitle)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .strikethrough(true, color: .secondary)
                        .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                    HStack(spacing: Space.s) {
                        Label(date.formatted(date: .omitted, time: .shortened), systemImage: "repeat")
                            .labelStyle(.tight)
                        if let bowl = buckets.first {
                            Label(bowl, systemImage: "folder")
                                .labelStyle(.tight)
                                .lineLimit(1)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, Space.xxs)
                }
                Spacer(minLength: 0)
                // Done, as the box of a done to-do shows it, but no control: the round cannot be undone here.
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(Color.brandTask)
                    .frame(maxHeight: .infinity)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityLabel(roundLabel)
        .accessibilityIdentifier("LogbookRound")
    }

    /// "Water the plants, done at 9:41 AM, repeats, Garden".
    private var roundLabel: String {
        let time = date.formatted(date: .omitted, time: .shortened)
        let bowl = buckets.first.map { ", \($0)" } ?? ""
        return String(localized: "\(note.displayTitle), done at \(time), repeats\(bowl)")
    }
}

/// Phone: the To-dos page's search field above its list, in the capsule of Search's field. It takes the keyboard only
/// with a tap.
struct TodoSearchField: View {
    @Binding var text: String
    @FocusState private var focused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: Space.s) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search To-dos", text: $text)
                .focused($focused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .accessibilityIdentifier("TodosSearchField")
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear Text")
            }
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, typeSize.isAccessibilitySize ? Space.s : 0)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .frame(minHeight: 40)
        .background(Color.appBackground, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.brandNavy.opacity(0.25), lineWidth: 1))
    }
}

/// iPad of regular width: the system's search field for the To-dos page, under its title as Search's
/// (`SystemSearchField`), never focused by itself.
struct TodoSystemSearchField: ViewModifier {
    let isOn: Bool
    @Binding var text: String

    func body(content: Content) -> some View {
        if isOn {
            content
                .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search To-dos"))
                .autocorrectionDisabled()
        } else {
            content
        }
    }
}
