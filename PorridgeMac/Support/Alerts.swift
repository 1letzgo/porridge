import AppKit

/// Alerts as sheets on a window: a question, or a question with a text field. Every alert of the app is a
/// warning (`.warning`), notices included. Destructive buttons are red and
/// never the default; "Cancel" answers Escape.
@MainActor
enum Alerts {
    static func confirm(
        _ title: String, message: String, action: String, isDestructive: Bool = true,
        in window: NSWindow?, then: @escaping () -> Void
    ) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        let button = alert.addButton(withTitle: action)
        button.hasDestructiveAction = isDestructive
        let cancel = alert.addButton(withTitle: String(localized: "Cancel"))
        cancel.keyEquivalent = "\u{1b}"
        if isDestructive {
            // Return does not delete.
            button.keyEquivalent = ""
        }
        run(alert, in: window) { response in
            if response == .alertFirstButtonReturn { then() }
        }
    }

    static func ask(
        _ title: String, message: String = "", placeholder: String = "", value: String = "", action: String,
        validate: ((String) -> Bool)? = nil, in window: NSWindow?, then: @escaping (String) -> Void
    ) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        let field = NSTextField(string: value)
        field.placeholderString = placeholder
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        alert.accessoryView = field
        let ok = alert.addButton(withTitle: action)
        let cancel = alert.addButton(withTitle: String(localized: "Cancel"))
        cancel.keyEquivalent = "\u{1b}"
        let validator = FieldValidator(field: field, button: ok, validate: validate ?? { !$0.trimmingCharacters(in: .whitespaces).isEmpty })
        alert.window.initialFirstResponder = field
        run(alert, in: window) { response in
            _ = validator
            if response == .alertFirstButtonReturn { then(field.stringValue) }
        }
    }

    /// A question with two answers and Cancel: `primary` is the default button, `destructive` (red, never the
    /// default) the other. `then` hears true for `destructive`, false for `primary`; Cancel calls `cancelled`.
    static func choose(
        _ title: String, message: String, primary: String, destructive: String, cancel cancelTitle: String = String(localized: "Cancel"),
        in window: NSWindow?, cancelled: @escaping () -> Void = {}, then: @escaping (_ destructive: Bool) -> Void
    ) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: primary)
        let danger = alert.addButton(withTitle: destructive)
        danger.hasDestructiveAction = true
        danger.keyEquivalent = ""
        let cancel = alert.addButton(withTitle: cancelTitle)
        cancel.keyEquivalent = "\u{1b}"
        run(alert, in: window) { response in
            switch response {
            case .alertFirstButtonReturn: then(false)
            case .alertSecondButtonReturn: then(true)
            default: cancelled()
            }
        }
    }

    /// `confirm` that also hears Cancel.
    static func confirm(
        _ title: String, message: String, action: String, isDestructive: Bool, in window: NSWindow?,
        cancelled: @escaping () -> Void, then: @escaping () -> Void
    ) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        let button = alert.addButton(withTitle: action)
        button.hasDestructiveAction = isDestructive
        let cancel = alert.addButton(withTitle: String(localized: "Cancel"))
        cancel.keyEquivalent = "\u{1b}"
        if isDestructive { button.keyEquivalent = "" }
        run(alert, in: window) { response in
            if response == .alertFirstButtonReturn { then() } else { cancelled() }
        }
    }

    static func inform(_ title: String, message: String, in window: NSWindow?) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: String(localized: "OK"))
        run(alert, in: window) { _ in }
    }

    private static func run(_ alert: NSAlert, in window: NSWindow?, then: @escaping (NSApplication.ModalResponse) -> Void) {
        if let window, window.isVisible, window.attachedSheet == nil {
            alert.beginSheetModal(for: window, completionHandler: then)
        } else {
            then(alert.runModal())
        }
    }
}

/// Keeps the action button of an alert dimmed while the text does not fit.
private final class FieldValidator: NSObject, NSTextFieldDelegate {
    let field: NSTextField
    let button: NSButton
    let validate: (String) -> Bool

    init(field: NSTextField, button: NSButton, validate: @escaping (String) -> Bool) {
        self.field = field
        self.button = button
        self.validate = validate
        super.init()
        field.delegate = self
        button.isEnabled = validate(field.stringValue)
    }

    func controlTextDidChange(_ obj: Notification) {
        button.isEnabled = validate(field.stringValue)
    }
}

extension Alerts {
    /// The question about the recordings from before (`RecordingCleanup`), at launch and from Settings: Keep Audio on
    /// This Device is the default, Delete Recordings red, Not Now answers Escape.
    static func askRecordingCleanup(count: Int, in window: NSWindow?) {
        choose(
            RecordingCleanup.title, message: RecordingCleanup.message(count: count), primary: RecordingCleanup.keepAction,
            destructive: RecordingCleanup.deleteAction, cancel: RecordingCleanup.laterAction, in: window,
            cancelled: { RecordingCleanup.answer(.notNow) }
        ) { delete in
            RecordingCleanup.answer(delete ? .delete : .keepAudio)
        }
    }
}
