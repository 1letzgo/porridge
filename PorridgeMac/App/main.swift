import AppKit

// `Porridge --mcp`: started by an MCP client (Claude Desktop, Claude Code) as its stdio server. No window, no Dock
// icon: the messages are passed on to the running app (`MCPBridge`), and the process ends with stdin.
if CommandLine.arguments.dropFirst().contains(MCPBridge.argument) {
    MCPBridge.run()
}

// Test runs (`PORRIDGE_TEST_DATA`) keep their settings in the test folder, before anything reads one.
TestDefaults.install()

// The app starts here: an AppKit application with its delegate (no SwiftUI scene).
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    // A test run has no Dock icon and never takes the menu bar (`TestDefaults`).
    app.setActivationPolicy(TestDefaults.isActive ? .accessory : .regular)
    withExtendedLifetime(delegate) {
        app.run()
    }
}
