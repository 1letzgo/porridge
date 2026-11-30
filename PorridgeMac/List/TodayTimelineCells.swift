import AppKit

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
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10 + TimelineSlot.columnWidth + 12),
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

    func show(count: Int, isExpanded: Bool) {
        label.stringValue = String(localized: "\(count) Earlier Appointments")
        chevron.image = .symbol(isExpanded ? "chevron.down" : "chevron.right", size: 10, weight: .bold)
        setAccessibilityLabel(label.stringValue)
        setAccessibilityValue(isExpanded ? String(localized: "Shown") : String(localized: "Folded"))
    }
}
