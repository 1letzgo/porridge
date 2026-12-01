import AppKit

/// The bar of a row of Today's timeline (`TimelineTrack`; owner, 2026-11-30, from a screenshot: "Und die Art der
/// Timeline Aufbau Markierung"), between the time column and the icon, as high as the cell and a point beyond it on
/// either side (the table leaves 2 pt between rows, the line runs through them): the bar over the cell's content
/// (rounded where it begins or ends, running on to the cell's edge into an entry under its appointment), the line to the
/// bar above and below (solid when joined, dashed over free time). A past row's bar paler.
final class TimelineBarView: NSView {
    /// The cell's room above and below its content (`row` 9 pt in) plus the point beyond the cell.
    static let room: CGFloat = 10
    static let barWidth: CGFloat = 4
    /// The bar's leading edge from the cell's: after the 10 pt in and the 52 pt time column, 8 pt on.
    static let leading: CGFloat = 10 + TimelineSlot.columnWidth + 8
    /// The space after the time column, the bar in its middle.
    static let columnGap: CGFloat = 20

    var bar: TimelineTrack.Bar? {
        didSet { if bar != oldValue { needsDisplay = true } }
    }

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Placed in a cell: from a point above it to a point below it, the bar's width plus room for the line.
    func place(in cell: NSView) {
        translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(self)
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: Self.leading - 2),
            widthAnchor.constraint(equalToConstant: Self.barWidth + 4),
            topAnchor.constraint(equalTo: cell.topAnchor, constant: -1),
            bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: 1),
        ])
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let bar else { return }
        let x: CGFloat = 2
        let top = bar.startsHere ? Self.room : 0
        let bottom = bar.endsHere ? bounds.height - Self.room : bounds.height
        let rect = NSRect(x: x, y: top, width: Self.barWidth, height: max(bottom - top, Self.barWidth))
        let radius = Self.barWidth / 2
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        // Square where it runs on into the next cell or comes from the one above.
        if !bar.startsHere { path.append(NSBezierPath(rect: NSRect(x: x, y: top, width: Self.barWidth, height: radius))) }
        if !bar.endsHere { path.append(NSBezierPath(rect: NSRect(x: x, y: rect.maxY - radius, width: Self.barWidth, height: radius))) }
        Self.color(bar.tint).withAlphaComponent(bar.isOver ? 0.35 : 1).setFill()
        path.fill()
        let middle = x + Self.barWidth / 2
        if bar.startsHere, let above = bar.above { Self.line(above, from: 0, to: top - 2, x: middle) }
        if bar.endsHere, let below = bar.below { Self.line(below, from: bottom + 2, to: bounds.height, x: middle) }
    }

    /// The thin line between two bars: solid, or dashed over free time.
    static func line(_ link: TimelineTrack.Link, from top: CGFloat, to bottom: CGFloat, x: CGFloat) {
        guard bottom > top else { return }
        let path = NSBezierPath()
        path.move(to: NSPoint(x: x, y: top))
        path.line(to: NSPoint(x: x, y: bottom))
        path.lineWidth = 1.5
        if link != .joined { path.setLineDash([3, 3], count: 2, phase: 0) }
        NSColor.secondaryLabelColor.withAlphaComponent(0.45).setStroke()
        path.stroke()
    }

    /// The bar's color: the calendar's, the bowls' violet, the appointments' navy or the to-do's kind.
    static func color(_ tint: TimelineTrack.Tint) -> NSColor {
        switch tint {
        case .calendar(let hex):
            guard let rgb = TimelineTrack.rgb(hex) else { return .brandNavy }
            return NSColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
        case .bowl: return .brandProject
        case .appointment: return .brandNavy
        case .kind(let kind): return .kind(kind)
        }
    }
}

/// The free time between two rows of Today's timeline: the dashed line on in the bars' track and the time beside it
/// ("30m", "2h 15m") in the icons' column, quiet; VoiceOver reads "30 minutes free".
final class TimelineGapCellView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("timelineGap")
    private let label = NSTextField.label(font: .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium), color: .secondaryLabelColor)
    private let line = GapLineView()

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        label.translatesAutoresizingMaskIntoConstraints = false
        line.translatesAutoresizingMaskIntoConstraints = false
        addSubview(line)
        addSubview(label)
        NSLayoutConstraint.activate([
            line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: TimelineBarView.leading - 2),
            line.widthAnchor.constraint(equalToConstant: TimelineBarView.barWidth + 4),
            line.topAnchor.constraint(equalTo: topAnchor, constant: -1),
            line.bottomAnchor.constraint(equalTo: bottomAnchor, constant: 1),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10 + TimelineSlot.columnWidth + TimelineBarView.columnGap),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            // A fixed, low row, not by the length of the free time (2026-11-30, after a look at the bars: "Lücken
            // kompakt machen"): the time in the middle of the line from bar to bar.
            label.topAnchor.constraint(equalTo: topAnchor, constant: 0),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: 0),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityIdentifier("TimelineGap")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(minutes: Int) {
        label.stringValue = TimelineTrack.freeText(minutes: minutes)
        setAccessibilityLabel(TimelineTrack.freeLabel(minutes: minutes))
    }

    private final class GapLineView: NSView {
        override var isFlipped: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            TimelineBarView.line(.free(minutes: 0), from: 0, to: bounds.height, x: 2 + TimelineBarView.barWidth / 2)
        }
    }
}
