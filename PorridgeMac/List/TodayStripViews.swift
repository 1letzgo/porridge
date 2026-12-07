import AppKit

// MARK: - The day strip

/// The week in Today's head (`DayStrip`), under the date line: seven days of the week of the day shown, the day shown in
/// a filled sky rectangle with rounded corners around weekday and number, today (when not shown) in a sky outline of it,
/// up to three dots under each (navy appointments, green to-dos due, red late ones today) and a green ring around today
/// for what is done of it. A
/// click shows the day; a sideways swipe on the trackpad over the strip pages a week (the day shown stays; ⌥← and ⌥→
/// page the day shown by a week). Below 300 pt of list column five days, from the day before the one shown. A to-do
/// dragged onto a day gets it as its due day (woday stage 5, `DayDrop`); a note or a link is refused with "Only to-dos
/// get a day".
final class DayStripView: NSView {
    /// A day was clicked.
    var onPick: ((Date) -> Void)?
    /// The dots and rings of the days asked for (`DayStrip.marks`).
    var marks: (([Date]) -> [DayStrip.Day])?

    private var shown = Date.distantPast
    private var now = Date()
    /// Weeks paged away from the day shown by swiping; back to 0 when another day is shown.
    private var weeks = 0
    private var isNarrow = false
    private var swipe: CGFloat = 0
    /// The swipe going on is the strip's (it started sideways); `decided`: its first movement was seen.
    private var isSwiping = false
    private var decided = false
    private let row = NSStackView()

    /// The strip's own width below which it has five days: seven days need 32 pt each (a narrower mark below 40 pt,
    /// `DayStripCell`), so the list column's narrowest width (260 pt, a strip of about 229) still has the whole week.
    static let narrowWidth: CGFloat = 7 * 32

    init() {
        super.init(frame: .zero)
        row.orientation = .horizontal
        row.distribution = .fillEqually
        row.spacing = 0
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        // Direction 3: the week on a pale blue surface (corner 12, an edge), its days 8 pt inside it.
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.inset.width),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.inset.width),
            row.topAnchor.constraint(equalTo: topAnchor, constant: Self.inset.height),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.inset.height),
        ])
        registerForDraggedTypes([.porridgeNote])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(String(localized: "Week"))
        setAccessibilityIdentifier("TodayDayStrip")
        setAccessibilityCustomActions([
            NSAccessibilityCustomAction(name: String(localized: "Previous Week")) { [weak self] in self?.page(by: -1); return true },
            NSAccessibilityCustomAction(name: String(localized: "Next Week")) { [weak self] in self?.page(by: 1); return true },
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The days' room inside the surface.
    static let inset = NSSize(width: 8, height: 4)

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.surfaceStrip.resolved(for: self)
        layer?.borderColor = NSColor.surfaceStripEdge.resolved(for: self)
    }

    /// Shows the week of `shown` (or the week swiped to, while the same day is shown).
    func show(shown: Date, now: Date) {
        if !Calendar.current.isDate(shown, inSameDayAs: self.shown) { weeks = 0 }
        self.shown = shown
        self.now = now
        reload()
    }

    /// The dots again (the bowls' calendar window was read in the background, `TodayCalendar.windowToken`).
    func reloadMarks() {
        reload()
    }

    /// The week of the day shown again, after a swipe took the strip away from it (a press on Today).
    func showShownWeek() {
        guard weeks != 0 else { return }
        weeks = 0
        reload()
    }

    /// The strip of the day shown moved by `weeks` weeks.
    func page(by weeks: Int) {
        self.weeks += weeks
        reload()
    }

    override func layout() {
        super.layout()
        let narrow = bounds.width > 0 && bounds.width - 2 * Self.inset.width < Self.narrowWidth
        if narrow != isNarrow {
            isNarrow = narrow
            reload()
        }
    }

    private func reload() {
        let days = DayStrip.days(around: shown, weeks: weeks, narrow: isNarrow)
        let marks = marks?(days) ?? days.map { DayStrip.Day(date: $0) }
        while row.arrangedSubviews.count > marks.count { row.arrangedSubviews.last?.removeFromSuperview() }
        while row.arrangedSubviews.count < marks.count {
            let cell = DayStripCell()
            cell.target = self
            cell.action = #selector(dayClicked(_:))
            row.addArrangedSubview(cell)
        }
        for (cell, day) in zip(row.arrangedSubviews.compactMap { $0 as? DayStripCell }, marks) {
            cell.show(day, isToday: TodayDay.isToday(day.date, now: now), isShown: Calendar.current.isDate(day.date, inSameDayAs: shown), now: now)
        }
    }

    // MARK: Dropping a to-do on a day

    /// The day under a point of the window.
    func cell(at windowPoint: NSPoint) -> DayStripCell? {
        row.arrangedSubviews.compactMap { $0 as? DayStripCell }.first { cell in
            cell.bounds.contains(cell.convert(windowPoint, from: nil))
        }
    }

    /// How many days the strip shows, for the debug driver.
    var debugDayCount: Int { row.arrangedSubviews.count }

    /// The first and the last day in sight ("yyyy-MM-dd…yyyy-MM-dd"), for the debug driver.
    var debugWeek: String {
        let keys = row.arrangedSubviews.compactMap { ($0 as? DayStripCell)?.day.map { Todos.dueKey($0.date) } }
        return (keys.first ?? "-") + "…" + (keys.last ?? "-")
    }

    /// The cell of a day ("yyyy-MM-dd"), for the debug driver.
    func cell(for key: String) -> DayStripCell? {
        row.arrangedSubviews.compactMap { $0 as? DayStripCell }.first { $0.day.map { Todos.dueKey($0.date) } == key }
    }

    private var dropCell: DayStripCell? {
        didSet {
            guard oldValue !== dropCell else { return }
            oldValue?.isDropTarget = false
            dropCell?.isDropTarget = true
        }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let cell = cell(at: sender.draggingLocation)
        let target = cell?.day.map { DayDrop.Target.day(Todos.dueKey($0.date)) }
        let operation = DayDropHint.evaluate(sender.draggingPasteboard, on: target, at: sender.draggingLocation, in: window)
        dropCell = operation.isEmpty ? nil : cell
        return operation
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        dropCell = nil
        DayDropHint.hide()
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        dropCell = nil
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dropCell != nil
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let day = dropCell?.day
        dropCell = nil
        return DayDropHint.perform(sender.draggingPasteboard, on: day.map { .day(Todos.dueKey($0.date)) })
    }

    @objc private func dayClicked(_ sender: DayStripCell) {
        guard let day = sender.day else { return }
        onPick?(day.date)
    }

    /// A sideways swipe of two fingers pages one week (left: the next one) when the fingers lift. Whether a swipe is the
    /// strip's is settled by its first movement: one that starts sideways is the strip's to its end, its coasting
    /// included (which pages nothing more: one swipe, one week); one that starts up or down scrolls the list, all of it.
    /// Before, the coasting after the fingers lifted added to the next swipe's sum and the first event of a scroll of
    /// the list right after a swipe was taken by the strip.
    override func scrollWheel(with event: NSEvent) {
        guard event.hasPreciseScrollingDeltas else { return super.scrollWheel(with: event) }
        if event.momentumPhase != [] {
            guard isSwiping else { return super.scrollWheel(with: event) }
            if event.momentumPhase == .ended || event.momentumPhase == .cancelled { isSwiping = false }
            return
        }
        if event.phase == .mayBegin || event.phase == .began {
            swipe = 0
            isSwiping = false
            decided = false
        }
        if !decided, event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0 {
            decided = true
            isSwiping = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
        }
        guard isSwiping else { return super.scrollWheel(with: event) }
        swipe += event.scrollingDeltaX
        if event.phase == .ended || event.phase == .cancelled {
            if event.phase == .ended, abs(swipe) > 40 { page(by: swipe < 0 ? 1 : -1) }
            swipe = 0
        }
    }
}

/// One day of the strip: "MON" over its number (in the mark of the day shown or of today), the dots; a button VoiceOver reads as "Monday, 30 November,
/// today, 3 appointments, 3 to-dos due, 2 of 5 done".
final class DayStripCell: NSButton {
    private(set) var day: DayStrip.Day?
    private var isToday = false
    private var isShown = false
    /// A to-do is dragged over the day: a sky outline with a halo.
    var isDropTarget = false {
        didSet { if isDropTarget != oldValue { needsDisplay = true } }
    }

    init() {
        super.init(frame: .zero)
        isBordered = false
        title = ""
        setButtonType(.momentaryChange)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 68).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: 36, height: 68) }

    func show(_ day: DayStrip.Day, isToday: Bool, isShown: Bool, now: Date) {
        self.day = day
        self.isToday = isToday
        self.isShown = isShown
        setAccessibilityLabel(DayStrip.accessibilityLabel(day, now: now))
        setAccessibilitySelected(isShown)
        setAccessibilityIdentifier("TodayStripDay-" + Todos.dueKey(day.date))
        toolTip = TodayDay.fullDate(day.date)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let day else { return }
        let center = bounds.midX
        // The day shown: a filled sky rectangle with rounded corners around weekday and number together, both navy on
        // it (owner, 2026-11-30, from a screenshot: "Die Markierung des aktiven Tages"; before a filled circle for today
        // and a ring for the day shown, around the number alone); today when not shown a sky outline of the same shape,
        // weekday and number in sky; narrower where the day has less than 40 pt (the weekday a point smaller there).
        let small = bounds.width < 40
        let markWidth = min(40, max(24, bounds.width - (small ? 4 : 8)))
        let mark = NSRect(x: (center - markWidth / 2).rounded(), y: 6, width: markWidth, height: 44)
        let radius: CGFloat = 11
        func outline(_ outset: CGFloat) -> NSBezierPath {
            NSBezierPath(roundedRect: mark.insetBy(dx: -outset, dy: -outset), xRadius: radius + outset, yRadius: radius + outset)
        }
        if isDropTarget {
            NSColor.brandSky.withAlphaComponent(0.25).setFill()
            outline(6).fill()
        }
        if isShown {
            NSColor.brandSky.setFill()
            outline(0).fill()
        } else if isDropTarget {
            NSColor.brandSky.withAlphaComponent(0.16).setFill()
            outline(0).fill()
        } else if isHighlighted {
            NSColor.quaternaryLabelColor.setFill()
            outline(0).fill()
        }
        if isDropTarget {
            NSColor.brandSky.setStroke()
            let ring = outline(3.5)
            ring.lineWidth = 2
            ring.stroke()
        } else if isToday, !isShown {
            NSColor.brandSky.setStroke()
            let ring = outline(-0.75)
            ring.lineWidth = 1.5
            ring.stroke()
        }
        // Today's ring of what is done, 3.5 pt outside the mark, from the middle of its top edge, clockwise.
        if let progress = day.progress, !isDropTarget {
            let track = outline(3.5)
            track.lineWidth = 2.5
            NSColor.brandTask.withAlphaComponent(0.2).setStroke()
            track.stroke()
            if progress.fraction > 0 {
                let arc = Self.markPath(mark.insetBy(dx: -3.5, dy: -3.5), radius: radius + 3.5)
                arc.lineWidth = 2.5
                arc.lineCapStyle = .round
                // Flipped: drawn from the top edge's middle towards the right, as far as what is done.
                let total = Self.length(of: arc)
                arc.setLineDash([total * CGFloat(progress.fraction), total * 2], count: 2, phase: 0)
                NSColor.brandTask.setStroke()
                arc.stroke()
            }
        }
        let markText: NSColor? = isShown ? NSColor.brandSky.onFill : isToday ? .brandSkyText : nil
        let weekday = NSAttributedString(string: DayStrip.weekday(day.date), attributes: [
            .font: NSFont.systemFont(ofSize: small ? 9 : 10, weight: .bold),
            .foregroundColor: markText ?? NSColor.secondaryLabelColor,
            .kern: 0.2,
        ])
        let weekdaySize = weekday.size()
        weekday.draw(at: NSPoint(x: center - weekdaySize.width / 2, y: mark.minY + 6))
        let number = NSAttributedString(string: DayStrip.number(day.date), attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: small ? 13 : 15, weight: .bold),
            // The weekend's numbers in the secondary color, unless marked; no wash behind them (owner, 2026-11-30:
            // "Wochenenden ohne Extra Kasten um die tage, nur Beschriftung etwas ausgrauen im vergleich zum schwarz").
            .foregroundColor: markText ?? (day.isWeekend ? NSColor.secondaryLabelColor : NSColor.labelColor),
        ])
        let numberSize = number.size()
        number.draw(at: NSPoint(x: center - numberSize.width / 2, y: mark.minY + 6 + weekdaySize.height + 1 + (small ? 2 : 0)))
        // The dots.
        var colors: [NSColor] = []
        if day.hasAppointments { colors.append(NSColor.brandNavy.withAlphaComponent(0.7)) }
        if day.hasDue { colors.append(.brandTask) }
        if day.hasOverdue { colors.append(.systemRed) }
        let total = CGFloat(colors.count) * 5 + CGFloat(max(colors.count - 1, 0)) * 3
        var x = center - total / 2
        for color in colors {
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: x, y: 59, width: 5, height: 5)).fill()
            x += 8
        }
    }

    /// A rectangle with rounded corners as one path from the middle of its top edge, clockwise on screen (the view is
    /// flipped), for the ring of what is done.
    static func markPath(_ rect: NSRect, radius: CGFloat) -> NSBezierPath {
        let radius = min(radius, rect.width / 2, rect.height / 2)
        let path = NSBezierPath()
        path.move(to: NSPoint(x: rect.midX, y: rect.minY))
        path.appendArc(from: NSPoint(x: rect.maxX, y: rect.minY), to: NSPoint(x: rect.maxX, y: rect.maxY), radius: radius)
        path.appendArc(from: NSPoint(x: rect.maxX, y: rect.maxY), to: NSPoint(x: rect.minX, y: rect.maxY), radius: radius)
        path.appendArc(from: NSPoint(x: rect.minX, y: rect.maxY), to: NSPoint(x: rect.minX, y: rect.minY), radius: radius)
        path.appendArc(from: NSPoint(x: rect.minX, y: rect.minY), to: NSPoint(x: rect.midX, y: rect.minY), radius: radius)
        path.close()
        return path
    }

    /// The length of a path, its curves flattened.
    static func length(of path: NSBezierPath) -> CGFloat {
        let flat = path.flattened
        var total: CGFloat = 0
        var last = NSPoint.zero
        var first = NSPoint.zero
        var points = [NSPoint](repeating: .zero, count: 3)
        for index in 0..<flat.elementCount {
            switch flat.element(at: index, associatedPoints: &points) {
            case .moveTo:
                last = points[0]
                first = points[0]
            case .lineTo, .curveTo, .cubicCurveTo, .quadraticCurveTo:
                total += hypot(points[0].x - last.x, points[0].y - last.y)
                last = points[0]
            case .closePath:
                total += hypot(first.x - last.x, first.y - last.y)
                last = first
            @unknown default:
                break
            }
        }
        return total
    }
}

/// Today's day picker (owner, 2026-11-29: "statt < und > ordentlichen Date picker"): a graphical calendar of the month of
/// the day shown (`NSDatePicker`, `.clockAndCalendar`, the date only) and "Today". A day clicked is chosen at once.
final class TodayDayPickerController: NSViewController {
    let picker = NSDatePicker()
    /// The day chosen; nil: today.
    var onPick: ((Date?) -> Void)?
    private let day: Date
    /// The picker's date before its last change: a change of month alone (its arrows keep the day of the month) only
    /// pages the calendar.
    private var last: Date

    init(day: Date) {
        self.day = day
        last = day
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        picker.datePickerStyle = .clockAndCalendar
        picker.datePickerElements = .yearMonthDay
        picker.datePickerMode = .single
        picker.isBordered = false
        picker.drawsBackground = false
        picker.dateValue = day
        picker.target = self
        picker.action = #selector(picked)
        picker.setAccessibilityLabel(String(localized: "Choose Day"))
        picker.setAccessibilityIdentifier("TodayDatePicker")
        let title = NSTextField.label(String(localized: "Choose Day"), font: .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold))
        let today = NSButton(title: String(localized: "Today"), target: self, action: #selector(goToday))
        today.controlSize = .small
        today.bezelStyle = .push
        today.setAccessibilityIdentifier("TodayPickerToday")
        // The day the calendar has (after paging months, a day of the same number is chosen with this).
        let show = NSButton(title: String(localized: "Show"), target: self, action: #selector(showPicked))
        show.controlSize = .small
        show.bezelStyle = .push
        show.keyEquivalent = "\r"
        show.setAccessibilityIdentifier("TodayPickerShow")
        let head = NSStackView.horizontal([title, NSView(), today, show], spacing: 6)
        let stack = NSStackView.vertical([head, picker], spacing: Space.s, alignment: .leading)
        head.widthAnchor.constraint(equalTo: picker.widthAnchor, constant: 8).isActive = true
        let root = NSView()
        root.addSubview(stack)
        stack.pinEdges(to: root, insets: NSEdgeInsets(top: Space.macCardPadding, left: Space.macCardPadding, bottom: Space.macCardPadding, right: Space.macCardPadding))
        view = root
    }

    @objc private func picked() {
        let calendar = Calendar.current
        let new = picker.dateValue
        defer { last = new }
        // The month's arrows keep the day of the month: only the calendar pages. A day clicked is chosen at once.
        guard calendar.component(.day, from: new) != calendar.component(.day, from: last) else { return }
        onPick?(calendar.startOfDay(for: new))
    }

    @objc private func showPicked() {
        onPick?(Calendar.current.startOfDay(for: picker.dateValue))
    }

    @objc func goToday() {
        onPick?(nil)
    }

    /// The debug driver: a day as if clicked.
    func choose(_ date: Date) {
        picker.dateValue = date
        if Calendar.current.component(.day, from: date) == Calendar.current.component(.day, from: last) { showPicked() } else { picked() }
    }
}
