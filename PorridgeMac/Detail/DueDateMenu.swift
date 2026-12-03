import AppKit

/// The due day of to-dos: Today, Tomorrow, This Weekend, Next Week, Pick Date, Remind Me (one to-do), Repeat, Clear
/// Due Date. The same menu in Details and in the context menu of a row. The days and their rules are the shared ones
/// of `Todos`, the reminders those of `TodoReminders`.
@MainActor
enum DueDateMenu {
    /// The menu for some to-dos. `anchor` is where Pick Date opens its calendar (a popover); without it a sheet
    /// on `window` holds the calendar.
    static func make(for notes: [Note], window: NSWindow?, anchor: NSView? = nil, includesRepeat: Bool = true) -> NSMenu {
        let menu = NSMenu(title: String(localized: "Due Date"))
        let todos = notes.filter(\.isTodo)
        for choice in Todos.DueChoice.allCases {
            let item = menu.add(choice.title, symbol: choice.systemImage) { TodoBridge.setDue(Todos.dueKey(for: choice), todos) }
            // Ticked when every to-do is due on that day.
            let key = Todos.dueKey(for: choice)
            item.state = !todos.isEmpty && todos.allSatisfy { $0.todoDue == key } ? .on : .off
        }
        menu.add(String(localized: "Pick Date"), symbol: "calendar") { DueDatePicker.present(for: todos, anchor: anchor, window: window) }
        // One to-do: its reminder (several at once get none).
        if todos.count == 1, let todo = todos.first { menu.addItem(reminderItem(for: todo, window: window, anchor: anchor)) }
        if includesRepeat { menu.addItem(repeatItem(for: todos, window: window)) }
        if todos.contains(where: { $0.todoDue != nil }) {
            menu.addItem(.separator())
            menu.add(String(localized: "Clear Due Date"), symbol: "calendar.badge.minus", isDestructive: true) { TodoBridge.setDue(nil, todos) }
        }
        return menu
    }

    /// Remind Me ▸ the usual times still ahead on the reminder's day (9:00 AM … 8:00 PM), Custom, No Reminder: a
    /// notification at that time on the due day (`TodoReminderScheduler`).
    static func reminderItem(for note: Note, window: NSWindow?, anchor: NSView? = nil) -> NSMenuItem {
        let context = Library.shared.context
        let current = note.todoReminder
        let submenu = NSMenu(title: String(localized: "Remind Me"))
        for reminder in TodoReminders.presets(for: note) {
            let item = submenu.add(reminder.timeText()) { Todos.setReminder(reminder, note, in: context) }
            item.state = reminder == current ? .on : .off
        }
        if !submenu.items.isEmpty { submenu.addItem(.separator()) }
        submenu.add(String(localized: "Custom"), symbol: "clock") { ReminderPicker.present(for: note, anchor: anchor, window: window) }
        if current != nil {
            submenu.add(String(localized: "No Reminder"), symbol: "bell.slash", isDestructive: true) { Todos.setReminder(nil, note, in: context) }
        }
        if TodoReminderScheduler.shared.permission == .denied {
            submenu.addItem(.separator())
            let off = submenu.add(String(localized: "Notifications Are Off"), symbol: "bell.slash") { ReminderPicker.openNotificationSettings() }
            off.toolTip = String(localized: "Allow notifications for Porridge in System Settings to be reminded.")
        }
        let title = TodoReminders.label(note).map { String(localized: "Remind Me: \($0)") } ?? String(localized: "Remind Me")
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "bell", accessibilityDescription: nil)
        item.submenu = submenu
        return item
    }

    /// Priority ▸ High, Medium, Low, None (the current one ticked when all have it): for one to-do as it is, for
    /// several with the undo toast and ⌘Z (`Undoable.priority`).
    static func priorityItem(for todos: [Note]) -> NSMenuItem {
        let context = Library.shared.context
        let current = Set(todos.map(\.todoPriority))
        let submenu = NSMenu(title: String(localized: "Priority"))
        for priority in TodoPriority.ordered {
            let item = submenu.add(priority.title, symbol: priority.systemImage) { Undoable.priority(priority, todos, in: context) }
            item.state = current == [priority] ? .on : .off
        }
        submenu.addItem(.separator())
        let none = submenu.add(String(localized: "None")) { Undoable.priority(nil, todos, in: context) }
        none.state = !todos.isEmpty && current == [nil] ? .on : .off
        let only = current.count == 1 ? current.first.flatMap { $0 } : nil
        let title = only.map { String(localized: "Priority: \($0.title)") } ?? String(localized: "Priority")
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "exclamationmark", accessibilityDescription: nil)
        item.submenu = submenu
        return item
    }

    /// Repeat ▸ Never, Daily, Weekly, Monthly, Yearly, Every N Days: a repeating to-do moves to its next due day
    /// when it is done (`Todos.rollOver`), its reminder with it.
    static func repeatItem(for todos: [Note], window: NSWindow?) -> NSMenuItem {
        let context = Library.shared.context
        let rules = todos.map(\.todoRepeat)
        let submenu = NSMenu(title: String(localized: "Repeat"))
        let never = submenu.add(String(localized: "Never")) { todos.forEach { Todos.setRepeat(nil, $0, in: context) } }
        never.state = !todos.isEmpty && rules.allSatisfy { $0 == nil } ? .on : .off
        for rule in TodoRepeat.presets {
            let item = submenu.add(rule.title) { todos.forEach { Todos.setRepeat(rule, $0, in: context) } }
            item.state = !todos.isEmpty && rules.allSatisfy { rule.sameRule(as: $0) } ? .on : .off
        }
        submenu.addItem(.separator())
        let custom = rules.first.flatMap { $0 }.flatMap { current in TodoRepeat.presets.contains { $0.sameRule(as: current) } ? nil : current }
        let customItem = submenu.add(custom.map { "\($0.title)" } ?? String(localized: "Every N Days")) {
            let days = custom.map { $0.interval * ($0.unit == .week ? 7 : 1) } ?? 2
            Alerts.ask(
                String(localized: "Repeat Every N Days"), message: String(localized: "The to-do comes back this many days after its due day once it is done."),
                placeholder: String(localized: "Days"), value: String(days), action: String(localized: "Repeat"),
                validate: { Int($0.trimmingCharacters(in: .whitespaces)).map { (1...999).contains($0) } ?? false }, in: window
            ) { text in
                guard let n = Int(text.trimmingCharacters(in: .whitespaces)) else { return }
                todos.forEach { Todos.setRepeat(.everyDays(n), $0, in: context) }
            }
        }
        customItem.state = custom != nil ? .on : .off
        let item = NSMenuItem(title: String(localized: "Repeat"), action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "repeat", accessibilityDescription: nil)
        item.submenu = submenu
        item.isEnabled = !todos.isEmpty
        return item
    }
}

/// The system's calendar to pick a due day: in a popover beside the chip, or a sheet when there is nothing to
/// point at (menu bar, context menu).
@MainActor
enum DueDatePicker {
    private static var popover: NSPopover?

    /// `onDay`: takes the day picked instead of setting it (Today's card moves its to-dos with its own toast).
    static func present(for notes: [Note], anchor: NSView?, window: NSWindow?, onDay: ((String) -> Void)? = nil) {
        guard !notes.isEmpty else { return }
        let controller = DueDatePickerController(notes: notes)
        controller.onDay = onDay
        if let anchor, anchor.window != nil {
            let popover = NSPopover()
            popover.behavior = .transient
            popover.contentViewController = controller
            controller.close = { popover.close() }
            popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
            self.popover = popover
        } else if let content = window?.contentViewController {
            controller.close = { [weak controller] in controller?.dismiss(nil) }
            content.presentAsSheet(controller)
        }
    }
}

final class DueDatePickerController: NSViewController {
    private let notes: [Note]
    private let picker = NSDatePicker()
    var close: () -> Void = {}
    /// Takes the day picked instead of setting it here.
    var onDay: ((String) -> Void)?

    init(notes: [Note]) {
        self.notes = notes
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Due Date")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        picker.datePickerStyle = .clockAndCalendar
        picker.datePickerElements = .yearMonthDay
        picker.datePickerMode = .single
        picker.isBezeled = false
        picker.drawsBackground = false
        picker.dateValue = notes.first?.todoDue.flatMap { Todos.dueDate($0) } ?? Date()
        picker.setAccessibilityLabel(String(localized: "Due Date"))
        let title = NSTextField.label(String(localized: "Due Date"), font: .systemFont(ofSize: NSFont.systemFontSize + 1, weight: .bold))
        let cancel = ActionButton(title: String(localized: "Cancel")) { [weak self] in self?.close() }
        cancel.keyEquivalent = "\u{1b}"
        let done = ActionButton(title: String(localized: "Done")) { [weak self] in self?.commit() }
        done.keyEquivalent = "\r"
        let buttons = NSStackView.horizontal([cancel, NSView(), done], spacing: Space.s)
        let stack = NSStackView.vertical([title, picker, buttons], spacing: Space.m, alignment: .leading)
        let root = NSView()
        root.addSubview(stack)
        stack.pinEdges(to: root, insets: NSEdgeInsets(top: Space.macCardPadding, left: Space.macCardPadding, bottom: Space.macCardPadding, right: Space.macCardPadding))
        buttons.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        view = root
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(picker)
    }

    private func commit() {
        let key = Todos.dueKey(picker.dateValue)
        if let onDay { onDay(key) } else { TodoBridge.setDue(key, notes) }
        close()
    }
}

/// The reminder's day and time (Remind Me ▸ Custom): in a popover beside the chip, or a sheet.
@MainActor
enum ReminderPicker {
    private static var popover: NSPopover?

    static func present(for note: Note, anchor: NSView?, window: NSWindow?) {
        let controller = ReminderPickerController(note: note)
        if let anchor, anchor.window != nil {
            let popover = NSPopover()
            popover.behavior = .transient
            popover.contentViewController = controller
            controller.close = { popover.close() }
            popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
            self.popover = popover
        } else if let content = (window ?? MainWindowController.frontIfAny?.window)?.contentViewController {
            controller.close = { [weak controller] in controller?.dismiss(nil) }
            content.presentAsSheet(controller)
        }
    }

    /// System Settings › Notifications › Porridge.
    static func openNotificationSettings() {
        let id = Bundle.main.bundleIdentifier ?? "de.letzgo.porridge"
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") {
            NSWorkspace.shared.open(url)
        }
    }
}

final class ReminderPickerController: NSViewController {
    private let note: Note
    private let picker = NSDatePicker()
    var close: () -> Void = {}

    init(note: Note) {
        self.note = note
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Remind Me")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        picker.datePickerStyle = .textFieldAndStepper
        picker.datePickerElements = [.yearMonthDay, .hourMinute]
        picker.datePickerMode = .single
        picker.minDate = Date()
        picker.dateValue = TodoReminders.suggestedDate(for: note)
        picker.setAccessibilityLabel(String(localized: "Remind Me"))
        let title = NSTextField.label(String(localized: "Remind Me"), font: .systemFont(ofSize: NSFont.systemFontSize + 1, weight: .bold))
        let hint = NSTextField.label(String(localized: "The to-do becomes due on this day."), font: .systemFont(ofSize: NSFont.smallSystemFontSize), color: .secondaryLabelColor)
        var rows: [NSView] = [title, picker, hint]
        if TodoReminderScheduler.shared.permission == .denied {
            let off = NSTextField.label(String(localized: "Notifications are off."), font: .systemFont(ofSize: NSFont.smallSystemFontSize), color: .secondaryLabelColor)
            let open = ActionButton(title: String(localized: "Open System Settings")) { ReminderPicker.openNotificationSettings() }
            open.controlSize = .small
            rows.append(NSStackView.horizontal([off, open], spacing: 6))
        } else if !TodoReminders.isEnabled {
            rows.append(NSTextField.label(String(localized: "To-do Reminders are off in Settings."), font: .systemFont(ofSize: NSFont.smallSystemFontSize), color: .secondaryLabelColor))
        }
        let cancel = ActionButton(title: String(localized: "Cancel")) { [weak self] in self?.close() }
        cancel.keyEquivalent = "\u{1b}"
        let done = ActionButton(title: String(localized: "Done")) { [weak self] in self?.commit() }
        done.keyEquivalent = "\r"
        var buttons: [NSView] = [cancel, NSView(), done]
        if note.todoReminder != nil {
            let none = ActionButton(title: String(localized: "No Reminder")) { [weak self] in self?.remove() }
            buttons.insert(none, at: 1)
        }
        let buttonRow = NSStackView.horizontal(buttons, spacing: Space.s)
        rows.append(buttonRow)
        let stack = NSStackView.vertical(rows, spacing: 10, alignment: .leading)
        let root = NSView()
        root.addSubview(stack)
        stack.pinEdges(to: root, insets: NSEdgeInsets(top: Space.macCardPadding, left: Space.macCardPadding, bottom: Space.macCardPadding, right: Space.macCardPadding))
        buttonRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        stack.widthAnchor.constraint(greaterThanOrEqualToConstant: 260).isActive = true
        view = root
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(picker)
    }

    private func commit() {
        Todos.setReminder(TodoReminder(date: picker.dateValue), note, in: Library.shared.context)
        close()
    }

    private func remove() {
        Todos.setReminder(nil, note, in: Library.shared.context)
        close()
    }
}
