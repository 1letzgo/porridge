import SwiftData
import SwiftUI

/// Triage: the Inbox one entry at a time. iPhone (and an iPad window of compact width): full screen without the tab
/// bar, the app's own bar with "Done". iPad of regular width (`inSheet`): a page-sized sheet with the system's
/// navigation bar (title "Triage", Done), the card and its buttons at a readable width. File (into the suggested
/// bowl; "Other" picks one), Skip, Delete, and Done for a to-do: the Mac's F, J, ⌫ and D. Every step offers the one
/// undo toast; an entry brought back by Undo is in front again. "Done" ends it.
struct TriageView: View {
    /// iPad of regular width: shown as a sheet with the system's bar.
    var inSheet = false
    /// The entries (latest change first) and bowls (by name) of the app's stock (`NoteStock`).
    private var notes: [Note] { NoteStock.shared?.notes ?? [] }
    private var projects: [NoteFolder] { NoteStock.shared?.projects ?? [] }
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Taken once the entries are there (the Inbox's order at the start).
    @State private var triage: InboxTriage?
    @State private var bowlNote: Note?

    /// iPad sheet: the card, its buttons and the next entries keep to this width.
    private static let readableWidth: CGFloat = 560

    var body: some View {
        Group {
            if inSheet {
                NavigationStack {
                    page
                        .navigationTitle("Triage")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { dismiss() }
                                    .accessibilityIdentifier("TriageEnd")
                            }
                        }
                }
            } else {
                VStack(spacing: 0) {
                    ChromeBar(title: String(localized: "Triage"), systemImage: "bolt.fill", tint: .brandSky) {
                        Button { dismiss() } label: {
                            Text("Done").fontWeight(.semibold).padding(.horizontal, Space.m)
                        }
                        .buttonStyle(ChromePillButtonStyle(fill: .brandSky))
                        .labelStyle(.titleOnly)
                        .accessibilityIdentifier("TriageEnd")
                    }
                    .padding(.bottom, Look.headerGap)
                    page
                }
            }
        }
        .background(Color.appBackground)
        .overlay(alignment: .bottom) {
            UndoToastView().padding(.bottom, Space.l)
        }
        .onAppear {
            if triage == nil { triage = InboxTriage(notes: notes) }
        }
        .sheet(item: $bowlNote) { note in BowlPickerSheet(notes: [note]) }
    }

    /// The counter, the card, its buttons and what comes next; the end once everything was seen.
    @ViewBuilder
    private var page: some View {
        let current = triage?.current(in: notes)
        Group {
            if let triage, let current {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.l) {
                        Text("Entry \(current.index + 1) of \(triage.total) · New")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, Space.pageMargin)
                            .accessibilityIdentifier("TriageCounter")
                        card(current.note)
                            .id(current.note.id)
                            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                        // The appointments its summary suggests, added or dismissed right here (owner, 2026-12-04).
                        let events = BowlSharing.shared.isReadOnly(current.note) ? [] : current.note.pendingEventSuggestions
                        if !events.isEmpty {
                            SuggestedEventsCard(note: current.note, events: events)
                                .id("events-\(current.note.id)")
                                .padding(.horizontal, Space.pageMargin)
                        }
                        buttons(for: current.note)
                        let next = triage.upcoming(in: notes)
                        if !next.isEmpty {
                            VStack(alignment: .leading, spacing: Space.s) {
                                Text("Next")
                                    .font(.footnote.weight(.bold))
                                    .foregroundStyle(.secondary)
                                ForEach(next) { note in
                                    HStack(spacing: Space.m) {
                                        Image(systemName: note.kindSymbol)
                                            .foregroundStyle(.secondary)
                                            .frame(width: 22)
                                        Text(note.displayTitle)
                                            .lineLimit(1)
                                        Spacer(minLength: 0)
                                    }
                                    .font(.subheadline)
                                }
                            }
                            .padding(.horizontal, Space.pageMargin)
                            .padding(.top, Space.s)
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .padding(.top, inSheet ? Look.headerGap : 0)
                    .padding(.bottom, 90)
                    // iPad: a readable width in the middle of the sheet, not the whole width.
                    .frame(maxWidth: inSheet ? Self.readableWidth : .infinity)
                    .frame(maxWidth: .infinity)
                }
            } else if triage != nil {
                finished
            } else {
                Spacer()
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .animation(.snappy, value: current?.note.id)
    }

    // MARK: The entry

    private func card(_ note: Note) -> some View {
        let bowls = projects
        let suggestion = InboxTriage.suggestion(for: note, bowls: bowls)
        let facts = EntryMeta.facts(for: note, context: EntryContext(bowls: bowls))
        let document = note.isDocument ? note.documentInfo.flatMap { $0.isEmpty ? nil : $0 } : nil
        let text = note.summary.map(Self.plain) ?? note.preview
        return VStack(alignment: .leading, spacing: Space.m) {
            HStack(alignment: .top, spacing: Space.m) {
                ThingsRowIcon(systemImage: note.kindSymbol, tint: tint(note))
                    .accessibilityLabel(note.kindName)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(note.displayTitle)
                        .font(.headline)
                        .lineLimit(3)
                    Text(facts)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            if !text.isEmpty {
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(.primary.opacity(0.85))
                    // With the largest text sizes six lines would push File and Skip off the screen.
                    .lineLimit(typeSize.isAccessibilitySize ? 3 : 6)
            }
            if let document {
                Text(document.line)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.brandNavy.readable)
                    // At every text size in up to three lines where one is too narrow, never cut: the amount and the
                    // date came after the sender ("Invoice · Telekom Deutschland · 119,00 € ·…" on an iPhone SE).
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if note.isTodo, let due = note.todoDue {
                Label("Due \(Todos.dueLabel(due))", systemImage: "calendar")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Divider()
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Image(systemName: "sparkles").foregroundStyle(Color.brandProject.readable)
                if let suggestion {
                    // At every text size the bowl's name wraps where the line is too narrow, up to two lines (three
                    // with the largest text sizes), "Other" on the first line's baseline ("Suggested bowl: House &
                    // B…" was cut on an iPhone SE).
                    Text("Suggested bowl: \(suggestion.name)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.brandProject.readable)
                        .lineLimit(typeSize.isAccessibilitySize ? 3 : 2)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("No bowl suggested")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: Space.s)
                Button(String(localized: "Other", comment: "Another bowl than the suggested one")) { bowlNote = note }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.brandNavy.readable)
                    // Whole beside a bowl's name of two lines (the name gives way, not "Other").
                    .fixedSize()
                    .accessibilityIdentifier("TriageOther")
            }
        }
        .padding(Space.cardPadding)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.08), radius: 10, y: 6)
        .padding(.horizontal, Space.pageMargin)
    }

    private func tint(_ note: Note) -> Color {
        Color(note.kindColor)
    }

    /// A summary without its Markdown marks, for a few lines of the card.
    private static func plain(_ markdown: String) -> String {
        markdown.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
            .map { line in
                var line = line
                for mark in ["- [ ] ", "- [x] ", "- ", "* ", "**"] { line = line.replacingOccurrences(of: mark, with: "") }
                return line
            }
            .joined(separator: " ")
    }

    // MARK: Actions

    private func buttons(for note: Note) -> some View {
        let readOnly = BowlSharing.shared.isReadOnly(note)
        let canBeDone = note.isTodo && !note.isDone && !readOnly
        let columns = Array(repeating: GridItem(.flexible(), spacing: Space.s), count: canBeDone ? 4 : 3)
        return LazyVGrid(columns: columns, spacing: Space.s) {
            tile(String(localized: "action.file", defaultValue: "File", comment: "Verb: put the entry into a bowl; not a file"), systemImage: "tray.and.arrow.down.fill", tint: .brandProject, id: "TriageFile") { file(note) }
                .disabled(readOnly)
            tile(String(localized: "Skip"), systemImage: "arrow.right", tint: .secondary, id: "TriageSkip") { skip() }
            tile(String(localized: "Delete"), systemImage: "trash.fill", tint: .red, id: "TriageDelete") {
                withAnimation(.snappy) { Undoable.trash([note], in: context) }
            }
            .disabled(readOnly)
            if canBeDone {
                tile(String(localized: "state.done", defaultValue: "Done", comment: "State of a to-do or a change, and the button that marks a to-do as done; not the button that closes a sheet"), systemImage: "checkmark.square.fill", tint: .brandTask, id: "TriageDone") { done(note) }
            }
        }
        .padding(.horizontal, Space.pageMargin)
    }

    private func tile(_ title: String, systemImage: String, tint: Color, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: Space.xs) {
                Image(systemName: systemImage).font(.title3)
                Text(title).font(.footnote.weight(.bold)).lineLimit(1).minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity, minHeight: 58)
            .foregroundStyle(tint == .secondary ? Color.primary : tint.readable)
            .background((tint == .secondary ? Color.gray : tint).opacity(0.15), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    /// Into the suggestion; without one the bowl list opens.
    private func file(_ note: Note) {
        withAnimation(.snappy) {
            if !InboxTriage.file(note, bowls: projects, in: context) { bowlNote = note }
        }
    }

    private func skip() {
        withAnimation(.snappy) { triage?.advance(in: notes) }
    }

    /// A to-do done stays in the Inbox, ticked: triage moves on past it.
    private func done(_ note: Note) {
        withAnimation(.snappy) {
            triage?.advance(in: notes)
            Undoable.done([note], in: context)
        }
    }

    // MARK: Finished

    private var finished: some View {
        ContentUnavailableView {
            Label("Inbox Triaged", systemImage: "checkmark.circle")
        } description: {
            Text(Inbox.notes(notes).isEmpty
                 ? "Everything new has a place."
                 : "You went through everything new. What you skipped waits in the Inbox.")
        } actions: {
            Button { dismiss() } label: {
                Text("Done").font(.body.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(.brandSky)
            .accessibilityIdentifier("TriageFinish")
        }
        .frame(maxHeight: .infinity)
    }
}
