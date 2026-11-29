import AppKit

/// A small label by the pointer while something is dragged over a day (woday stage 5): "Due Thu 3 Dec" where a to-do
/// would land, "Only to-dos get a day" where a note or a link is refused (E1: never "Later"). It goes by itself a
/// moment after the pointer stops being over a day, and at once on a drop.
@MainActor
enum DayDropHint {
    private static var panel: NSPanel?
    private static let label = NSTextField(labelWithString: "")
    private static var hideTimer: Timer?
    /// What was shown last (the debug driver logs it).
    private(set) static var lastShown: String?

    /// Shows `text` by `point` (window coordinates of `window`); `refused` draws it as a quiet card, else navy.
    static func show(_ text: String, refused: Bool, at point: NSPoint, in window: NSWindow?) {
        lastShown = text
        guard let window else { return }
        let panel = panel ?? make()
        label.stringValue = text
        label.textColor = refused ? .labelColor : .white
        panel.contentView?.layer?.backgroundColor = (refused ? NSColor.windowBackgroundColor : NSColor.brandNavy).cgColor
        let size = label.fittingSize
        let frame = NSRect(origin: .zero, size: NSSize(width: size.width + 18, height: size.height + 10))
        let screen = window.convertPoint(toScreen: point)
        panel.setFrame(frame.offsetBy(dx: screen.x + 14, dy: screen.y - frame.height - 14), display: true)
        if panel.parent == nil { window.addChildWindow(panel, ordered: .above) }
        panel.orderFront(nil)
        hideTimer?.invalidate()
        let timer = Timer(timeInterval: 1.2, repeats: false) { _ in MainActor.assumeIsolated { hide() } }
        RunLoop.main.add(timer, forMode: .common)
        hideTimer = timer
    }

    static func hide() {
        hideTimer?.invalidate()
        hideTimer = nil
        guard let panel else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    private static func make() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.level = .floating
        let content = NSView()
        content.wantsLayer = true
        content.layer?.cornerRadius = 7
        content.layer?.cornerCurve = .continuous
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .bold)
        label.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: content.centerYAnchor),
        ])
        panel.contentView = content
        content.setAccessibilityElement(false)
        self.panel = panel
        return panel
    }

    /// Works out a drag of notes over a day: what the drop would do, the hint by the pointer, and the operation.
    static func evaluate(_ pasteboard: NSPasteboard, on target: DayDrop.Target?, at point: NSPoint, in window: NSWindow?) -> NSDragOperation {
        guard let target, let ids = NotePasteboard.noteIDs(from: pasteboard) else {
            hide()
            return []
        }
        let notes = ids.compactMap { Library.shared.note($0) }
        let plan = DayDrop.plan(notes, on: target)
        if plan.accepts {
            show(DayDrop.label(target, count: plan.todos.count), refused: false, at: point, in: window)
            return .move
        }
        if let hint = plan.hint {
            show(hint, refused: true, at: point, in: window)
        } else {
            hide()
        }
        return []
    }

    /// The drop itself: the to-dos get the day, with the one undo toast.
    @discardableResult
    static func perform(_ pasteboard: NSPasteboard, on target: DayDrop.Target?) -> Bool {
        hide()
        guard let target, let ids = NotePasteboard.noteIDs(from: pasteboard) else { return false }
        let library = Library.shared
        let done = DayDrop.perform(ids.compactMap { library.note($0) }, on: target, in: library.context)
        if done { library.save() }
        return done
    }
}
