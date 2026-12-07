import AppKit

/// The rounded square in front of a row (the place of the checkbox in Things): its color says what the entry is.
/// The design's token (stage 7): 26 pt, corner 7, a 15 % wash of the kind's color without a border, the symbol in the
/// readable value. A pinned entry wears a small navy pin badge on its top right corner.
final class KindIconView: NSView {
    /// The tile's side in a list row, and the gap from it to the row's title (entries and appointments).
    static let rowSide: CGFloat = 26
    static let titleGap: CGFloat = 12
    /// Where a row's title starts after its tile: the flucht an entry under an appointment puts its symbol in.
    static var titleLeading: CGFloat { rowSide + titleGap }

    var symbol = "text.alignleft" { didSet { update() } }
    var tint: NSColor = .brandSky { didSet { update() } }
    var isPinned = false { didSet { pin.isHidden = !isPinned } }
    private let image = NSImageView()
    private let pin = NSView()
    private let pinImage = NSImageView()
    private let side: CGFloat

    init(side: CGFloat = KindIconView.rowSide) {
        self.side = side
        super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
        wantsLayer = true
        layer?.cornerRadius = (side * 0.27).rounded()
        layer?.cornerCurve = .continuous
        translatesAutoresizingMaskIntoConstraints = false
        image.translatesAutoresizingMaskIntoConstraints = false
        addSubview(image)
        pin.wantsLayer = true
        pin.layer?.cornerRadius = 8
        pin.layer?.borderWidth = 1.5
        pin.translatesAutoresizingMaskIntoConstraints = false
        pinImage.image = .symbol("pin.fill", size: 8, weight: .bold)
        pinImage.translatesAutoresizingMaskIntoConstraints = false
        pin.addSubview(pinImage)
        pin.isHidden = true
        addSubview(pin)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: side),
            heightAnchor.constraint(equalToConstant: side),
            image.centerXAnchor.constraint(equalTo: centerXAnchor),
            image.centerYAnchor.constraint(equalTo: centerYAnchor),
            pin.widthAnchor.constraint(equalToConstant: 16),
            pin.heightAnchor.constraint(equalToConstant: 16),
            pin.centerXAnchor.constraint(equalTo: trailingAnchor, constant: -1),
            pin.centerYAnchor.constraint(equalTo: topAnchor, constant: 1),
            pinImage.centerXAnchor.constraint(equalTo: pin.centerXAnchor),
            pinImage.centerYAnchor.constraint(equalTo: pin.centerYAnchor),
        ])
        setAccessibilityElement(false)
        update()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var allowsVibrancy: Bool { false }

    private func update() {
        image.image = .symbol(symbol, size: (side * 0.48).rounded(), weight: .semibold)
        image.contentTintColor = tint.readable
        needsDisplay = true
        updateLayer()
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = tint.withAlphaComponent(0.15).resolved(for: self)
        pin.layer?.backgroundColor = NSColor.brandNavy.resolved(for: self)
        pin.layer?.borderColor = NSColor.textBackgroundColor.resolved(for: self)
        pinImage.contentTintColor = .brandOnNavy
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateLayer()
    }
}

/// A capsule button: a wash of its color with a navy label (the "main buttons" of `DESIGN.md`), or a full fill.
class PillButton: NSButton {
    var tint: NSColor = .brandSky { didSet { needsDisplay = true } }
    var isFilled = false { didSet { needsDisplay = true } }
    /// The label's color on a wash; navy when nil.
    var labelColor: NSColor? { didSet { needsDisplay = true } }
    /// A line around it instead of a wash (the document chip, set apart from bowls and tags).
    var isOutlined = false { didSet { needsDisplay = true } }
    /// Direction 3: the corner of a card's button (8) instead of a capsule.
    var cornerRadius: CGFloat? { didSet { needsDisplay = true } }

    convenience init(title: String, symbol: String? = nil, tint: NSColor = .brandSky, target: AnyObject?, action: Selector?) {
        self.init(frame: .zero)
        self.title = title
        if let symbol { image = .symbol(symbol, size: 11, weight: .semibold) }
        imagePosition = symbol == nil ? .noImage : .imageLeading
        self.tint = tint
        self.target = target
        self.action = action
        isBordered = false
        font = .systemFont(ofSize: NSFont.smallSystemFontSize + 1, weight: .semibold)
        translatesAutoresizingMaskIntoConstraints = false
        setButtonType(.momentaryPushIn)
        focusRingType = .default
    }

    override var intrinsicContentSize: NSSize {
        var size = super.intrinsicContentSize
        size.width += 20
        size.height = max(size.height + 8, 24)
        return size
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = cornerRadius ?? bounds.height / 2
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        let alpha: CGFloat = isEnabled ? 1 : 0.4
        if isOutlined {
            if isHighlighted {
                tint.withAlphaComponent(0.18 * alpha).setFill()
                path.fill()
            }
            tint.withAlphaComponent(0.7 * alpha).setStroke()
            path.lineWidth = 1
            path.stroke()
        } else {
            // Direction 3: a 15 % wash (navy words), or the full tint when chosen.
            (isFilled ? tint : tint.withAlphaComponent(isHighlighted ? 0.3 : 0.15)).withAlphaComponent(isFilled ? alpha : (isHighlighted ? 0.3 : 0.15) * alpha).setFill()
            path.fill()
        }
        let color = (isFilled ? tint.onFill : labelColor ?? NSColor.brandNavy).withAlphaComponent(alpha)
        let attributes: [NSAttributedString.Key: Any] = [.font: font ?? MacType.font(.callout), .foregroundColor: color]
        let text = NSAttributedString(string: title, attributes: attributes)
        let textSize = text.size()
        var symbolSize = NSSize.zero
        var tinted: NSImage?
        if let image, imagePosition != .noImage {
            tinted = image.tinted(color)
            symbolSize = image.size
        }
        let gap: CGFloat = tinted == nil || title.isEmpty ? 0 : 5
        let total = symbolSize.width + gap + textSize.width
        var x = (bounds.width - total) / 2
        if let tinted {
            tinted.draw(in: NSRect(x: x, y: (bounds.height - symbolSize.height) / 2, width: symbolSize.width, height: symbolSize.height))
            x += symbolSize.width + gap
        }
        text.draw(at: NSPoint(x: x, y: (bounds.height - textSize.height) / 2))
    }
}

extension NSImage {
    /// The image as a template in one color.
    func tinted(_ color: NSColor) -> NSImage {
        let image = NSImage(size: size, flipped: false) { rect in
            self.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        image.isTemplate = false
        return image
    }
}

/// A small state in a row ("Summarized", "Failed", what the queue is doing) as its symbol in its color, a spinner while
/// it is processed, a number beside the symbol where there is one; never as words (owner, 2026-12-02). The words are
/// its tooltip and what VoiceOver says.
final class StateBadge: NSView {
    private let label = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()
    private let icon = NSImageView()

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize - 1, weight: .semibold)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.lineBreakMode = .byTruncatingTail
        spinner.style = .spinning
        spinner.controlSize = .mini
        spinner.isDisplayedWhenStopped = false
        spinner.translatesAutoresizingMaskIntoConstraints = false
        icon.isHidden = true
        icon.setAccessibilityElement(false)
        label.setAccessibilityElement(false)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        let stack = NSStackView(views: [spinner, icon, label])
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// How hard its number resists being cut; at the label's default (750) a list row measured wider than its column
    /// (`ListRowParts.stateResistance`).
    func setResistance(_ priority: NSLayoutConstraint.Priority) {
        label.setContentCompressionResistancePriority(priority, for: .horizontal)
        icon.setContentCompressionResistancePriority(priority, for: .horizontal)
    }

    /// `text`: the state in words (tooltip, VoiceOver), nil hides the badge; `symbol` stands unless `spinning`;
    /// `count` beside it.
    func show(_ text: String?, color: NSColor = .secondaryLabelColor, spinning: Bool = false, symbol: String? = nil, count: Int? = nil) {
        isHidden = text == nil
        toolTip = text
        setAccessibilityLabel(text)
        label.stringValue = count.map { $0.formatted() } ?? ""
        label.isHidden = count == nil
        label.textColor = color
        icon.isHidden = spinning || symbol == nil
        if let symbol, !spinning {
            icon.image = .symbol(symbol, size: NSFont.smallSystemFontSize, weight: .semibold)
            icon.contentTintColor = color
        }
        if spinning { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
    }
}

/// The Mac's one empty view, for an empty list, detail, sheet or the chat's start: symbol, title, a line of
/// explanation, in the middle of the room it is pinned to (across and up and down). Title and message wrap.
final class EmptyMessageView: NSView {
    private let image = NSImageView()
    private let title = NSTextField(wrappingLabelWithString: "")
    private let message = NSTextField(wrappingLabelWithString: "")
    private let stack = NSStackView()

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        image.contentTintColor = .tertiaryLabelColor
        title.font = MacType.font(.title2, weight: .semibold)
        title.textColor = .secondaryLabelColor
        title.alignment = .center
        title.preferredMaxLayoutWidth = 280
        title.isSelectable = false
        message.isSelectable = false
        message.textColor = .secondaryLabelColor
        message.alignment = .center
        message.preferredMaxLayoutWidth = 260
        [image, title, message].forEach(stack.addArrangedSubview)
        stack.orientation = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: Space.xl),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -Space.xl),
            stack.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: Space.s),
            title.widthAnchor.constraint(lessThanOrEqualToConstant: 280),
            message.widthAnchor.constraint(lessThanOrEqualToConstant: 280),
        ])
        // In the middle; a room too low for it keeps its top in view.
        let middle = stack.centerYAnchor.constraint(equalTo: centerYAnchor)
        middle.priority = .defaultHigh
        middle.isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The room reaches up over bars (a list's segment and filters) so the message stands at the same place on every
    /// page; it never goes up under them.
    func keepBelow(_ anchor: NSLayoutYAxisAnchor) {
        stack.topAnchor.constraint(greaterThanOrEqualTo: anchor, constant: Space.s).isActive = true
    }

    /// Title and message wrap at the width the room gives (at most 280): with a fixed wrap width the labels asked for
    /// the height of fewer lines than they got in a narrow list column, and the message was cut after its first line.
    override func layout() {
        let width = max(min(280, bounds.width - 40), 60)
        var changed = false
        for label in [title, message] where label.preferredMaxLayoutWidth != width {
            label.preferredMaxLayoutWidth = width
            label.invalidateIntrinsicContentSize()
            changed = true
        }
        super.layout()
        if changed { needsLayout = true }
    }

    /// Only a message: clicks go through to what is below it (the empty Inbox's top card).
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(title: String, message: String, symbol: String) {
        image.image = .symbol(symbol, size: 34, weight: .light)
        self.title.stringValue = title
        self.message.stringValue = message
        self.message.isHidden = message.isEmpty
        setAccessibilityElement(true)
        setAccessibilityLabel(message.isEmpty ? title : "\(title). \(message)")
    }
}

extension NSTextField {
    static func label(_ text: String = "", font: NSFont = .systemFont(ofSize: NSFont.systemFontSize), color: NSColor = .labelColor, lines: Int = 1) -> NSTextField {
        // More than one line: broken between words, the last line cut with "…" (`WrappingLabel`). A truncating line
        // break mode turns the cell's wrapping off, so such a label stayed on one line ("Quarterly Planning…").
        if lines != 1 { return WrappingLabel(text, font: font, color: color, lines: lines) }
        let field = NSTextField(labelWithString: text)
        field.font = font
        field.textColor = color
        field.maximumNumberOfLines = lines
        field.lineBreakMode = .byTruncatingTail
        field.translatesAutoresizingMaskIntoConstraints = false
        field.isSelectable = false
        return field
    }
}

private enum ColumnWidthKey { nonisolated(unsafe) static var key: UInt8 = 0 }

extension NSTableCellView {
    /// Where the cell is laid out: in its row at the width the table holds it at (`Cell_Width`; a table without
    /// automatic row heights has none, its row's width counts), in its row at another width (a moment between two, or
    /// a row just made, before the table holds its cell), or out of the table (the table measuring its height).
    enum RowPlacement { case held, between, measured }

    var rowPlacement: RowPlacement {
        // A row out of the table: the table measuring a row's height with a row of its own, the cell's width not held.
        guard let row = superview as? NSTableRowView, let table = enclosingTable else { return .measured }
        guard let held = (constraints + row.constraints).first(where: { $0.identifier == "Cell_Width" && $0.firstItem === self })
        else { return table.usesAutomaticRowHeights ? .between : .held }
        return abs(frame.width - held.constant) <= 0.5 ? .held : .between
    }

    /// The column's width as the table last held the cell at it, kept as a constraint just below the table's own
    /// (`AppointmentLine.cellWidthPriority` - 1), above every part of the row: in its row the table's wins (a new
    /// width), out of it, where the table measures the row's height and holds no width, it keeps the cell at the
    /// column's width. Without it the cell took the width its parts asked for there (356 pt for a 252 pt column, the
    /// title on one line), the row was measured too low, and the title's two lines were cut.
    private func holdColumnWidth() {
        guard rowPlacement == .held, let row = superview as? NSTableRowView,
              (constraints + row.constraints).contains(where: { $0.identifier == "Cell_Width" && $0.firstItem === self })
        else { return }
        if let kept = objc_getAssociatedObject(self, &ColumnWidthKey.key) as? NSLayoutConstraint {
            if abs(kept.constant - frame.width) > 0.5 { kept.constant = frame.width }
            return
        }
        let kept = widthAnchor.constraint(equalToConstant: frame.width)
        kept.priority = .init(AppointmentLine.cellWidthPriority - 1)
        kept.identifier = "Porridge_ColumnWidth"
        kept.isActive = true
        objc_setAssociatedObject(self, &ColumnWidthKey.key, kept, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    private var enclosingTable: NSTableView? {
        var view = superview
        while let current = view, !(current is NSTableView) { view = current.superview }
        return view as? NSTableView
    }

    /// Whether what the row shows may be decided now (`rowPlacement` is `.held`); else the cell is laid out once more
    /// on the next turn of the run loop, so it is decided once the table holds it at its column's width (a pass at
    /// that width need not follow by itself: the due day under an appointment stayed beside a title cut to "B…").
    func decidesAtColumnWidth() -> Bool {
        if rowPlacement == .held { return true }
        DispatchQueue.main.async { [weak self] in self?.needsLayout = true }
        return false
    }

    /// A cell of a table with automatic row heights and labels of several lines: once the cell knows its width, the
    /// labels measure their lines for it and the table measures the row again. The table works out a row's height
    /// before the cell is laid out at the column's width, when a wrapping label still counts one line.
    func fitWrappingLabels(_ labels: [NSTextField]) {
        holdColumnWidth()
        // In its row only at the width the table holds it at, with the labels laid out for it; out of a row only a
        // label never measured yet. A label measured again in every pass, out of the row at one width and in it at
        // another, took 226 pt, then 76 pt, then 226 pt again (the running appointment's title), the row measured anew
        // each time.
        let placement = rowPlacement
        if placement == .between { return }
        if placement == .held, labels.contains(where: { !$0.isHidden && convert($0.frame, from: $0.superview).maxX > bounds.width + 2.5 }) {
            return
        }
        var changed = false
        for label in labels where !label.isHidden {
            // The width of its alignment rect, which its intrinsic size and the constraints speak of: the frame is
            // 4 pt wider (the field's insets), and with it the label asked for 4 pt more each time, was held back by
            // the cell, measured again, and so on (hundreds of passes of a section's footnote at the start).
            let width = label.alignmentRect(forFrame: label.frame).width
            guard width > 0, abs(label.preferredMaxLayoutWidth - width) > 0.5,
                  placement == .held || label.preferredMaxLayoutWidth == 0 else { continue }
            #if DEBUG
            LayoutWatch.refit(self, from: label.preferredMaxLayoutWidth, to: width)
            #endif
            label.preferredMaxLayoutWidth = width
            label.invalidateIntrinsicContentSize()
            changed = true
        }
        guard changed else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let table = self.enclosingTable else { return }
            let row = table.row(for: self)
            if row >= 0 { table.noteHeightOfRows(withIndexesChanged: IndexSet(integer: row)) }
        }
    }
}

extension NSStackView {
    static func horizontal(_ views: [NSView], spacing: CGFloat = 8, alignment: NSLayoutConstraint.Attribute = .centerY) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.spacing = spacing
        stack.alignment = alignment
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    static func vertical(_ views: [NSView], spacing: CGFloat = 8, alignment: NSLayoutConstraint.Attribute = .leading) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.spacing = spacing
        stack.alignment = alignment
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }
}

extension NSView {
    /// Pins the view to the edges of its superview, with insets.
    func pinEdges(to other: NSView, insets: NSEdgeInsets = NSEdgeInsets()) {
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: other.leadingAnchor, constant: insets.left),
            trailingAnchor.constraint(equalTo: other.trailingAnchor, constant: -insets.right),
            topAnchor.constraint(equalTo: other.topAnchor, constant: insets.top),
            bottomAnchor.constraint(equalTo: other.bottomAnchor, constant: -insets.bottom),
        ])
    }

    /// Pins the view to the edges of its superview, its bottom only just below the priority a window keeps its size
    /// with (500): the view fills the room it is given, but however high its content asks to be (a wrapping label
    /// measured in a column still opening, a few pt wide, counts one character per line), it never makes the window
    /// taller; it is cut at the bottom instead.
    func pinEdgesKeepingWindowSize(to other: NSView, insets: NSEdgeInsets = NSEdgeInsets()) {
        translatesAutoresizingMaskIntoConstraints = false
        let bottom = bottomAnchor.constraint(equalTo: other.bottomAnchor, constant: -insets.bottom)
        bottom.priority = .init(NSLayoutConstraint.Priority.windowSizeStayPut.rawValue - 1)
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: other.leadingAnchor, constant: insets.left),
            trailingAnchor.constraint(equalTo: other.trailingAnchor, constant: -insets.right),
            topAnchor.constraint(equalTo: other.topAnchor, constant: insets.top),
            bottom,
        ])
    }
}

/// "Now · until 13:30" (direction 3): navy words on a green capsule, over the running appointment's title.
final class NowPillLabel: NSView {
    private let label = NSTextField.label(font: .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .bold), color: .brandOnFill)

    var text: String {
        get { label.stringValue }
        set { label.stringValue = newValue }
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
        ])
        setContentHuggingPriority(.required, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.brandTask.resolved(for: self)
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
    }
}

/// Options side by side on the pale blue surface of the week bar (direction 3: the tabs of an entry, Summary, Note,
/// Transcript): the chosen one a sky wash with sky words, the others grey; a corner of 12 outside, 9 inside.
final class StripSegmentedControl: NSControl {
    private let row = NSStackView()
    private var buttons: [NSButton] = []
    private var labels: [String] = []

    /// The option chosen; -1: none.
    var selectedSegment = -1 { didSet { render() } }

    var segmentCount: Int {
        get { labels.count }
        set {
            labels = Array(labels.prefix(newValue)) + Array(repeating: "", count: max(0, newValue - labels.count))
            rebuild()
        }
    }

    func setLabel(_ label: String, forSegment index: Int) {
        guard labels.indices.contains(index) else { return }
        labels[index] = label
        rebuild()
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        row.orientation = .horizontal
        row.distribution = .fillEqually
        row.spacing = 4
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -3),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
        ])
        setAccessibilityRole(.radioGroup)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.surfaceStrip.resolved(for: self)
        layer?.borderColor = NSColor.surfaceStripEdge.resolved(for: self)
        render()
    }

    private func rebuild() {
        while buttons.count > labels.count { buttons.removeLast().removeFromSuperview() }
        while buttons.count < labels.count {
            let button = NSButton(title: "", target: self, action: #selector(clicked(_:)))
            button.isBordered = false
            button.wantsLayer = true
            button.layer?.cornerRadius = 9
            button.layer?.cornerCurve = .continuous
            button.setButtonType(.momentaryChange)
            button.setAccessibilityRole(.radioButton)
            buttons.append(button)
            row.addArrangedSubview(button)
            button.heightAnchor.constraint(equalToConstant: 24).isActive = true
        }
        render()
    }

    private func render() {
        for (index, button) in buttons.enumerated() {
            let chosen = index == selectedSegment
            button.tag = index
            button.attributedTitle = NSAttributedString(string: labels[index], attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.systemFontSize - 1, weight: .semibold),
                .foregroundColor: chosen ? NSColor.brandSkyText : NSColor.secondaryLabelColor,
            ])
            button.layer?.backgroundColor = chosen ? NSColor.brandSky.withAlphaComponent(0.15).resolved(for: self) : nil
            button.setAccessibilityValue(chosen ? 1 : 0)
            button.setAccessibilityLabel(labels[index])
        }
    }

    @objc private func clicked(_ sender: NSButton) {
        selectedSegment = sender.tag
        sendAction(action, to: target)
    }
}
