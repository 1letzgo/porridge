import AppKit
import SwiftUI

extension MainWindowController {
    /// ⌘K: Search or Ask, the toolbar's field with its results (else the floating panel).
    @objc func showCommandBar(_ sender: Any?) {
        focusSearch(sender)
    }

    /// View › Triage Inbox and the Inbox's "Triage": the Inbox with the keyboard (J/K, F, L, D, ⌫).
    @objc func triageInbox(_ sender: Any?) {
        state.page = .inbox
        split.content.notes.toggleTriage()
    }
}

/// Keeps the hint of the day up to date on the Mac: when the entries change and when the app comes forward.
@MainActor
enum DailyHintFeed {
    private static var token: UUID?

    static func start() {
        let library = Library.shared
        token = library.observe { DailyHints.shared.refresh(notes: library.notes) }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { DailyHints.shared.refresh(notes: Library.shared.notes) }
        }
        DailyHints.shared.refresh(notes: library.notes)
    }

    /// The hint was clicked: what it is about opens in the window.
    static func open(_ hint: DailyHint, in controller: MainWindowController?) {
        DailyHints.shared.open()
        guard let controller else { return }
        switch hint.kind {
        case .meetingTodos:
            if let id = hint.noteID, let note = Library.shared.note(id) { controller.state.reveal(note) }
        case .overdue:
            // The late to-dos are on Today (there is no page of every to-do since 2026-12-02).
            controller.state.returnToToday()
        case .inbox:
            controller.state.page = .inbox
        }
    }
}
