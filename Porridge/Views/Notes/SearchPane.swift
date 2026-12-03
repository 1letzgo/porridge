import SwiftUI

/// A tag as a chip in the search field.
struct TagToken: Identifiable, Hashable {
    let name: String
    var id: String { name.lowercased() }

    /// The tags of the notes with how many notes have them, by name.
    static func counts(_ notes: [Note]) -> [(key: String, name: String, count: Int)] {
        var order: [String] = []
        var names: [String: String] = [:]
        var counts: [String: Int] = [:]
        for note in notes {
            for tag in note.tags {
                let key = tag.lowercased()
                if names[key] == nil { names[key] = tag; order.append(key) }
                counts[key, default: 0] += 1
            }
        }
        return order.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { (key: $0, name: names[$0]!, count: counts[$0]!) }
    }
}

/// The kinds of elements the search can be narrowed to.
enum SearchKind: CaseIterable {
    case todos, meetings, notes, links, images, files

    var title: LocalizedStringKey {
        switch self {
        case .todos: "Open To-dos"
        case .meetings: "Meetings"
        case .notes: "Notes"
        case .links: "Links"
        case .images: "Images"
        case .files: "Files"
        }
    }

    /// The title as a string (VoiceOver's value of the kind menu).
    var name: String {
        switch self {
        case .todos: String(localized: "Open To-dos")
        case .meetings: String(localized: "Meetings")
        case .notes: String(localized: "Notes")
        case .links: String(localized: "Links")
        case .images: String(localized: "Images")
        case .files: String(localized: "Files")
        }
    }

    /// The kind it finds (`EntryKind.searchKinds`): Open To-dos are the to-dos not done.
    var kind: EntryKind {
        switch self {
        case .todos: .todo
        case .meetings: .meeting
        case .notes: .note
        case .links: .link
        case .images: .image
        case .files: .document
        }
    }

    /// The entry is found under it: its kind (a done to-do under Notes) or what it holds (`EntryKind.searchKinds`).
    func matches(_ note: Note) -> Bool {
        EntryKind.searchKinds(of: note).contains(kind)
    }
}

/// Search & Ask (owner, 2026-12-01, design A: Chat and Search are one page): the one field on top, where it looks
/// (Everywhere, the Inbox, a bowl: the search's and the question's scope alike) and the kinds as chips, the tags that
/// fit what is typed, and below what the page shows (`content`: the empty Search, the answer card over the results,
/// the conversation or All Chats). Typing only searches; "✦ Ask" in the field (the iPad: the first chip) asks Porridge,
/// Return never does. On Follow-up and in the conversation the field is the question field ("Ask a follow-up…"), the
/// search text waits until it is the search's again.
struct SearchPane<Content: View>: View {
    @Binding var text: String
    @Binding var tokens: [TagToken]
    @Binding var kind: SearchKind?
    @Binding var scope: SearchAsk.Scope
    /// The bowls to look in (active ones, in the order of the Bowls place).
    let bowls: [NoteFolder]
    /// Every bowl, for the name of the chosen one.
    let allBowls: [NoteFolder]
    let tags: [(key: String, name: String, count: Int)]
    /// The field asks (Follow-up, the conversation): its words and no kinds.
    var asks = false
    /// The kinds as chips: not on All Chats, whose list they do not filter (typing there goes back to the results).
    var showsKinds = true
    /// What Ask does now: a follow-up in the open chat, or a new chat.
    var continuesChat = false
    /// Follow-up from the card (not the conversation): the clear button leaves it, also with nothing typed.
    var followsUp = false
    /// Ask can be pressed (something typed, no answer being made).
    var canAsk = false
    var onAsk: () -> Void = {}
    /// Return in the field: what was typed is kept as a recent search (it never asks).
    var onSubmit: () -> Void = {}
    /// The field's clear button while it asks: back to the search.
    var onStopAsking: () -> Void = {}
    /// Changed to give the field the keyboard (Follow-up, a new chat's start).
    var focusRequest = 0
    /// iPad of regular width: the field is the system's (`SystemSearchField`, in the navigation bar); only the chips
    /// (with Ask first) stay here.
    var usesSystemField = false
    @ViewBuilder var content: Content

    @FocusState private var focused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    private var openTags: [(key: String, name: String, count: Int)] {
        let taken = Set(tokens.map(\.id))
        return tags.filter { !taken.contains($0.key) }
    }

    /// Tags that fit what is typed.
    private var matchingTags: [(key: String, name: String, count: Int)] {
        guard !asks else { return [] }
        let typed = text.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard !typed.isEmpty else { return [] }
        return openTags.filter { $0.name.localizedCaseInsensitiveContains(typed) }
    }

    private var placeholder: LocalizedStringKey {
        asks ? (continuesChat ? "Ask a follow-up…" : "Ask Porridge…") : "Search or Ask"
    }

    var body: some View {
        content
            .onChange(of: focusRequest) { focused = true }
            // The field and its chips: a bar for the empty views below (`emptyStateBar`); on an iPad over the top of
            // the results (`pageTopBar`), under the page's inline title (`NotesView.listColumn`).
            .pageTopBar(onPad: .over) {
                VStack(spacing: Space.s) {
                    if !usesSystemField {
                        field
                            .padding(.horizontal, Space.pageMargin)
                    }

                    if typeSize.isAccessibilitySize {
                        // The largest text sizes: chips that wrap (the kinds in one menu), nothing cut off at the edge.
                        FlowLayout(spacing: Space.s) {
                            if usesSystemField, canAsk { askChip }
                            scopeChip
                            if !asks, showsKinds { kindMenuChip }
                        }
                        .padding(.horizontal, Space.pageMargin)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: Space.s) {
                                if usesSystemField, canAsk { askChip }
                                scopeChip
                                if !asks, showsKinds {
                                    ForEach(SearchKind.allCases, id: \.self) { option in kindChip(option) }
                                }
                            }
                            .padding(.horizontal, Space.pageMargin)
                            .chipRowInside()
                        }
                        .padding(.vertical, -Space.chipTapInset)
                    }

                    if !matchingTags.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: Space.s) {
                                ForEach(matchingTags.prefix(20), id: \.key) { tag in chip(tag) }
                            }
                            .padding(.horizontal, Space.pageMargin)
                            .padding(.bottom, Space.xxs)
                            .chipRowInside()
                        }
                        .padding(.vertical, -Space.chipTapInset)
                    }
                }
                // Below the chips the page's gap, as under a bowl's kinds and the settings' areas: the first heading
                // (or the answer card) starts right there (owner, 2026-12-03: "padding search ... sollte im standard sein").
                .padding(.bottom, Look.headerGap)
                .emptyStateBar()
            }
    }

    /// "✦ Ask": puts what is typed to Porridge (in the field on a phone, the first chip on an iPad).
    private var askButtonLabel: some View {
        HStack(spacing: Space.xs) {
            Image(systemName: "sparkles")
            Text("Ask")
        }
            .font(.subheadline.weight(.bold))
            .foregroundStyle(Color.brandOnFill)
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.chipVertical)
            .background(Color.brandSky, in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .fixedSize()
    }

    private var askChip: some View {
        Button(action: onAsk) { askButtonLabel }
            .buttonStyle(.plain)
            .accessibilityLabel("Ask Porridge")
            .accessibilityHint(continuesChat ? "Asks this in the open chat" : "Asks Porridge about what is typed")
            .accessibilityIdentifier("SearchAskButton")
    }

    /// Where the search looks: Everywhere, the Inbox or one bowl. "Ask Porridge" asks about the same.
    private var scopeChip: some View {
        Menu {
            Picker("Search In", selection: $scope) {
                Label("Everywhere", systemImage: "square.grid.2x2").tag(SearchAsk.Scope.everywhere)
                Label("Inbox", systemImage: "tray.fill").tag(SearchAsk.Scope.inbox)
                ForEach(bowls) { bowl in
                    Label(bowl.name, systemImage: "folder").tag(SearchAsk.Scope.bowl(Projects.key(bowl)))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            let isOn = scope != .everywhere
            HStack(spacing: Space.xs) {
                Text(SearchAsk.searchName(scope, bowls: allBowls)).lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
            }
            .font(.control)
            .foregroundStyle(isOn ? Color.brandOnNavy : Color.brandNavy)
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.chipVertical)
            .background(isOn ? Color.brandNavy : Color.brandSky.opacity(0.18), in: Capsule())
            .chipTapTarget()
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("Search In")
        .accessibilityValue(SearchAsk.searchName(scope, bowls: allBowls))
    }

    /// The kinds as one menu chip ("All Kinds ⌄", or the chosen kind filled), for the largest text sizes.
    private var kindMenuChip: some View {
        Menu {
            Picker("Kind", selection: $kind.animation(.snappy)) {
                Text("All Kinds").tag(SearchKind?.none)
                ForEach(SearchKind.allCases, id: \.self) { option in Text(option.title).tag(Optional(option)) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            let isOn = kind != nil
            HStack(spacing: Space.xs) {
                Text(kind?.name ?? String(localized: "All Kinds")).lineLimit(2)
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
            }
            .font(.control)
            .foregroundStyle(isOn ? Color.brandOnNavy : Color.brandNavy)
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.chipVertical)
            .background(isOn ? Color.brandNavy : Color.brandSky.opacity(0.18), in: Capsule())
            .chipTapTarget()
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("Kind")
        .accessibilityValue(kind?.name ?? String(localized: "All Kinds"))
    }

    private func kindChip(_ option: SearchKind) -> some View {
        let isOn = kind == option
        return Button {
            withAnimation(.snappy) { kind = isOn ? nil : option }
        } label: {
            Text(option.title)
                .font(.control)
                .foregroundStyle(isOn ? Color.brandOnNavy : Color.brandNavy)
                .padding(.horizontal, Space.m)
                .padding(.vertical, Space.chipVertical)
                .background(isOn ? Color.brandNavy : Color.brandSky.opacity(0.18), in: Capsule())
                .chipTapTarget()
        }
        .buttonStyle(.plain)
    }

    private func chip(_ tag: (key: String, name: String, count: Int)) -> some View {
        Button {
            tokens.append(TagToken(name: tag.name))
            text = ""
        } label: {
            Text("#\(tag.name)")
                .font(.control)
                .foregroundStyle(Color.brandNavy)
                .padding(.horizontal, Space.m)
                .padding(.vertical, Space.chipVertical)
                .chunkyPill(fill: .brandSky)
                .chipTapTarget()
        }
        .buttonStyle(.plain)
    }

    private var field: some View {
        HStack(spacing: Space.s) {
            Image(systemName: asks ? "sparkles" : "magnifyingglass")
                .foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Space.s) {
                    ForEach(asks ? [] : tokens) { token in
                        Button { tokens.removeAll { $0.id == token.id } } label: {
                            HStack(spacing: Space.xs) {
                                Text("#\(token.name)")
                                Image(systemName: "xmark").font(.caption2.weight(.bold))
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.brandNavy)
                            .padding(.horizontal, Space.m)
                            .padding(.vertical, Space.xs)
                            .background(Color.brandSky.opacity(0.4), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove #\(token.name)")
                    }
                    TextField(placeholder, text: $text)
                        .focused($focused)
                        .submitLabel(asks ? .done : .search)
                        .onSubmit { if !asks { onSubmit() } }
                        .autocorrectionDisabled()
                        .frame(minWidth: 90)
                        .accessibilityIdentifier("SearchField")
                }
            }
            if !text.isEmpty || !tokens.isEmpty || followsUp {
                Button {
                    // While it asks: the first press clears the words, one on the empty field leaves Follow-up.
                    if asks, text.isEmpty { onStopAsking() }
                    if !asks { tokens = [] }
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        .frame(minWidth: 30, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(followsUp && text.isEmpty ? "Stop Follow-up" : "Clear Text")
            }
            if canAsk {
                askChip
            }
        }
        .padding(.leading, Space.l)
        .padding(.trailing, canAsk ? Space.xs : Space.l)
        .padding(.vertical, typeSize.isAccessibilitySize ? Space.s : 0)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .frame(minHeight: 44)
        .background(Color.appBackground, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.brandNavy.opacity(0.25), lineWidth: 1))
    }
}

/// iPad of regular width: the system's search field for Search & Ask, at the top of the list column under the large
/// title, with the picked tags as its tokens (removed with the field's own delete key or its clear button). Return keeps
/// the search (`onSubmit`); ⌘F gives it the focus (`focused`).
struct SystemSearchField: ViewModifier {
    let isOn: Bool
    @Binding var text: String
    @Binding var tokens: [TagToken]
    var focused: FocusState<Bool>.Binding
    /// Whether the system's search is presented (active, with its Cancel). Ended when the page under it changes
    /// (the conversation, All Chats): an active search with an empty field obscures the column, and the first tap on
    /// it only ended the search (iPad, All Chats answered the second tap; test run on afc0fe8).
    @Binding var isPresented: Bool
    /// "Search or Ask", or while the field asks (Follow-up, the conversation) "Ask a follow-up…" / "Ask Porridge…".
    var prompt: LocalizedStringKey = "Search or Ask"
    var onSubmit: () -> Void

    func body(content: Content) -> some View {
        if isOn {
            content
                .searchable(
                    text: $text, tokens: $tokens, isPresented: $isPresented, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: Text(prompt)
                ) { token in
                    Text("#\(token.name)")
                }
                .searchFocused(focused)
                .autocorrectionDisabled()
                .onSubmit(of: .search, onSubmit)
        } else {
            content
        }
    }
}

/// A row of Search & Ask that is not an entry: the Go To rows.
struct SearchAskRow: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // With the largest text sizes the row is tall: the icon stays by the first line.
        HStack(alignment: typeSize.isAccessibilitySize ? .top : .center, spacing: Space.m) {
            ThingsRowIcon(systemImage: systemImage, tint: tint)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(title)
                    .foregroundStyle(.primary)
                    .lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Chips side by side, wrapping into lines.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                y += rowHeight + spacing
                x = 0
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += rowHeight + spacing
                x = bounds.minX
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// iPad: a list that ends at the top of the docked software keyboard instead of reaching down under it. The keyboard's
/// frame (its notifications, in the screen's coordinates) is turned into the window's and compared with the list's own
/// frame; the list keeps out of the keyboard's safe area itself, so the room is not taken twice. A floating keyboard and
/// a hardware keyboard's shortcut bar leave the list as it is.
private struct EndsAboveKeyboard: ViewModifier {
    @State private var keyboard: CGRect = .null
    @State private var frame: CGRect = .zero

    private var overlap: CGFloat {
        guard !keyboard.isNull, keyboard.height > 120, keyboard.width >= frame.width else { return 0 }
        return max(0, frame.maxY - keyboard.minY)
    }

    func body(content: Content) -> some View {
        content
            .padding(.bottom, overlap)
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
                guard let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
                keyboard = Self.inWindow(end)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                keyboard = .null
            }
    }

    /// The keyboard's frame in the key window's coordinates (a window of Stage Manager is not the screen).
    private static func inWindow(_ screenFrame: CGRect) -> CGRect {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
        guard let window else { return screenFrame }
        let converted = window.convert(screenFrame, from: window.screen.coordinateSpace)
        // Off the window (put away below it): no keyboard.
        return converted.minY >= window.bounds.maxY ? .null : converted
    }
}

extension View {
    /// iPad (`isOn`): the list ends above the docked keyboard (`EndsAboveKeyboard`); elsewhere as it is.
    @ViewBuilder
    func endsAboveKeyboard(_ isOn: Bool) -> some View {
        if isOn {
            modifier(EndsAboveKeyboard())
        } else {
            self
        }
    }
}
