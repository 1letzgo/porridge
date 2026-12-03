import AppKit

/// MCP Server: lets Claude Desktop, Claude Code and other MCP clients on this Mac search and read the notes
/// (`MCPService`). Off by default; each change a client may make is allowed on its own. Sections: Server, Allowed
/// Changes, Clients (the configuration for each, copied from here).
final class MCPSettingsPane: SettingsPane {
    private lazy var enabled = SettingsCheckbox(String(localized: "Enable MCP Server")) { [weak self] on in
        MCPService.shared.setEnabled(on)
        self?.render()
    }
    private let status = NSTextField.label(color: .secondaryLabelColor)
    private lazy var allowCreate = SettingsCheckbox(String(localized: "Create Notes")) {
        UserDefaults.standard.set($0, forKey: MCPSettings.allowCreateKey)
    }
    private lazy var allowMove = SettingsCheckbox(String(localized: "Move Entries to Bowls")) {
        UserDefaults.standard.set($0, forKey: MCPSettings.allowMoveKey)
    }
    private let desktopSnippet = MCPSettingsPane.snippetLabel()
    private let codeSnippet = MCPSettingsPane.snippetLabel()
    private let httpSnippet = MCPSettingsPane.snippetLabel()

    override func build() {
        form.section(String(localized: "Server"))
        form.row("", enabled)
        form.row(String(localized: "Status"), status)
        form.note(String(localized: "What a client reads goes to its AI model."))

        form.section(String(localized: "Allowed Changes"))
        form.row("", allowCreate)
        form.row("", allowMove)

        form.section(String(localized: "Clients"))
        form.row("Claude Desktop", NSButton.push(String(localized: "Copy Configuration")) { MCPService.copy(MCPService.desktopConfig) })
        form.row("", desktopSnippet)
        form.row("Claude Code", NSButton.push(String(localized: "Copy Command")) { MCPService.copy(MCPService.claudeCodeCommand) })
        form.row("", codeSnippet)
        form.row(String(localized: "Other Clients"), NSStackView.horizontal([
            NSButton.push(String(localized: "Copy URL and Token")) { MCPService.copy(MCPService.httpCommand(token: MCPService.token)) },
            NSButton.push(String(localized: "New Token")) { [weak self] in self?.resetToken() },
        ], spacing: Space.s))
        form.row("", httpSnippet)
    }

    override func render() {
        let on = MCPSettings.isEnabled
        enabled.isOn = on
        allowCreate.isOn = UserDefaults.standard.bool(forKey: MCPSettings.allowCreateKey)
        allowMove.isOn = UserDefaults.standard.bool(forKey: MCPSettings.allowMoveKey)
        switch on ? MCPService.shared.state : .stopped {
        case .stopped:
            status.stringValue = on ? String(localized: "Starting…") : String(localized: "Off")
            status.textColor = .secondaryLabelColor
        case .starting:
            status.stringValue = String(localized: "Starting…")
            status.textColor = .secondaryLabelColor
        case .ready(let port):
            status.stringValue = String(localized: "Running on 127.0.0.1:\(String(port))")
            status.textColor = .secondaryLabelColor
        case .failed(let message):
            status.stringValue = String(localized: "Not running: \(message)")
            status.textColor = .brandDangerText
        }
        status.toolTip = status.stringValue
        desktopSnippet.stringValue = MCPService.desktopConfig
        codeSnippet.stringValue = MCPService.claudeCodeCommand
        httpSnippet.stringValue = "\(MCPService.endpoint)\nAuthorization: Bearer ••••••••"
        [allowCreate, allowMove].forEach { $0.isEnabled = on }
    }

    private func resetToken() {
        Alerts.confirm(
            String(localized: "Make a New Token?"),
            message: String(localized: "Clients set up with the URL and token stop working until they get the new one. Claude Desktop and Claude Code set up with the command above keep working."),
            action: String(localized: "New Token"), isDestructive: false, in: view.window
        ) { [weak self] in
            MCPService.resetToken()
            self?.render()
        }
    }

    private static func snippetLabel() -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: "")
        label.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize - 1, weight: .regular)
        label.textColor = .secondaryLabelColor
        label.isSelectable = true
        label.preferredMaxLayoutWidth = SettingsMetrics.controlWidth
        return label
    }
}
