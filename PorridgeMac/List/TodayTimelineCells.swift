import AppKit

/// Today's now line (today only): the time and a dot in sky, then a sky line across the row. Sky, not red: red means
/// late, deleting and recording in Porridge. The list draws it again every minute.
final class NowLineCellView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("now-line")
    private let time = NSTextField.label(font: .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .bold), color: .brandSkyText)
    private let dot = NSView()
    private let line = NSView()

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        for view in [time, dot, line] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 4
        line.wantsLayer = true
        NSLayoutConstraint.activate([
            time.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            time.widthAnchor.constraint(equalToConstant: TimelineSlot.columnWidth),
            time.centerYAnchor.constraint(equalTo: centerYAnchor),
            time.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            time.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
            dot.leadingAnchor.constraint(equalTo: time.trailingAnchor, constant: 4),
            dot.centerYAnchor.constraint(equalTo: centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 8),
            dot.heightAnchor.constraint(equalToConstant: 8),
            line.leadingAnchor.constraint(equalTo: dot.trailingAnchor),
            line.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            line.centerYAnchor.constraint(equalTo: centerYAnchor),
            line.heightAnchor.constraint(equalToConstant: 2),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityIdentifier("TodayNowLine")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        paint()
    }

    func show(_ now: Date) {
        time.stringValue = TodayPlan.time(now)
        setAccessibilityLabel(String(localized: "Now, \(time.stringValue)"))
        paint()
    }

    private func paint() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            dot.layer?.backgroundColor = NSColor.brandSky.cgColor
            line.layer?.backgroundColor = NSColor.brandSky.cgColor
        }
    }
}

/// Appointments over for more than an hour, folded into one row ("3 Earlier Appointments"); a click shows them again
/// after it, another folds them.
final class EarlierAppointmentsCellView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("earlier-appointments")
    private let chevron = NSImageView()
    /// Two lines in a narrow list column rather than cut at its edge.
    private let label = NSTextField.label(font: .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold), color: .secondaryLabelColor, lines: 2)

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        chevron.contentTintColor = .secondaryLabelColor
        let row = NSStackView.horizontal([chevron, label], spacing: 6, alignment: .centerY)
        addSubview(row)
        leading = row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10 + TimelineSlot.columnWidth + 12)
        NSLayoutConstraint.activate([
            leading,
            row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityIdentifier("EarlierAppointments")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        fitWrappingLabels([label])
    }

    private var leading: NSLayoutConstraint!

    /// `inTimeline`: after the time column; without a timeline (nothing at a time ahead) where the rows begin.
    func show(count: Int, isExpanded: Bool, inTimeline: Bool = true) {
        leading.constant = inTimeline ? 10 + TimelineSlot.columnWidth + 12 : 10
        label.stringValue = TodayPlan.earlierTitle(count: count)
        chevron.image = .symbol(isExpanded ? "chevron.down" : "chevron.right", size: 10, weight: .bold)
        setAccessibilityLabel(label.stringValue)
        setAccessibilityValue(isExpanded ? String(localized: "Shown") : String(localized: "Folded"))
    }
}
