import AppKit

/// Sets what a document is by hand, as a sheet on the window: kind, sender, date and amount. From then on it is
/// kept as set (`Documents.set`).
@MainActor
enum DocumentInfoSheet {
    static let currencies = ["EUR", "USD", "GBP", "CHF", "PLN", "BRL"]

    static func edit(_ note: Note, in window: NSWindow?) {
        let info = note.documentInfo ?? DocumentInfo()

        let kind = NSPopUpButton(frame: .zero, pullsDown: false)
        kind.addItem(withTitle: String(localized: "Not Set"))
        for option in DocumentKind.allCases {
            kind.addItem(withTitle: option.title)
            kind.lastItem?.representedObject = option.rawValue
            kind.lastItem?.image = .symbol(option.symbol, size: 12)
        }
        if let current = info.kind, let index = DocumentKind.allCases.firstIndex(of: current) { kind.selectItem(at: index + 1) }

        let sender = NSTextField(string: info.correspondent ?? "")
        sender.placeholderString = String(localized: "Company, office or person")

        let hasDate = NSButton(checkboxWithTitle: "", target: nil, action: nil)
        hasDate.state = info.date == nil ? .off : .on
        hasDate.setAccessibilityLabel(String(localized: "Has a Date"))
        let date = NSDatePicker()
        date.datePickerStyle = .textFieldAndStepper
        date.datePickerElements = .yearMonthDay
        date.dateValue = info.date ?? Date()
        date.isEnabled = info.date != nil
        let toggle = DateToggle(picker: date)
        hasDate.target = toggle
        hasDate.action = #selector(DateToggle.toggled(_:))

        let amount = NSTextField(string: "")
        amount.placeholderString = "0,00"
        let currency = NSPopUpButton(frame: .zero, pullsDown: false)
        currency.addItem(withTitle: String(localized: "None"))
        var codes = currencies
        let parts = DocumentInfo.parts(ofAmount: info.amount)
        if let code = parts?.currency, !codes.contains(code) { codes.append(code) }
        currency.addItems(withTitles: codes)
        if let (value, code) = parts {
            amount.stringValue = value.formatted(.number.precision(.fractionLength(2)).grouping(.never))
            if let code { currency.selectItem(withTitle: code) } else { currency.selectItem(at: 0) }
        } else {
            currency.selectItem(withTitle: Locale.current.currency?.identifier ?? "EUR")
        }

        let grid = NSGridView(views: [
            [NSTextField(labelWithString: String(localized: "Kind:")), kind],
            [NSTextField(labelWithString: String(localized: "Sender:")), sender],
            [NSTextField(labelWithString: String(localized: "Date:")), NSStackView.horizontal([hasDate, date], spacing: 6)],
            [NSTextField(labelWithString: String(localized: "Amount:")), NSStackView.horizontal([amount, currency], spacing: 6)],
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        grid.rowSpacing = Space.s
        grid.columnSpacing = Space.s
        sender.widthAnchor.constraint(equalToConstant: 240).isActive = true
        amount.widthAnchor.constraint(equalToConstant: 120).isActive = true
        grid.frame = NSRect(x: 0, y: 0, width: max(330, grid.fittingSize.width), height: grid.fittingSize.height)

        let alert = NSAlert()

        alert.alertStyle = .warning
        alert.messageText = String(localized: "Document")
        alert.informativeText = String(localized: "What this document is. Set by hand, it is no longer changed automatically.")
        alert.accessoryView = grid
        alert.addButton(withTitle: String(localized: "Save"))
        let cancel = alert.addButton(withTitle: String(localized: "Cancel"))
        cancel.keyEquivalent = "\u{1b}"
        alert.window.initialFirstResponder = sender

        let finish: (NSApplication.ModalResponse) -> Void = { response in
            _ = toggle
            guard response == .alertFirstButtonReturn, let context = note.modelContext else { return }
            // The first row is "None", in the language shown.
            let code = currency.indexOfSelectedItem == 0 ? nil : currency.titleOfSelectedItem
            let typed = amount.stringValue.trimmingCharacters(in: .whitespaces)
            let chosenKind = (kind.selectedItem?.representedObject as? String).flatMap(DocumentKind.init(rawValue:))
            let edited = DocumentInfo(
                kind: chosenKind,
                day: hasDate.state == .on ? DocumentInfo.dayKey(date.dateValue) : nil,
                correspondent: sender.stringValue,
                // A typo in the amount keeps the one there was.
                amount: typed.isEmpty ? nil : DocumentExtractor.typedAmount(typed, currency: code) ?? info.amount
            )
            Documents.set(edited, on: note, in: context)
        }
        if let window, window.isVisible, window.attachedSheet == nil {
            alert.beginSheetModal(for: window, completionHandler: finish)
        } else {
            finish(alert.runModal())
        }
    }

    /// Turns the date picker on and off with its box.
    @MainActor
    private final class DateToggle: NSObject {
        let picker: NSDatePicker

        init(picker: NSDatePicker) {
            self.picker = picker
        }

        @objc func toggled(_ sender: NSButton) {
            picker.isEnabled = sender.state == .on
        }
    }
}
