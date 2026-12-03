import AppKit

/// The Settings window: a toolbar of tabs (General, Calendars & To-dos, Recording, AI, Keyboard, MCP Server), the areas of
/// `SettingsView`. The window takes the height of the tab that shows.
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    static let shared = SettingsWindowController()

    private let tabs = SettingsTabController()

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 558, height: 400),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered, defer: true
        )
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("")
        super.init(window: window)
        window.contentViewController = tabs
        window.delegate = self
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Opens the window on a tab: "general", "calendars" (also "todos"), "recording", "ai", "keyboard" (also
    /// "dictation", "shortcuts"), "mcp" (nil: General when the window was closed, the tab that shows when it is open).
    func show(tab: String?) {
        startOnGeneralIfClosed()
        // The former Dictation and Shortcuts tabs are the Keyboard tab now; Calendars and To-dos are one tab again
        // (owner, 2026-12-03), so the To-dos tab of 2026-12-02 is the Calendars & To-dos tab.
        let tab = tab == "dictation" || tab == "shortcuts" ? "keyboard" : tab == "todos" ? "calendars" : tab
        if let tab, let index = tabs.tabViewItems.firstIndex(where: { ($0.identifier as? String) == tab }) {
            tabs.selectedTabViewItemIndex = index
        }
        super.showWindow(nil)
        tabs.fitWindow(animated: false)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activateUnlessTesting()
        tabs.fitWindow(animated: false)
    }

    override func showWindow(_ sender: Any?) {
        startOnGeneralIfClosed()
        super.showWindow(sender)
        tabs.fitWindow(animated: false)
    }

    /// Settings always open on General (owner decision of 2026-11-27); an open (or minimized) window keeps its tab.
    private func startOnGeneralIfClosed() {
        guard let window, !window.isVisible, !window.isMiniaturized else { return }
        tabs.selectedTabViewItemIndex = 0
    }

    func windowWillClose(_ notification: Notification) {
        // A shortcut being recorded ends with the window.
        tabs.tabViewItems.forEach { ($0.viewController as? KeyboardSettingsPane)?.stopRecording() }
    }
}

/// The tabs; resizes the window to the fitting height of the selected one, keeping its top edge.
final class SettingsTabController: NSTabViewController {
    init() {
        super.init(nibName: nil, bundle: nil)
        tabStyle = .toolbar
        transitionOptions = [.crossfade, .allowUserInteraction]
        add(GeneralSettingsPane(), id: "general", label: String(localized: "General"), symbol: "gearshape")
        add(CalendarsTodosSettingsPane(), id: "calendars", label: String(localized: "Calendars & To-dos"), symbol: "calendar")
        add(RecordingSettingsPane(), id: "recording", label: String(localized: "Recording"), symbol: "waveform")
        add(AISettingsPane(), id: "ai", label: String(localized: "AI"), symbol: "sparkles")
        add(KeyboardSettingsPane(), id: "keyboard", label: String(localized: "Keyboard"), symbol: "keyboard")
        add(MCPSettingsPane(), id: "mcp", label: String(localized: "MCP Server"), symbol: "point.3.connected.trianglepath.dotted")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func add(_ controller: NSViewController, id: String, label: String, symbol: String) {
        let item = NSTabViewItem(viewController: controller)
        item.identifier = id
        item.label = label
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        addTabViewItem(item)
    }

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        fitWindow(animated: true)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        fitWindow(animated: false)
    }

    func fitWindow(animated: Bool) {
        guard let window = view.window, selectedTabViewItemIndex >= 0,
              let controller = tabViewItems[selectedTabViewItemIndex].viewController else { return }
        let content = controller.view
        content.layoutSubtreeIfNeeded()
        let size = (controller as? SettingsPane)?.fittingContentSize ?? content.fittingSize
        guard size.height > 0 else { return }
        // The tab controller sizes the window to this itself when a tab is chosen.
        controller.preferredContentSize = size
        let target = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        guard abs(target.height - window.frame.height) > 0.5 || abs(target.width - window.frame.width) > 0.5 else { return }
        var frame = window.frame
        frame.origin.y += frame.height - target.height
        frame.size = target.size
        window.setFrame(frame, display: true, animate: animated && window.isVisible)
    }
}
