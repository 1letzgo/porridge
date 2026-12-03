import SwiftData
import SwiftUI

// Search and Chat as one page (owner, 2026-12-01: "Chat und Search zu einer einheitlichen Oberfläche verschmelzen",
// design A): the answer card above the results, the whole conversation in their place (Open Chat), the empty Search
// with "Recent" (searches and chats in one list) and "Try Asking", and All Chats. The field on top is the only one: it
// searches as one types and asks only with "Ask" (`SearchPane`).

/// One message of a chat: the question as a bubble on the right, the answer with the changes it proposes and the
/// entries it was taken from as pills (`ChatSourcePill`).
struct ChatMessageView: View {
    let entry: ChatEntry
    let notes: [Note]
    var onOpen: (UUID) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        switch entry.role {
        case .user:
            Text(entry.text)
                .font(.body)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .padding(Space.boxPadding)
                .background(Color.brandSky.opacity(0.16), in: RoundedRectangle(cornerRadius: Look.cardRadius, style: .continuous))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 48)
        case .assistant:
            VStack(alignment: .leading, spacing: Space.m) {
                ChatAnswerText(entry: entry)
                ChatSourceRow(sources: entry.sources, notes: notes, onOpen: onOpen)
            }
            .padding(.vertical, Space.xs)
            .padding(.trailing, Space.xxl)
        }
    }
}

/// The text of an answer (or what went wrong) with the changes it proposes, to confirm.
struct ChatAnswerText: View {
    let entry: ChatEntry

    var body: some View {
        if entry.isError {
            Label(entry.text, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(Color.brandDangerText)
        } else {
            MarkdownText(markdown: entry.text)
                .frame(maxWidth: .infinity, alignment: .leading)
            ChatActionCards(entryID: entry.id)
        }
    }
}

/// The entries an answer was taken from: in a row that scrolls; with the largest text sizes one under the other, each
/// whole, and not in a scroll view (one without axes took no height of its own and showed the pills as a thin strip).
struct ChatSourceRow: View {
    let sources: [ChatSource]
    let notes: [Note]
    var onOpen: (UUID) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if !sources.isEmpty {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Space.s) {
                    ForEach(sources) { source in ChatSourcePill(source: source, note: note(source), large: true, onOpen: onOpen) }
                }
                .fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Space.s) {
                        ForEach(sources) { source in ChatSourcePill(source: source, note: note(source), large: false, onOpen: onOpen) }
                    }
                }
            }
        }
    }

    private func note(_ source: ChatSource) -> Note? { notes.first { $0.id == source.noteID } }
}

/// A source of an answer as a pill: the kind of the entry and its title (cut after one line, three with the largest
/// text sizes). An entry gone since (deleted, or a copy of a bowl that was left) is shown, not opened.
struct ChatSourcePill: View {
    let source: ChatSource
    let note: Note?
    let large: Bool
    var onOpen: (UUID) -> Void

    var body: some View {
        Button { onOpen(source.noteID) } label: {
            HStack(alignment: large ? .firstTextBaseline : .center, spacing: Space.s) {
                // The kind of the entry it comes from (`checklist` for a to-do), or a page when it is gone.
                Image(systemName: note?.kindSymbol ?? "doc.text").font(.caption.weight(.bold))
                Text(source.title)
                    .lineLimit(large ? 3 : 1)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: large)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color.brandNavy)
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.chipVertical)
            .chunkyPill(fill: .brandSky)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(note == nil)
        .opacity(note == nil ? 0.5 : 1)
        .accessibilityLabel(String(localized: "Source: \(source.title)"))
        .accessibilityHint(note == nil ? "The entry is gone" : "Opens the entry")
        .accessibilityIdentifier("ChatSource")
    }
}

/// While the model answers.
struct ChatThinkingRow: View {
    var body: some View {
        HStack(spacing: Space.m) {
            ProgressView()
            Text(ChatService.shared.status.isEmpty ? String(localized: "Thinking…") : ChatService.shared.status)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.vertical, Space.s)
        .accessibilityElement(children: .combine)
    }
}

/// Which model answers, and a quick way to choose another: the same choice as "Chat Model" in Settings. Quiet, in the
/// answer's head.
struct ChatModelMenu: View {
    @State private var chatModel = SummaryModel.chatChoice
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let models = SummaryModel.available
        if !models.isEmpty {
            Menu {
                Picker("Chat Model", selection: Binding(get: { chatModel }, set: {
                    chatModel = $0
                    SummaryModel.chatChoice = $0
                })) {
                    Text("Same as Default (\(SummaryModel.current.name))").tag(SummaryModel?.none)
                    ForEach(models) { model in
                        Text(model.menuTitle).tag(Optional(model))
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                HStack(spacing: Space.xs) {
                    Image(systemName: SummaryModel.chat.isLocal ? "cpu" : "cloud").font(.caption2.weight(.bold))
                    Text(SummaryModel.chat.name).lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                    Image(systemName: "chevron.down").font(.caption2.weight(.bold))
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .id(chatModel?.id ?? "default")
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .accessibilityLabel("Chat Model")
            .accessibilityValue(SummaryModel.chat.name)
        }
    }
}

/// What a cloud model is sent, under the answer (none with a model on this device).
struct ChatSendsHint: View {
    var body: some View {
        if let hint = SummaryModel.chat.sendsHint(String(localized: "question and excerpts of your notes", comment: "What a cloud model is sent: “The … goes to your server.”")) {
            Text(hint)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The answer card while the field holds another search than its question's (`SearchAsk.cardWaits`): one line with
/// the question, so the results stand on top; a tap opens the card again for this search.
struct SearchAnswerLine: View {
    let thread: ChatThread
    var onShow: () -> Void

    var body: some View {
        let question = NoteStock.shared?.chatEntries(of: thread.id).last { $0.role == .user }?.text ?? thread.title
        Button(action: onShow) {
            HStack(spacing: Space.s) {
                Image(systemName: "sparkles").foregroundStyle(Color.brandNavy)
                Text(question)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: Space.xs) {
                    Text("Answer")
                    Image(systemName: "chevron.down").imageScale(.small)
                }
                .fontWeight(.semibold)
                .foregroundStyle(Color.brandNavy)
                .fixedSize()
            }
            .font(.subheadline)
            .padding(.horizontal, Space.l)
            .frame(minHeight: 44)
            .background(Color.appSecondaryBackground, in: RoundedRectangle(cornerRadius: Look.cardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Look.cardRadius, style: .continuous)
                    .strokeBorder(Color.brandSky.opacity(0.55), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Answer to “\(question)”"))
        .accessibilityHint("Shows the answer again")
        .accessibilityIdentifier("SearchAnswerLine")
    }
}

/// The answer on Search, above Go To and the results: the last question of the chat, its answer (or the model at
/// work, or what went wrong) with its changes and sources, then Follow-up (the field asks in this chat), "N Sources"
/// (the results become exactly those entries, again to undo) and Open Chat (the whole conversation on this page).
struct SearchAnswerCard: View {
    let thread: ChatThread
    let notes: [Note]
    let projects: [NoteFolder]
    let sourcesOnly: Bool
    let followsUp: Bool
    var onOpen: (UUID) -> Void
    var onFollowUp: () -> Void
    var onSources: () -> Void
    var onOpenChat: () -> Void
    var onClose: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private var entries: [ChatEntry] { NoteStock.shared?.chatEntries(of: thread.id) ?? [] }

    var body: some View {
        let all = entries
        let questionIndex = all.lastIndex { $0.role == .user }
        let question = questionIndex.map { all[$0] }
        let answer = all.last.flatMap { $0.role == .assistant ? $0 : nil }
        let thinking = ChatService.shared.thinking == thread.id
        let sources = answer?.sources ?? []
        VStack(alignment: .leading, spacing: Space.s) {
            head
            if let question {
                Text(question.text)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(typeSize.isAccessibilitySize ? 6 : 3)
                    .accessibilityLabel(String(localized: "Question: \(question.text)"))
            }
            if thinking {
                ChatThinkingRow()
            } else if let answer {
                ChatAnswerText(entry: answer)
                ChatSourceRow(sources: sources, notes: notes, onOpen: onOpen)
            }
            ChatSendsHint()
            // Side by side where they fit, else one under the other (large text sizes).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.s) {
                    followUpButton
                    sourcesButton(sources.count)
                    openChatButton
                }
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: Space.s) {
                        followUpButton
                        sourcesButton(sources.count)
                    }
                    openChatButton
                }
                VStack(alignment: .leading, spacing: 0) {
                    followUpButton
                    sourcesButton(sources.count)
                    openChatButton
                }
            }
        }
        .padding(Space.cardPadding)
        .background(Color.appSecondaryBackground, in: RoundedRectangle(cornerRadius: Look.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Look.cardRadius, style: .continuous)
                .strokeBorder(Color.brandSky.opacity(0.55), lineWidth: 1.5)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Answer")
        .accessibilityIdentifier("SearchAnswer")
    }

    private var followUpButton: some View {
        footButton(followsUp ? String(localized: "Following Up") : String(localized: "Follow-up"), symbol: "arrowshape.turn.up.left",
                   on: followsUp, id: "AnswerFollowUp", action: onFollowUp)
            .accessibilityHint("Asks the next question in this chat")
    }

    @ViewBuilder
    private func sourcesButton(_ count: Int) -> some View {
        if count > 0 {
            footButton(count == 1 ? String(localized: "1 Source") : String(localized: "\(count) Sources"),
                       symbol: "line.3.horizontal.decrease", on: sourcesOnly, id: "AnswerSources", action: onSources)
                .accessibilityHint(sourcesOnly ? "Shows all results again" : "Shows only the entries this answer comes from")
        }
    }

    private var openChatButton: some View {
        footButton(String(localized: "Open Chat"), symbol: "bubble.left.and.bubble.right", on: false, id: "AnswerOpenChat", action: onOpenChat)
            .accessibilityHint("Shows the whole conversation")
    }

    /// "✦ Porridge", what it was asked about, the close button. At the accessibility text sizes the chat's name has a
    /// line of its own under them (beside them "Porridge" broke after every letter on an iPhone SE).
    private var head: some View {
        let brand = HStack(spacing: Space.xs) {
            Image(systemName: "sparkles")
            Text("Porridge").lineLimit(1)
        }
        .font(.cardTitle)
        .foregroundStyle(Color.brandNavy)
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        let name = Text(SearchAsk.chatName(thread.projectID, bowls: projects))
            .font(.subheadline)
            .foregroundStyle(.secondary)
        let close = Button(action: onClose) {
            Image(systemName: "xmark.circle.fill")
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close Answer")
        .accessibilityIdentifier("AnswerClose")
        return Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    HStack(spacing: Space.s) {
                        brand
                        Spacer(minLength: 0)
                        close.padding(.vertical, -10)
                    }
                    name.lineLimit(3)
                }
            } else {
                HStack(spacing: Space.s) {
                    brand
                    name.lineLimit(1)
                    Spacer(minLength: 0)
                    close
                }
                .padding(.vertical, -10)
            }
        }
    }

    private func footButton(_ title: String, symbol: String, on: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Space.xs) {
                Image(systemName: symbol)
                Text(title)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(on ? Color.brandOnNavy : Color.brandNavy)
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.chipVertical)
            .background(on ? Color.brandNavy : Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            // At the accessibility text sizes a word too wide for the card wraps (the card stood 6 pt past an
            // iPhone SE's edges); otherwise each button keeps its one line.
            .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
}

/// Open Chat: the whole conversation on Search in place of the results; the field on top asks in it. Without a chat,
/// a new chat's start (the empty Search's "Recent" and "Try Asking").
struct SearchConversation<Start: View>: View {
    let thread: ChatThread?
    let notes: [Note]
    var onOpen: (UUID) -> Void
    var onAllChats: () -> Void
    var onDismissKeyboard: () -> Void
    @ViewBuilder var start: Start

    private var entries: [ChatEntry] {
        guard let id = thread?.id else { return [] }
        return NoteStock.shared?.chatEntries(of: id) ?? []
    }

    var body: some View {
        if thread == nil {
            start
        } else {
            let thinking = thread != nil && ChatService.shared.thinking == thread?.id
            // All Chats and the model stand above the conversation, not in it: in the scroll view (anchored at the
            // bottom, its lazy rows still being measured) the first tap on the iPad only stopped the scroll settling
            // and All Chats answered the second (test run on 6b70239).
            VStack(spacing: 0) {
                HStack(spacing: Space.m) {
                    Button("All Chats", action: onAllChats)
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                        .accessibilityIdentifier("ConversationAllChats")
                    Spacer(minLength: Space.s)
                    ChatModelMenu()
                }
                .padding(.horizontal, Space.pageMargin)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: Space.l) {
                            ChatSendsHint()
                            ForEach(entries) { entry in
                                ChatMessageView(entry: entry, notes: notes, onOpen: onOpen).id(entry.id)
                            }
                            if thinking { ChatThinkingRow().id("thinking") }
                            Color.clear.frame(height: 4).id("end")
                        }
                        .padding(.horizontal, Space.pageMargin)
                        .padding(.top, Space.xs)
                    }
                    .defaultScrollAnchor(.bottom, for: .initialOffset)
                    .defaultScrollAnchor(.top, for: .alignment)
                    .scrollDismissesKeyboard(.interactively)
                    .contentShape(Rectangle())
                    .simultaneousGesture(TapGesture().onEnded { onDismissKeyboard() })
                    .accessibilityIdentifier("ChatConversation")
                    .onChange(of: entries.count) { withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
                    .onChange(of: thinking) { withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
                }
            }
            .onDisappear { ChatService.shared.release() }
        }
    }
}

/// The empty Search: "Recent" (the searches of this device and the chats, the latest first, with All Chats),
/// "Try Asking" (a tap asks, as "Ask" does) and the tags. Above them the answer card, when one is open.
///
/// A card list as every other page (owner, 2026-12-03: "Die Seite ist mit Überschriften etc schlecht am Rest
/// orientiert"): its sections under `ListHeader` (All Chats the button at the end of "Recent"), Recent's lines the
/// rows of Go To (`SearchAskRow`, `cardListRow`), the questions flat panels and the tags the chips of the search's bar.
struct SearchHome<Card: View>: View {
    let recent: [SearchAsk.RecentItem]
    let threads: [ChatThread]
    let projects: [NoteFolder]
    let tags: [(key: String, name: String, count: Int)]
    /// Whether the answer card stands above the sections (the first heading then keeps its air above it).
    var hasCard = false
    var onSearch: (String) -> Void
    var onChat: (UUID) -> Void
    var onAllChats: () -> Void
    var onClearSearches: () -> Void
    var onExample: (String) -> Void
    var onTag: (String) -> Void
    var onDismissKeyboard: () -> Void
    @ViewBuilder var card: Card

    static var examples: [String] {
        [
            String(localized: "What did we decide in the last meetings?"),
            String(localized: "Which tasks are still open?"),
            String(localized: "Summarize what came in this week"),
        ]
    }

    /// A row of the list that is no line of it (the card, the questions, the tags): no separator, no row ground.
    private func freeRow(top: CGFloat, bottom: CGFloat) -> EdgeInsets {
        EdgeInsets(top: top, leading: Space.pageMargin, bottom: bottom, trailing: Space.pageMargin)
    }

    var body: some View {
        let showsRecent = !recent.isEmpty || !threads.isEmpty
        let hasSearches = recent.contains { if case .search = $0 { true } else { false } }
        List {
            if hasCard {
                Section {
                    // Right under the chips' gap (`Look.headerGap`), no air of its own above it.
                    card
                        .listRowInsets(freeRow(top: 0, bottom: Space.s))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }
            if showsRecent {
                CardSection {
                    ForEach(recent, id: \.self) { item in
                        row(item)
                            .cardListRow()
                            .lastInSection(item == recent.last)
                    }
                    if hasSearches {
                        Button("Clear Recent Searches", action: onClearSearches)
                            .font(.note)
                            .foregroundStyle(.secondary)
                            .frame(minHeight: Space.minTarget)
                            .listRowInsets(freeRow(top: 0, bottom: 0))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                } header: {
                    ListHeader(
                        title: String(localized: "Recent"), tint: .brandNavy, isFirst: !hasCard,
                        action: threads.isEmpty ? nil : ListHeader.Action(title: String(localized: "All Chats"), id: "RecentAllChats", perform: onAllChats)
                    )
                }
            }
            CardSection {
                ForEach(Self.examples, id: \.self) { example in
                    Button { onExample(example) } label: {
                        Text(example)
                            .font(.subheadline)
                            .foregroundStyle(Color.accentColor)
                            .multilineTextAlignment(.leading)
                            .flatPanel(.brandSky, padding: Space.boxPadding)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(freeRow(top: Space.xs, bottom: Space.xs))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .accessibilityHint("Asks Porridge this question")
                    .accessibilityIdentifier("TryAsking")
                }
            } header: {
                ListHeader(title: String(localized: "Try Asking"), tint: .brandNavy, isFirst: !hasCard && !showsRecent)
            }
            if tags.isEmpty {
                Text("Type to search your entries, go to a place, smart filter or bowl; Ask puts it to Porridge. Tags show up here once you have some.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .listRowInsets(freeRow(top: Space.m, bottom: Space.l))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } else {
                CardSection {
                    FlowLayout(spacing: Space.controlGap) {
                        ForEach(tags, id: \.key) { tag in
                            Button { onTag(tag.name) } label: {
                                Text("#\(tag.name)")
                                    .font(.control)
                                    .foregroundStyle(Color.brandNavy)
                                    .padding(.horizontal, Space.chipHorizontal)
                                    .padding(.vertical, Space.chipVertical)
                                    .chunkyPill(fill: .brandSky)
                                    .chipTapTarget()
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .listRowInsets(freeRow(top: Space.xs, bottom: Space.l))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                } header: {
                    ListHeader(title: String(localized: "Tags"), count: tags.count, tint: .brandNavy)
                }
            }
        }
        .cardList()
        .scrollDismissesKeyboard(.interactively)
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { onDismissKeyboard() })
    }

    @ViewBuilder
    private func row(_ item: SearchAsk.RecentItem) -> some View {
        switch item {
        case .search(let line):
            Button { onSearch(line) } label: {
                SearchAskRow(title: line, subtitle: String(localized: "Search"), systemImage: "clock.arrow.circlepath", tint: .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("RecentSearch")
        case .chat(let id):
            if let thread = threads.first(where: { $0.id == id }) {
                Button { onChat(id) } label: {
                    SearchAskRow(
                        title: thread.title.isEmpty ? String(localized: "New Chat") : thread.title,
                        subtitle: String(localized: "Chat") + " · " + SearchAsk.chatName(thread.projectID, bowls: projects) + " · "
                            + thread.updatedAt.formatted(.dateTime.day().month(.abbreviated).hour().minute()),
                        systemImage: "bubble.left.and.bubble.right.fill", tint: .brandNavy
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("RecentChat")
            }
        }
    }
}

/// All Chats on Search, the latest on top: a tap opens one, a swipe or a long press deletes it (it asks first, and the
/// undo toast brings it back with its answers).
struct AllChatsList: View {
    let threads: [ChatThread]
    let projects: [NoteFolder]
    let openID: UUID?
    var onOpen: (ChatThread) -> Void
    var onDeleted: (UUID) -> Void
    @Environment(\.modelContext) private var context
    @State private var deleting: ChatThread?

    var body: some View {
        List {
            ForEach(threads) { thread in
                Button { onOpen(thread) } label: {
                    HStack(alignment: .top, spacing: Space.m) {
                        ThingsRowIcon(systemImage: "bubble.left.and.bubble.right.fill", tint: .brandNavy)
                        VStack(alignment: .leading, spacing: Space.xs) {
                            Text(thread.title.isEmpty ? String(localized: "New Chat") : thread.title)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(SearchAsk.chatName(thread.projectID, bowls: projects) + " · " + thread.updatedAt.formatted(.dateTime.day().month(.abbreviated).hour().minute()))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if thread.id == openID {
                            Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(Color.brandNavy)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .cardListRow()
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) { deleting = thread } label: { Label("Delete", systemImage: "trash") }
                }
                .contextMenu {
                    Button(role: .destructive) { deleting = thread } label: { Label("Delete Chat", systemImage: "trash") }
                }
                .accessibilityAction(named: "Delete Chat") { deleting = thread }
            }
        }
        .cardList()
        .overlay {
            if threads.isEmpty {
                EmptyStateView(title: String(localized: "No Chats Yet"), message: String(localized: "Type a question in Search and tap Ask."), systemImage: "bubble.left.and.bubble.right")
            }
        }
        .alert(
            "Delete “\(deleting.map { $0.title.isEmpty ? String(localized: "New Chat") : $0.title } ?? "")”?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { thread in
            Button("Delete Chat", role: .destructive) { delete(thread) }
            Button("Cancel", role: .cancel) { deleting = nil }
        } message: { _ in
            Text("Its questions and answers are deleted from this iPhone. You can undo this right after.")
        }
    }

    /// Deleted with the one undo toast (`ChatDeletion`): the chat comes back with its answers and their changes.
    private func delete(_ thread: ChatThread) {
        let id = thread.id
        ChatDeletion.delete(thread, in: context)
        onDeleted(id)
        deleting = nil
    }
}
