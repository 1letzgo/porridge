import AppKit

/// The head of today's card ("From Yesterday 2", "Still Open Today 2"): its symbol in navy, the title and count, and
/// "Hide" at the end (until tomorrow, on this Mac). Its context menu has the card's actions too
/// (`NoteListViewController`).
final class TodayCardHeadCellView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("today-card-head")
    private let icon = NSImageView()
    /// Two lines in a narrow list column rather than "From Yester…".
    private let title = NSTextField.label(font: .systemFont(ofSize: NSFont.systemFontSize + 1, weight: .bold), color: .brandNavy, lines: 2)
    private let count = NSTextField.label(font: .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .semibold), color: .secondaryLabelColor)
    private lazy var hide = ActionButton(title: String(localized: "Hide")) { [weak self] in self?.onHide?() }
    var onHide: (() -> Void)?

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        icon.contentTintColor = .brandNavy
        hide.isBordered = false
        hide.contentTintColor = .secondaryLabelColor
        hide.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        hide.setAccessibilityIdentifier("TodayCardHide")
        // Below the priority holding the cell at its column's width (`ListRowParts`): the title wraps first.
        count.setContentCompressionResistancePriority(.init(ListRowParts.countResistance), for: .horizontal)
        hide.setContentCompressionResistancePriority(.init(ListRowParts.countResistance), for: .horizontal)
        let row = NSStackView.horizontal([icon, title, count, NSView(), hide], spacing: 7, alignment: .centerY)
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Space.s),
            row.topAnchor.constraint(equalTo: topAnchor, constant: Space.s),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Space.xxs),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityIdentifier("TodayCard")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        #if DEBUG
        LayoutWatch.layout(self)
        #endif
        fitWrappingLabels([title])
    }

    func show(_ card: TodayPlan.Card) {
        icon.image = .symbol(card.systemImage, size: 13, weight: .semibold)
        title.stringValue = card.title
        count.stringValue = "\(card.notes.count)"
        setAccessibilityLabel(String(localized: "\(card.title), \(card.notes.count) to-dos"))
    }
}

/// The buttons of today's card: the main one as a sky wash ("Move to Today", "Move to Tomorrow"; ⌥⌘↩ while Today
/// shows), and the menu of other days ("Pick a Day": Tomorrow, This Weekend, Next Week, Pick Date; "Other Day" in
/// the evening). Where both do not fit side by side (a list column below about 300 pt), the menu is a calendar symbol
/// with its name for VoiceOver and as its tooltip, so it is never cut off.
final class TodayCardActionsCellView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("today-card-actions")
    /// Direction 3: washes of sky and navy with a corner of 8, navy words.
    private let main = PillButton(title: "", symbol: nil, tint: .brandSky, target: nil, action: nil)
    private let other = PillButton(title: "", symbol: nil, tint: .brandNavy, target: nil, action: nil)
    var onMain: (() -> Void)?
    /// The menu of other days, shown under the button.
    var otherMenu: (() -> NSMenu)?
    private var otherTitle = ""
    /// The menu shows as a symbol only.
    private var isCompact = false

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        main.cornerRadius = 8
        other.cornerRadius = 8
        main.target = self
        main.action = #selector(mainClicked)
        main.setAccessibilityIdentifier("TodayCardMain")
        other.target = self
        other.action = #selector(otherClicked)
        other.setAccessibilityIdentifier("TodayCardOther")
        let row = NSStackView.horizontal([main, other], spacing: Space.s, alignment: .centerY)
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            row.topAnchor.constraint(equalTo: topAnchor, constant: Space.xs),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ card: TodayPlan.Card) {
        main.title = card.mainTitle
        main.toolTip = card.mainTitle + " (⌥⌘↩)"
        otherTitle = card.otherTitle
        other.labelColor = .brandNavy
        other.setAccessibilityLabel(card.otherTitle)
        other.toolTip = card.otherTitle
        applyCompact(fits() == false)
        main.invalidateIntrinsicContentSize()
    }

    /// Whether both buttons fit side by side with the menu in words.
    private func fits() -> Bool {
        guard bounds.width > 0 else { return !isCompact }
        // The room up to the list's visible edge: the cell can be wider than the column shows (the inset table style).
        var room = bounds.width
        if let clip = enclosingScrollView?.contentView {
            room = min(room, clip.bounds.maxX - convert(bounds, to: clip).minX - 10)
        }
        let words = NSAttributedString(string: otherTitle, attributes: [.font: other.font ?? MacType.font(.callout)]).size().width + 20
        return 10 + main.intrinsicContentSize.width + 8 + words + 10 <= room
    }

    private func applyCompact(_ compact: Bool) {
        isCompact = compact
        if compact {
            other.title = ""
            other.image = .symbol("calendar", size: 12, weight: .semibold, label: otherTitle)
            other.imagePosition = .imageOnly
        } else {
            other.title = otherTitle
            other.image = nil
            other.imagePosition = .noImage
        }
        other.invalidateIntrinsicContentSize()
        other.needsDisplay = true
    }

    override func layout() {
        super.layout()
        #if DEBUG
        LayoutWatch.layout(self)
        #endif
        let compact = !fits()
        if compact != isCompact {
            applyCompact(compact)
            needsLayout = true
        }
    }

    @objc private func mainClicked() { onMain?() }

    @objc private func otherClicked() {
        guard let menu = otherMenu?() else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: other.isFlipped ? other.bounds.height + 4 : -4), in: other)
    }
}
