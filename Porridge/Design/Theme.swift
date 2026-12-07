import SwiftUI
import UIKit

extension Color {
    static let brandSky = Color("BrandSky")
    static let brandNavy = Color("BrandNavy")
    /// Saved links.
    static let brandLink = Color("BrandLink")
    /// Projects: violet.
    static let brandProject = Color("BrandProject")
    /// Check boxes in summaries: a fresh green next to the sky blue.
    static let brandTask = Color("BrandTask")

    // Sky, orange and green are too light for text and symbols on a white page: these are their readable forms.
    static let brandSkyText = Color("BrandSkyText")
    static let brandLinkText = Color("BrandLinkText")
    static let brandTaskText = Color("BrandTaskText")
    /// The green as small text that must read on its own (the agenda's "Today"): 4.5:1 and more on the page, where
    /// `brandTaskText` reaches about 4.4:1 in light mode.
    static let brandTaskStrongText = Color("BrandTaskStrongText")
    static let brandDangerText = Color("BrandDangerText")
    /// Violet as text: bowl names, "✦ Bowl", who changed what.
    static let brandProjectText = Color("BrandProjectText")
    /// The fill of the one undo toast (navy, lighter in dark mode); its text is white.
    static let toastFill = Color("ToastFill")

    /// Symbols and text on a full fill of sky, orange or green.
    static let brandOnFill = Color("BrandOnFill")
    /// Symbols and text on a full fill of navy or the accent color, which turn light in dark mode.
    static let brandOnNavy = Color("BrandOnNavy")

    // The surfaces of direction 3 (`DESIGN.md › Surfaces`).
    /// The pale blue ground of the week bar and of the segments of an entry.
    static let surfaceStrip = Color("SurfaceStrip")
    static let surfaceStripEdge = Color("SurfaceStripEdge")
    /// The ground of a card in the page (Today's card, suggested to-dos): near white with a hairline.
    static let surfaceCard = Color("SurfaceCard")
    static let surfaceCardEdge = Color("SurfaceCardEdge")
    /// The running appointment's block (with an edge of sky at 28 %).
    static let surfaceNow = Color("SurfaceNow")

    /// The color of an entry's kind (`Note.kindColor`): its icon, its page's bar, Triage's card.
    init(_ kind: EntryKindColor) {
        switch kind {
        case .task: self = .brandTask
        case .link: self = .brandLink
        case .navy: self = .brandNavy
        case .sky: self = .brandSky
        }
    }

    /// The color of the square before a page's title (`PageKind`).
    init(_ tint: PageKind.Tint) {
        switch tint {
        case .navy: self = .brandNavy
        case .sky: self = .brandSky
        case .bowl: self = .brandProject
        case .danger: self = .red
        }
    }

    /// The color of a part of a row's footer (`EntryRowModel`).
    init(_ tone: EntryRowModel.Tone) {
        switch tone {
        case .secondary: self = .secondary
        case .danger: self = .brandDangerText
        case .task: self = .brandTaskText
        case .bowl: self = Color.brandProject.readable
        }
    }

    /// This color as text or a symbol on the page.
    var readable: Color {
        if self == .brandSky { return .brandSkyText }
        if self == .brandLink { return .brandLinkText }
        if self == .brandTask { return .brandTaskText }
        if self == .red { return .brandDangerText }
        return self
    }

    /// What goes on top of a full fill of this color.
    var onFill: Color {
        if self == .brandSky || self == .brandLink || self == .brandTask { return .brandOnFill }
        if self == .brandNavy || self == .accentColor { return .brandOnNavy }
        return .white
    }

    // System surfaces, the same idea on iOS and macOS.
    static var appBackground: Color { Color(.systemBackground) }
    static var appSecondaryBackground: Color { Color(.secondarySystemBackground) }
    static var appGroupedBackground: Color { Color(.systemGroupedBackground) }

    private static let speakerPalette: [Color] = [
        .brandSky,
        Color(red: 0.96, green: 0.55, blue: 0.20),
        Color(red: 0.36, green: 0.72, blue: 0.36),
        Color(red: 0.62, green: 0.42, blue: 0.86),
        Color(red: 0.93, green: 0.38, blue: 0.55),
        Color(red: 0.20, green: 0.66, blue: 0.66),
    ]

    static func speaker(_ index: Int) -> Color {
        speakerPalette[abs(index) % speakerPalette.count]
    }
}

/// The app's look, after Things 3: white pages, hairline separators, cards that float on a soft shadow.
/// `DESIGN.md` says what each color stands for.
enum Look {
    static let cardRadius: CGFloat = 14
    static let buttonRadius: CGFloat = 12
    /// Hairline around surfaces where there is no shadow to separate them (dark mode, fields).
    static let outline: CGFloat = 1
    static let thinOutline: CGFloat = 1
    static let hairline = Color.primary.opacity(0.1)
    /// Space below the bar of a list; the content below starts without its own top padding (`Space.headerGap`).
    static let headerGap: CGFloat = Space.headerGap
}

extension View {
    /// A chip's target (`minimumTapTarget` for a chip `Space.chipHeight` high).
    func chipTapTarget() -> some View {
        minimumTapTarget(width: Space.minTarget, height: Space.chipHeight)
    }

    /// A row of chips in a horizontal scroll view: room inside it for the chips' 44 pt targets (`Space.chipTapInset`
    /// above and below), which the row's neighbors give back (`chipRowOutside`).
    func chipRowInside() -> some View {
        padding(.vertical, Space.chipTapInset)
    }

    /// A target a finger can press (`Space.minTarget`, 44 pt) around a smaller visible control (a pill 36 pt high, a
    /// chip): the pressable shape grows to the target, what is drawn and the layout stay as they are.
    func minimumTapTarget(width: CGFloat, height: CGFloat) -> some View {
        let dx = max(0, (Space.minTarget - width) / 2)
        let dy = max(0, (Space.minTarget - height) / 2)
        return self
            .padding(.horizontal, dx)
            .padding(.vertical, dy)
            .contentShape(Rectangle())
            .padding(.horizontal, -dx)
            .padding(.vertical, -dy)
    }
}

extension View {
    /// The app's surface: a filled shape that floats on a soft two-layer shadow (a hairline in dark mode,
    /// where shadows disappear). `depth` and `lineWidth` are kept for call sites; the look has no outline.
    func brandSurface<S: InsettableShape>(
        _ shape: S, fill: Color = Color.appBackground, pressed: Bool = false,
        depth: CGFloat = 4, lineWidth: CGFloat? = nil
    ) -> some View {
        background {
            shape.fill(Color.appBackground)
                // Tinted fills are translucent: keep an opaque base.
                .overlay(shape.fill(fill))
                .overlay(shape.strokeBorder(Look.hairline, lineWidth: 0.5))
                .shadow(color: .black.opacity(pressed ? 0.04 : 0.06), radius: 3, y: 1)
                .shadow(color: Color.brandNavy.opacity(pressed ? 0.06 : 0.12), radius: pressed ? 8 : 18, y: pressed ? 4 : 10)
        }
    }
}

/// Main button: a tinted rounded rectangle (sky wash, navy label), like a native bordered button.
struct ChunkyButtonStyle: ButtonStyle {
    var fill: Color = .brandSky
    var foreground: Color = .brandNavy
    var horizontalPadding: CGFloat = Space.xxl
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .font(.mainButton)
            .foregroundStyle(foreground)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, Space.buttonVertical)
            .frame(maxWidth: .infinity)
            .background(fill.opacity(pressed ? 0.26 : 0.16), in: RoundedRectangle(cornerRadius: Look.buttonRadius, style: .continuous))
            .opacity(isEnabled ? 1 : 0.45)
            .animation(.snappy(duration: 0.12), value: pressed)
    }
}

/// Card that floats on the page.
private struct ChunkyCard: ViewModifier {
    var fill: Color?
    var padding: CGFloat = Space.cardPadding

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .brandSurface(RoundedRectangle(cornerRadius: Look.cardRadius, style: .continuous), fill: fill ?? Color.appBackground)
    }
}

extension View {
    /// Wraps the content in a floating card.
    func chunkyCard(fill: Color? = nil, padding: CGFloat = Space.cardPadding) -> some View {
        modifier(ChunkyCard(fill: fill, padding: padding))
    }

    /// Flat tinted panel for notices inside a page (status, errors): no shadow, so nothing gets cut off
    /// at the edges of a scroll view.
    func flatPanel(_ tint: Color = .brandSky, padding: CGFloat = Space.cardPadding) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: Look.cardRadius, style: .continuous))
    }

    /// Row of a plain list: hairline separator from the text on, no row background; a highlighted row (the entry or
    /// appointment open beside the list on an iPad) in the open row's mark (`OpenRowMark`).
    /// `wash`: the ground of a block of rows (Today's card), drawn edge to edge between them.
    func cardListRow(highlighted: Bool = false, wash: Color? = nil) -> some View {
        self
            .listRowInsets(EdgeInsets(top: Space.rowVertical, leading: Space.pageMargin, bottom: Space.rowVertical, trailing: Space.pageMargin))
            .listRowBackground(
                ZStack {
                    if let wash { CardBand(fill: wash).padding(.horizontal, Space.s) }
                    if highlighted {
                        OpenRowMark()
                            .padding(.horizontal, Space.s)
                            .padding(.vertical, Space.xxs)
                    }
                }
            )
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] + ThingsRowIcon.inset }
            // Direction 3: no lines between the rows of an entry list.
            .listRowSeparator(.hidden)
    }

    /// Plain list on the white page.
    func cardList() -> some View {
        self
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color.appBackground)
            .contentMargins(.top, 0, for: .scrollContent)
            .environment(\.defaultMinListHeaderHeight, 0)
    }

    /// Small capsule label (speaker chips): a wash of the color.
    func chunkyPill(fill: Color) -> some View {
        background(fill.opacity(0.18), in: Capsule())
    }

    /// Round icon button background (player): sky circle with a white glyph.
    func chunkyCircle(size: CGFloat) -> some View {
        self
            .foregroundStyle(Color.brandOnFill)
            .frame(width: size, height: size)
            .background(Color.brandSky, in: Circle())
            .shadow(color: Color.brandSky.opacity(0.35), radius: 6, y: 3)
    }
}

/// The mark of the row whose entry or appointment is open in the iPad's entry column (Today, Inbox, a bowl, a smart
/// filter, Search; owner, 2026-12-02: "Markierung aktives element auf ipad ist kaum lesbar auf today und in bowls"):
/// a rounded field with a pale sky fill and an edge of readable sky. The edge is what stands out (light 4.9:1, dark
/// 8.8:1 against the page; the old 18 % wash alone reached 1.2:1); the fill stays pale, so the row's text and its
/// colored parts (red "Overdue" 4.5:1 light, the green box, the time column) keep nearly the contrast they have on
/// the page. As the Mac's selection, it is drawn whether or not the list has the keyboard; the text keeps its own
/// colors (`ListRowLink` sets `backgroundProminence` back to standard), never white on a full fill.
struct OpenRowMark: View {
    /// The fill: sky over the page, 6 % in light mode (more took the red and sky texts under 4.5:1), 22 % in dark
    /// mode (the grey footer stays above 4.5:1).
    static let fill = Color(UIColor { traits in
        (UIColor(named: "BrandSky") ?? .systemBlue).withAlphaComponent(traits.userInterfaceStyle == .dark ? 0.22 : 0.06)
    })
    /// The edge: sky as text (`brandSkyText`, darker with Increase Contrast).
    static let edge = Color.brandSkyText
    static let edgeWidth: CGFloat = 1.5

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Look.buttonRadius, style: .continuous)
        shape
            .fill(Self.fill)
            .overlay(shape.strokeBorder(Self.edge, lineWidth: Self.edgeWidth))
    }
}

/// Rounded square in front of a list row (the place of the checkbox in Things): its color says what the entry is.
/// The design's token (stage 7): 30 pt, corner 8, a 15 % wash of the kind's color without a border, the symbol in
/// the readable value of the color; it grows a little with the text size.
struct ThingsRowIcon: View {
    /// The tile's side at the default text size, and the most it grows to with larger text.
    static let size: CGFloat = 30
    static let maxSize: CGFloat = 42
    /// From the tile to the row's title (entries' and appointments' rows).
    static let spacing: CGFloat = Space.iconGap
    /// Where the separator starts: icon + spacing.
    static let inset: CGFloat = size + spacing

    /// Where a row's title starts after its tile, `scaledSize` the tile's side scaled for the text size (as `size`
    /// scales, `relativeTo: .body`): the flucht an entry under an appointment puts its symbol in (`LinkedEntryLayout`).
    static func titleLeading(scaledSize: CGFloat) -> CGFloat {
        min(scaledSize, maxSize) + spacing
    }

    let systemImage: String
    var tint: Color = .brandSky
    /// A pinned entry wears a pin on the icon's border, top right.
    var isPinned = false
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = ThingsRowIcon.size

    var body: some View {
        SymbolImage(systemImage, textStyle: .subheadline)
            .font(.subheadline.weight(.semibold))
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .foregroundStyle(tint.readable)
            .frame(width: min(size, Self.maxSize), height: min(size, Self.maxSize))
            .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color.brandOnNavy)
                        .frame(width: 18, height: 18)
                        .background(Color.brandNavy, in: Circle())
                        .overlay(Circle().strokeBorder(Color.appBackground, lineWidth: 1.5))
                        .offset(x: 6, y: -6)
                        .accessibilityLabel("Pinned")
                }
            }
    }
}

extension View {
    /// Direction 3: the rows of an entry list stand apart by their room alone, without lines between them; only a
    /// section's heading keeps its hairline. (`isLast` stays for the call sites: the last row drew none before.)
    func lastInSection(_ isLast: Bool) -> some View {
        listRowSeparator(.hidden, edges: .bottom)
    }
}

/// An SF Symbol by name, or one of the app's own symbol images (`Places.bowlsSymbol`): drawn as large as a symbol in
/// that text style would be, following Dynamic Type, in the foreground style.
struct SymbolImage: View {
    let name: String
    @ScaledMetric private var height: CGFloat

    init(_ name: String, textStyle: Font.TextStyle = .body) {
        self.name = name
        let base: CGFloat = switch textStyle {
        case .caption, .caption2, .footnote: 10.5
        case .subheadline, .callout: 12.5
        case .title3: 16
        case .title2: 18
        case .title, .largeTitle: 22
        default: 14
        }
        _height = ScaledMetric(wrappedValue: base, relativeTo: textStyle)
    }

    static func isOwn(_ name: String) -> Bool { name.hasPrefix("BowlPlace") }

    var body: some View {
        if Self.isOwn(name) {
            Image(name)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: (height * 26 / 22).rounded(), height: height.rounded())
        } else {
            Image(systemName: name)
        }
    }
}

/// Symbol and words close together (`Space.symbolGap`, as the due day of a to-do): a `Label` in a list row otherwise keeps the
/// list's icon column, which leaves a wide gap between a small symbol and its words ("📁      Bowl").
struct TightLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Space.symbolGap) {
            configuration.icon
            configuration.title
        }
    }
}

extension LabelStyle where Self == TightLabelStyle {
    static var tight: TightLabelStyle { TightLabelStyle() }
}

/// Things: bold title over a hairline, no symbol. The first one sits right under the bar (the gap comes from
/// there, `Look.headerGap`); later ones keep a little more air than the list gives between sections.
struct ListHeader: View {
    let title: String
    var count: Int?
    var tint: Color = .brandSky
    var isFirst = false
    /// A quiet word after the title ("by Last Change").
    var detail: String?
    /// A button at the end of the heading (Search's "Recent" › All Chats).
    var action: Action?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.usesSystemBars) private var usesSystemBars

    /// The heading's button: its words, its accessibility identifier and what it does.
    struct Action {
        let title: String
        let id: String
        let perform: () -> Void
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.headingSpacing) {
            // The button at the end of the line; with the largest text sizes under the title, as the quiet word.
            if let action, !typeSize.isAccessibilitySize {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    heading
                    Spacer(minLength: 0)
                    actionButton(action)
                }
            } else {
                heading
                if let action { actionButton(action) }
            }
            Rectangle().fill(Look.hairline).frame(height: 0.5)
        }
        .padding(.top, isFirst ? 0 : Space.headingGap)
        // iPad: pinned at the top of the list, the header covers the rows that scroll under it (across its whole
        // row, its insets included) instead of letting them show through.
        .background {
            if usesSystemBars {
                Color.appBackground.padding(EdgeInsets(top: 0, leading: -Space.pageMargin, bottom: -Space.headingGap, trailing: -Space.pageMargin))
            }
        }
        .listRowInsets(EdgeInsets(top: 0, leading: Space.pageMargin, bottom: Space.headingGap, trailing: Space.pageMargin))
        .textCase(nil)
    }

    /// The heading's button in the words of a control, in the accent color: drawn the height of the heading's line, its
    /// target 44 pt high all the same (`minimumTapTarget`), so the heading keeps the height of every other one.
    private func actionButton(_ action: Action) -> some View {
        Button(action.title, action: action.perform)
            .font(.control)
            .foregroundStyle(Color.accentColor)
            .buttonStyle(.plain)
            .minimumTapTarget(width: Space.minTarget, height: Space.minTarget - 2 * Space.m)
            .accessibilityIdentifier(action.id)
    }

    /// The title, its count and the quiet word.
    private var heading: some View {
        // The largest text sizes: the quiet word goes under the title instead of squeezing it; the count stays
        // beside the title where both fit on the line, else it goes under it (2026-12-01: "Appointments 8" broke
        // the word as "Appoint-ments").
        (typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.xxs)) : AnyLayout(HStackLayout(spacing: Space.headingSpacing))) {
            if typeSize.isAccessibilitySize {
                ViewThatFits(in: .horizontal) {
                    titleAndCount(HStackLayout(alignment: .firstTextBaseline, spacing: Space.headingSpacing))
                    titleAndCount(VStackLayout(alignment: .leading, spacing: Space.xxs))
                }
            } else {
                titleAndCount(HStackLayout(alignment: .firstTextBaseline, spacing: Space.headingSpacing))
            }
            if let detail {
                Text(detail)
                    .fontWeight(.regular)
                    .foregroundStyle(.secondary)
            }
        }
        .font(.sectionHeading)
        .foregroundStyle(tint.readable)
    }

    /// The title, a heading for VoiceOver (its rotor's Headings) as the section it stands over, and its count in grey.
    private func titleAndCount(_ layout: some Layout) -> some View {
        AnyLayout(layout) {
            Text(title)
                .accessibilityAddTraits(.isHeader)
            if let count {
                Text("\(count)").foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
    }
}

/// A section of a card list whose header stays pinned at the top while its rows scroll, as before, except with the
/// largest text sizes: there the header (two lines and more) scrolls along as the section's first row, since a
/// pinned header that tall lies over the rows under it and takes their taps.
struct CardSection<Content: View, Header: View>: View {
    @ViewBuilder var content: Content
    @ViewBuilder var header: Header
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            Section {
                header
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                content
            }
        } else {
            Section {
                content
            } header: {
                header
            }
        }
    }
}

/// A list row that opens a detail.
struct ListRowLink<Content: View>: View {
    let value: UUID
    @ViewBuilder var content: Content
    @Environment(\.highlightedEntry) private var highlighted
    @Environment(\.editMode) private var editMode
    /// Today's timeline: the time column before the row (`entryTimelineSlot`).
    @Environment(\.timelineSlot) private var timelineSlot
    /// Today's card: the ground of its rows (`TodayCardWash`).
    @Environment(\.cardRowWash) private var cardRowWash
    /// The To-dos agenda: a to-do dragged over the row's block washes it (`agendaRow`).
    @Environment(\.agendaRow) private var agendaRow
    @Environment(\.usesSystemBars) private var usesSystemBars

    var body: some View {
        // While choosing several the wash is not shown: it looked like a chosen row ("Select Entries" with the open
        // entry blue, or "1 Selected" with two rows marked; iPad).
        let isOpen = highlighted == value && editMode?.wrappedValue.isEditing != true
        ZStack {
            NavigationLink(value: value) { EmptyView() }.opacity(0)
            content
                // A selected row of `List(selection:)` turns its text white for the system's selection fill, which
                // the clear row background hides: the text keeps its colors on the app's own wash.
                .environment(\.backgroundProminence, .standard)
                // That alone did not hold while the list had the keyboard's focus (iPad, light mode): the open row's
                // title and grey date line still went white on the pale mark (2026-12-02).
                .modifier(KeepsLabelColors(active: usesSystemBars))
        }
        .timelineSlotIfAny(timelineSlot)
        .agendaTargetWashIfAny(agendaRow)
        // No system focus ring round the open row's mark (a second, square frame out to the column's edge): the
        // selection follows the arrow keys, so the mark itself shows where the keyboard is.
        .focusEffectDisabled()
        // For VoiceOver one thing to press, not a symbol, two texts and a nameless button.
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOpen ? [.isButton, .isSelected] : .isButton)
        .cardListRow(highlighted: isOpen, wash: cardRowWash)
    }
}

/// The open row's text in fixed label colors instead of the hierarchical styles a focused, selected cell of
/// `List(selection:)` turns white (iPad). Colors set on a text itself (red "Overdue", a bowl's color) are not touched.
struct KeepsLabelColors: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        if active {
            content
                .foregroundStyle(Color(uiColor: .label), Color(uiColor: .secondaryLabel), Color(uiColor: .tertiaryLabel))
        } else {
            content
        }
    }
}

/// The app's own bar in place of the system navigation bar (iPhone and an iPad window of compact width; an iPad of
/// regular width uses the system's navigation bar and toolbar items, `usesSystemBars`), as in Things: an optional back pill,
/// the colored square with the screen's symbol and the big bold title on the left, actions as pills on the right.
struct ChromeBar<Actions: View>: View {
    let title: String
    let systemImage: String
    /// Color of the square behind the symbol.
    var tint: Color = .brandSky
    /// Shows a back pill in front of the title.
    var onBack: (() -> Void)?
    /// Makes the title a button (Today: back to today and today's week), with the hint VoiceOver reads for it.
    var onTitleTap: (() -> Void)?
    var titleHint = ""
    /// The title is a short fixed word that says what the page is (an entry's kind: "Note", "Meeting", "PDF"): it is
    /// never cut with "…". It shrinks further (`minimumTitleScale`), and where even that does not fit (iPhone SE) the
    /// bar shows only the square with the symbol; VoiceOver still reads the word.
    var titleIsKind = false
    @ViewBuilder var actions: Actions

    /// Direction 3: the place's title 28 pt bold in navy; a kind's word (an entry's bar) 17 pt beside its tile.
    @ScaledMetric(relativeTo: .largeTitle) private var placeTitleSize: CGFloat = 28
    @ScaledMetric(relativeTo: .headline) private var kindTitleSize: CGFloat = 17
    @ScaledMetric(relativeTo: .body) private var squareSize: CGFloat = 28
    private var titleSize: CGFloat { titleIsKind ? kindTitleSize : placeTitleSize }
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The pills take the screen's color too; the sky and navy screens keep navy (direction 3).
    private var buttonTint: Color? { tint == .brandSky || tint == .brandNavy ? nil : tint.readable }

    var body: some View {
        // The pills never wrap or shrink. What gives way where the row is narrow (iPhone SE, larger text): first the
        // title, down to its smallest scale; then its ideal width gives way; only then is the title cut with "…". A
        // kind's word (`titleIsKind`) is never cut: the bar shows only its symbol instead.
        ViewThatFits(in: .horizontal) {
            row(compact: false)
            row(compact: true)
            if titleIsKind && !typeSize.isAccessibilitySize {
                row(compact: true, wordless: true)
            }
        }
        // An iPad window of compact width (the phone's layout): the row starts right of the window's controls. In
        // regular width the system's navigation bar keeps clear of them by itself.
        .avoidsWindowControls()
        .padding(.horizontal, Space.pageMargin)
        .padding(.top, Space.s)
    }

    /// The bar's row; `compact` asks the pills for their short form, `wordless` leaves out the title's word (only
    /// with `titleIsKind`). The full row is measured with the title at its smallest scale (its ideal width), so the
    /// title shrinks before a pill drops its words; with `titleIsKind` the compact row is measured so too, so the
    /// word goes before it would be cut.
    @ViewBuilder
    private func row(compact: Bool, wordless: Bool = false) -> some View {
        if typeSize.isAccessibilitySize {
            // The largest text sizes: the pills keep their row, the title gets one of its own below them and may
            // take two lines, so neither is cut to "Meeti…" or shrinks the pills.
            VStack(alignment: .leading, spacing: Space.barSpacing) {
                HStack(spacing: Space.barSpacing) {
                    backButton
                    Spacer(minLength: Space.controlGap)
                    pills.layoutPriority(1)
                }
                titleView(lineLimit: 2)
                    .frame(idealWidth: compact ? nil : 0, alignment: .leading)
            }
        } else {
            HStack(alignment: .center, spacing: Space.barSpacing) {
                backButton
                titleView(lineLimit: 1, wordless: wordless)
                    .frame(idealWidth: wordless || (compact && !titleIsKind) ? nil : smallestTitleWidth, alignment: .leading)
                Spacer(minLength: Space.controlGap)
                // The pills first: they keep their own width, the title takes what is left.
                pills.layoutPriority(1)
            }
        }
    }

    /// How far the title shrinks: "Meeting" beside three pills on a 390 pt iPhone needs a little more than 70 %; a
    /// kind's word goes down to half before the bar shows only its symbol (iPhone SE: "Meeting" has about 61 pt).
    private var minimumTitleScale: CGFloat { titleIsKind ? 0.5 : 0.6 }

    /// Square, gap and the title at its smallest scale (`minimumTitleScale`), rounded up.
    private var smallestTitleWidth: CGFloat {
        let size = min(titleSize, 52)
        let font = UIFont.systemFont(ofSize: size, weight: .bold)
        let textWidth = (title as NSString).size(withAttributes: [.font: font, .kern: -0.5]).width
        let square = titleIsKind ? min(squareSize, 44) + Space.s : 0
        return square + (textWidth * minimumTitleScale).rounded(.up) + 1
    }

    @ViewBuilder
    private var backButton: some View {
        if let onBack {
            // Direction 3: a plain chevron in navy, its target 44 pt.
            Button(action: onBack) {
                Label("Back", systemImage: "chevron.left")
                    .labelStyle(.iconOnly)
                    .font(.title3.weight(.semibold))
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .foregroundStyle(buttonTint ?? Color.brandNavy.readable)
                    .frame(width: 32, height: 36)
                    .contentShape(Rectangle())
                    .minimumTapTarget(width: 32, height: 36)
            }
            .buttonStyle(.plain)
        }
    }

    private func titleView(lineLimit: Int, wordless: Bool = false) -> some View {
        // Direction 3: a place shows its title alone; an entry's bar shows its kind's tile (a wash of the kind's color,
        // corner 7) and the kind's word.
        HStack(spacing: Space.s) {
            if titleIsKind {
                SymbolImage(systemImage, textStyle: .subheadline)
                    .font(.subheadline.weight(.semibold))
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundStyle(tint.readable)
                    .frame(width: min(squareSize, 44), height: min(squareSize, 44))
                    .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            if !wordless {
                Text(title)
                    .font(.system(size: min(titleSize, 52), weight: .bold))
                    .tracking(titleIsKind ? -0.3 : -0.6)
                    .foregroundStyle(Color.brandNavy.readable)
                    .lineLimit(lineLimit)
                    .minimumScaleFactor(minimumTitleScale)
            }
        }
        .accessibilityElement(children: .combine)
        .chromeTitleLabel(wordless ? title : nil)
        .accessibilityAddTraits(onTitleTap == nil ? .isHeader : [.isHeader, .isButton])
        .accessibilityHint(onTitleTap == nil ? "" : titleHint)
        // A button for VoiceOver and Voice Control too: the tap gesture alone is no action of the element.
        .modifier(TitleAction(action: onTitleTap))
        .accessibilityIdentifier("PageTitle")
        .contentShape(Rectangle())
        .onTapGesture { onTitleTap?() }
    }

    private var pills: some View {
        HStack(spacing: Space.controlGap) {
            actions
        }
        .labelStyle(.iconOnly)
        .font(.body.weight(.medium))
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .foregroundStyle(buttonTint ?? Color.brandNavy.readable)
        .tint(buttonTint ?? Color.brandNavy.readable)
        .buttonStyle(ChromePillButtonStyle(tint: buttonTint))
        .menuStyle(.button)
    }
}

private extension View {
    /// The bar's title without its word (`ChromeBar.titleIsKind`): VoiceOver reads the word all the same.
    @ViewBuilder
    func chromeTitleLabel(_ word: String?) -> some View {
        if let word { accessibilityLabel(word) } else { self }
    }
}

extension View {
    /// An iPad window (iPadOS 26 and later): keeps a bar's content clear of the window's controls (close, minimize,
    /// full screen) in its top leading corner, by the room the system reports for the container's corners
    /// (`containerCornerOffset`); the content is laid out in the width that is left. Nothing changes where the corner
    /// has no controls (full screen) and on a phone.
    @ViewBuilder
    func avoidsWindowControls() -> some View {
        if #available(iOS 26.0, *), UIDevice.current.userInterfaceIdiom == .pad {
            containerCornerOffset(.leading, sizeToFit: true)
        } else {
            self
        }
    }
}

extension View {
    /// iPad: the one prominent action of a toolbar ("+"), filled with `tint` (iPadOS 26: Liquid Glass, prominent).
    @ViewBuilder
    func prominentToolbarButton(tint: Color) -> some View {
        if #available(iOS 26.0, *) {
            buttonStyle(.glassProminent)
                .tint(tint)
                .foregroundStyle(tint.onFill)
        } else {
            buttonStyle(.borderedProminent)
                .tint(tint)
                .foregroundStyle(tint.onFill)
        }
    }
}

extension ChromeBar where Actions == EmptyView {
    init(title: String, systemImage: String, onBack: (() -> Void)? = nil) {
        self.init(title: title, systemImage: systemImage, onBack: onBack) { EmptyView() }
    }
}

/// Button of the custom bar: the icon on a light pill of `tint` (sky with the accent color when nil), or white
/// on a full pill of `fill` when the button stands for something that is switched on (an active filter).
struct ChromePillButtonStyle: ButtonStyle {
    var fill: Color?
    var tint: Color?

    func makeBody(configuration: Configuration) -> some View {
        ChromePill(configuration: configuration, fill: fill, tint: tint)
    }
}

/// The pill itself: dimmed while its button is disabled (Select in an empty Inbox).
private struct ChromePill: View {
    let configuration: ButtonStyleConfiguration
    let fill: Color?
    let tint: Color?
    @Environment(\.isEnabled) private var isEnabled
    /// 44 × 36; 56 × 46 with the largest text sizes (the symbol grows up to accessibility 1).
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        configuration.label
            // Direction 3: navy on a navy wash of 12 % with a corner of 8 (the bowls' violet on a bowl's page), or the
            // full fill of something switched on.
            .foregroundStyle(fill.map { AnyShapeStyle($0.onFill) } ?? AnyShapeStyle(tint ?? Color.brandNavy.readable))
            .padding(.horizontal, Space.s)
            .frame(minWidth: typeSize.isAccessibilitySize ? 56 : Space.minTarget, minHeight: typeSize.isAccessibilitySize ? 46 : 36)
            .background(
                fill.map { $0.opacity(configuration.isPressed ? 0.8 : 1) } ?? (tint ?? .brandNavy).opacity(configuration.isPressed ? 0.22 : 0.12),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            // Drawn 36 pt high, pressed on 44 (`Space.minTarget`).
            .minimumTapTarget(width: Space.minTarget, height: typeSize.isAccessibilitySize ? 46 : 36)
            .opacity(isEnabled ? 1 : 0.4)
            .animation(.snappy(duration: 0.12), value: configuration.isPressed)
    }
}

/// Options sharing the full width: the system's segmented control. Its text does not grow with the largest text
/// sizes, so there the options are capsules that grow and wrap onto more lines.
struct TabSwitcher<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(value: Value, title: String)]
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The control's width (0 until measured).
    @State private var width: CGFloat = 0

    /// A title is too long for its equal share ("Zusammenfassung" beside two others on an iPhone).
    private var needsOwnWidths: Bool {
        guard width > 0, !options.isEmpty else { return false }
        let font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        let widest = options.map { ($0.title as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return widest + 2 * Space.s > width / CGFloat(options.count)
    }

    var body: some View {
        if typeSize.isAccessibilitySize {
            WrapLayout(spacing: Space.controlGap, lineSpacing: Space.controlGap) {
                ForEach(options, id: \.value) { option in
                    let chosen = option.value == selection
                    Button {
                        withAnimation(.snappy) { selection = option.value }
                    } label: {
                        Text(option.title)
                            .font(.control)
                            .foregroundStyle(chosen ? Color.brandOnNavy : .primary)
                            .padding(.horizontal, Space.l)
                            .padding(.vertical, Space.s)
                            .background(chosen ? AnyShapeStyle(Color.brandNavy) : AnyShapeStyle(.quaternary), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(chosen ? [.isSelected] : [])
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            // Direction 3: the options on the pale blue surface of the week bar (corner 12, 3 pt inside); the chosen
            // one a sky wash with sky words, the others grey. As wide as their titles where one is too long for an
            // equal share.
            HStack(spacing: Space.xs) {
                ForEach(options, id: \.value) { option in
                    let chosen = option.value == selection
                    Button {
                        withAnimation(.snappy) { selection = option.value }
                    } label: {
                        Text(option.title)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(chosen ? Color.brandSkyText : Color.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .padding(.horizontal, Space.s)
                            .padding(.vertical, 6)
                            .frame(maxWidth: needsOwnWidths ? nil : .infinity)
                            .background(chosen ? Color.brandSky.opacity(0.15) : Color.clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .minimumTapTarget(width: Space.minTarget, height: 30)
                    .accessibilityAddTraits(chosen ? [.isSelected] : [])
                }
            }
            .padding(3)
            .background {
                let shape = RoundedRectangle(cornerRadius: Look.buttonRadius, style: .continuous)
                shape.fill(Color.surfaceStrip).overlay(shape.strokeBorder(Color.surfaceStripEdge, lineWidth: 1))
            }
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        }
    }
}


/// Round floating action button (the "Magic Plus" of Things): sky fill, white glyph, soft colored shadow.
struct FloatingActionButton: View {
    let systemImage: String
    let label: String
    var fill: Color = .brandSky
    /// Nil: what suits the fill.
    var foreground: Color?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.title2.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(foreground ?? fill.onFill)
                .frame(width: 58, height: 58)
        }
        .buttonStyle(FloatingActionButtonStyle(fill: fill))
        .accessibilityLabel(label)
    }
}

extension View {
    /// The round shape of the floating buttons.
    func floatingCircle(fill: Color, pressed: Bool = false) -> some View {
        self
            .background(fill, in: Circle())
            .overlay(Circle().strokeBorder(Look.hairline, lineWidth: 0.5))
            .shadow(color: (fill == .brandSky ? fill : Color.black).opacity(pressed ? 0.12 : 0.22), radius: pressed ? 4 : 10, y: pressed ? 2 : 5)
    }
}

private struct FloatingActionButtonStyle: ButtonStyle {
    var fill: Color

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .floatingCircle(fill: fill, pressed: pressed)
            .scaleEffect(pressed ? 0.94 : 1)
            .animation(.snappy(duration: 0.12), value: pressed)
    }
}

/// A list row's state as a small symbol in its color (a spinner while it is processed, a number beside the symbol
/// where there is one), never as words (owner, 2026-12-02): VoiceOver says `text` as the words were said before.
struct StatusBadge: View {
    let text: String
    var symbol: String?
    var count: Int?
    var color: Color = .secondary
    var spinning = false

    var body: some View {
        HStack(spacing: 2) {
            if spinning {
                // In a symbol's place, so it stands on the line's baseline as the symbols do.
                Image(systemName: "circle")
                    .hidden()
                    .overlay { ProgressView().controlSize(.mini) }
            } else if let symbol {
                Image(systemName: symbol)
            }
            if let count {
                Text(count, format: .number).monospacedDigit()
            }
        }
        .font(.caption.weight(.semibold))
        .imageScale(.medium)
        // Grows with the text, but stays a small mark beside the largest titles.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .foregroundStyle(color.readable)
        // Spoken and found as the words it shows no more ("Summarized", "3 suggested to-dos").
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityAddTraits(.isStaticText)
    }
}

enum Clipboard {
    static func copy(_ text: String) {
        UIPasteboard.general.string = text
    }
}

extension View {
    /// Small centered navigation title (sheets and details).
    func brandNavigationTitle(_ title: String) -> some View {
        navigationTitle(title)
            .inlineNavigationTitle()
    }

    /// The title of a sheet between two buttons with words ("Cancel", "Add"): where the words of a language leave it too
    /// little room, it gets smaller instead of being cut.
    func sheetTitle(_ title: Text) -> some View {
        navigationTitle(title)
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .principal) {
                    title
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .accessibilityAddTraits(.isHeader)
                }
            }
    }
}

extension View {
    /// Toolbar button in the standard system look (kept as one place to change it).
    func brandToolbarButton() -> some View {
        self
    }
}

/// The system setting Reduce Motion: what slides elsewhere only fades in then.
enum Motion {
    static var isReduced: Bool {
        UIAccessibility.isReduceMotionEnabled
    }

    static func slide(_ transition: AnyTransition) -> AnyTransition {
        isReduced ? .opacity : transition
    }
}

// MARK: - Platform differences

extension View {
    /// Small centered navigation title (iOS); the Mac has no navigation bar title mode.
    func inlineNavigationTitle() -> some View {
        navigationBarTitleDisplayMode(.inline)
    }

    func urlFieldStyle() -> some View {
        keyboardType(.URL)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
    }

    func secretFieldStyle() -> some View {
        textContentType(.password)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
    }

    func plainFieldStyle() -> some View {
        autocorrectionDisabled()
            .textInputAutocapitalization(.never)
    }

    /// Full screen on iOS, a sheet on the Mac.
    func fullScreenCoverOrSheet<Content: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> Content) -> some View {
        fullScreenCover(isPresented: isPresented, content: content)
    }
}

// MARK: - Keyboard

extension View {

    /// A "Done" pill in glass above the keyboard, at the right. Content scrolls underneath it. (iOS)
    func keyboardDoneBar(isShown: Bool, action: @escaping () -> Void) -> some View {
        overlay(alignment: .bottomTrailing) {
            if isShown {
                Button("Done", action: action)
                    .font(.title3.weight(.semibold))
                    .padding(.horizontal, Space.xxl)
                    .frame(height: 52)
                    .modifier(BarBackground())
                    // The undo toast stands above it, not over Done.
                    .keepsUndoToastAbove()
                    .padding(.trailing, Space.floatingMargin)
                    .padding(.bottom, Space.keyboardGap)
                    .transition(Motion.slide(.move(edge: .bottom).combined(with: .opacity)))
            }
        }
    }

}

/// Capsule of glass for the bars above the keyboard.
struct BarBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            content.glassEffect(.regular, in: Capsule())
        } else {
            content.background(.ultraThinMaterial, in: Capsule())
        }
    }
}

// MARK: - Swipe back

/// Screens with our own bar (ChromeBar) hide the system navigation bar, which also turns off the swipe
/// from the left edge. This keeps it on whenever there is a screen to go back to.
extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        viewControllers.count > 1
    }
}

/// Where a page's bar stands on an iPad of regular width (system bars).
enum PadPageBar {
    /// The page draws the bar inside its list itself (its first rows, or `padPinnedHeader()`): it is a part of the list, so the
    /// navigation bar's large title stays sharp and collapses above it as the list scrolls. A bar laid over the list
    /// (`safeAreaBar`) put the large title under its scroll edge effect: blurred ("Inbox" while choosing several, a
    /// bowl's name above its chips).
    case inList
    /// Above the content, as on a phone: for a page without a list to scroll (its empty view).
    case above
    /// Over the top of the list (`safeAreaBar` with the hard scroll edge effect): only under an inline title (Search).
    case over
}

/// A bar between a page's head and its list: chips, the hint of the day, a
/// selection header, the week's head. On a phone it stands above the list (the app's own head is no navigation bar).
/// On an iPad of regular width where `PadPageBar` says.
struct PageTopBar<Bar: View>: ViewModifier {
    let bar: Bar
    let onPad: PadPageBar
    @Environment(\.usesSystemBars) private var usesSystemBars

    func body(content: Content) -> some View {
        if usesSystemBars, onPad == .inList {
            content
        } else if usesSystemBars, onPad == .over {
            if #available(iOS 26.0, *) {
                content
                    .safeAreaBar(edge: .top, spacing: 0) { bar }
                    .scrollEdgeEffectStyle(.hard, for: .top)
            } else {
                content
                    .safeAreaInset(edge: .top, spacing: 0) { bar.background(Color.appBackground) }
            }
        } else {
            VStack(spacing: 0) {
                bar
                content
            }
        }
    }
}

extension View {
    /// The page's bar above its list (`PageTopBar`); on an iPad of regular width where `onPad` says.
    func pageTopBar<Bar: View>(onPad: PadPageBar, @ViewBuilder _ bar: () -> Bar) -> some View {
        modifier(PageTopBar(bar: bar(), onPad: onPad))
    }
}

extension View {
    /// iPad (system bars): a page's bar as the pinned header of a list section (`PadPageBar.inList`): it stays under
    /// the navigation bar while the rows scroll under it, on the page's color, across the whole width. Not a row, so
    /// choosing several gives it no selection circle.
    func padPinnedHeader() -> some View {
        self
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.appBackground)
            .listRowInsets(EdgeInsets())
    }
}

extension Binding where Value == Bool {
    /// Whether an alert shows, worked out from state (an error, the item being renamed), and what puts that state away
    /// when the alert goes by any way. A real binding instead of `.constant`, which the alert could not set back.
    static func shown(_ isShown: @escaping @autoclosure () -> Bool, dismiss: @escaping () -> Void) -> Binding<Bool> {
        Binding(get: isShown, set: { if !$0 { dismiss() } })
    }
}

/// The title's tap as its accessibility action, where it has one (`ChromeBar`).
private struct TitleAction: ViewModifier {
    let action: (() -> Void)?

    func body(content: Content) -> some View {
        if let action {
            content.accessibilityAction(.default) { action() }
        } else {
            content
        }
    }
}

// MARK: - Direction 3

/// "Now · until 13:30" over the running appointment's title (direction 3): navy words on a green capsule.
struct NowPill: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption.weight(.bold))
            .foregroundStyle(Color.brandTask.onFill)
            .lineLimit(1)
            .padding(.horizontal, Space.s)
            .padding(.vertical, Space.xxs)
            .background(Color.brandTask, in: Capsule())
    }
}

/// The mic of an appointment's row (direction 3): a navy symbol on a square of navy wash, 28 pt with a corner of 8.
struct MicTile: View {
    static let size: CGFloat = 28

    var body: some View {
        Image(systemName: "mic")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.brandNavy.readable)
            .frame(width: Self.size, height: Self.size)
            .background(Color.brandNavy.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// A button of a card (direction 3: Today's card, suggested to-dos): navy words on a wash of the tint (sky 15 %, navy
/// 12 %, green 15 %), a corner of 8; side by side they share the width.
struct CardTintButtonStyle: ButtonStyle {
    var tint: Color = .brandSky
    var fillsWidth = true
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let wash = tint == .brandNavy ? 0.12 : 0.15
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.brandNavy.readable)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.s)
            .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: 36)
            .background(tint.opacity(configuration.isPressed ? wash + 0.1 : wash), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(Rectangle())
    }
}

extension View {
    /// A card in the page (direction 3): near white with a hairline, a corner of 12, no shadow.
    func pageCard(padding: CGFloat = Space.m) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                let shape = RoundedRectangle(cornerRadius: Look.buttonRadius, style: .continuous)
                shape.fill(Color.surfaceCard).overlay(shape.strokeBorder(Color.surfaceCardEdge, lineWidth: 1))
            }
    }
}

/// A piece of a card made of list rows (Today's card): its ground and its hairline (direction 3), rounded only where
/// the card begins (`top`) or ends (`bottom`); the open sides run on into the next piece.
struct CardBand: View {
    enum Edge { case top, middle, bottom }
    let fill: Color
    var edge: Edge = .middle
    var outline: Color = .surfaceCardEdge

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Look.buttonRadius, style: .continuous)
        let reach = Look.buttonRadius * 2
        Color.clear
            .overlay {
                ZStack {
                    shape.fill(fill)
                    shape.strokeBorder(outline, lineWidth: 1)
                }
                .padding(.top, edge == .top ? 0 : -reach)
                .padding(.bottom, edge == .bottom ? 0 : -reach)
            }
            .clipped()
    }
}

/// A bowl's name in a row's footer (direction 3): a violet dot of 6 pt and the name in violet, medium.
struct BowlTag: View {
    let name: String
    @ScaledMetric(relativeTo: .caption) private var dot: CGFloat = 6

    var body: some View {
        HStack(spacing: Space.xs) {
            Circle()
                .fill(Color.brandProject)
                .frame(width: dot, height: dot)
                .accessibilityHidden(true)
            Text(name)
                .fontWeight(.medium)
                .foregroundStyle(Color.brandProject.readable)
        }
    }
}
