import SwiftData
import SwiftUI

/// The Logbook (owner, 2026-11-28, "todo auch mit mehr Funktionen"): the done to-dos, newest first, under the day they
/// were done (`Todos.logbookGroups`), each row naming its bowl. A page pushed onto the To-dos stack from "Logbook" in
/// its bar. Only a view: the to-dos stay in their bowl or the Inbox, nothing is archived or moved. A tap opens one; its
/// box, the swipe or the long press "Mark as Not Done" opens it again with the undo toast, and it leaves the page for
/// the To-dos page. Those in a bowl shared to view only are listed and stay as they are. The first 200, then "Show
/// More" for 200 more.
struct TodoLogbook: View {
    let notes: [Note]
    let projects: [NoteFolder]
    @Binding var selection: UUID?
    var onRemove: (Note) -> Void
    @State private var limit = Todos.logbookPage

    var body: some View {
        let book = Todos.logbookGroups(notes, limit: limit)
        let names = Dictionary(projects.map { (Projects.key($0), $0.name) }, uniquingKeysWith: { a, _ in a })
        return List(selection: $selection) {
            ForEach(Array(book.groups.enumerated()), id: \.element.title) { index, group in
                Section {
                    ForEach(group.notes) { note in
                        NoteListRow(note: note, buckets: note.projectIDs.compactMap { names[$0] }) { onRemove(note) }
                            .tag(note.id)
                            .lastInSection(note.id == group.notes.last?.id)
                    }
                } header: {
                    ListHeader(title: group.title, count: group.notes.count, tint: .brandTask, isFirst: index == 0)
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
        .overlay {
            if book.isEmpty {
                EmptyStateView(
                    title: "No Done To-dos",
                    message: "To-dos you mark as done show up here. They stay in their bowl or the inbox.",
                    systemImage: "checkmark.circle"
                )
            }
        }
        // Only done to-dos: one unticked leaves the page, so the tick offers Undo (`Undoable.notDone`).
        .environment(\.ticksLeaveList, true)
    }
}

/// Phone: the To-dos page's search field above its list, in the capsule of Search's field. It takes the keyboard only
/// with a tap.
struct TodoSearchField: View {
    @Binding var text: String
    @FocusState private var focused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 8) {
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
        .padding(.horizontal, 14)
        .padding(.vertical, typeSize.isAccessibilitySize ? 6 : 0)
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
