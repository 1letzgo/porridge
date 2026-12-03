import AppKit
import ObjectiveC

/// Test runs of the Mac app (`PORRIDGE_TEST_DATA=<folder>`, Debug only) keep apart from the owner's: their settings,
/// and everything the app would otherwise do to the Mac.
///
/// The Debug app is not sandboxed, so without this every run would read and write
/// `~/Library/Preferences/de.letzgo.porridge.plist`: recent searches, window frames, the default model, the MCP token.
/// With test data, `UserDefaults.standard` (and with it `@AppStorage` and AppKit's own autosaves) is a suite stored in the test folder (`<folder>/Preferences.plist`), new for every new folder. Launch arguments
/// (`-key value`) still win as before. Secrets stay in memory (`Keychain`), so no cloud model has a key and none is
/// asked. The app group's share inbox and the widgets' files are folders of the test folder too (`<folder>/Group`).
/// When the suite cannot be set up, the run ends at once instead of going on with the owner's settings.
///
/// A test run also leaves the Mac alone (`isActive`): no Dock icon and no menu bar of its own (an accessory app that
/// never activates itself, `activateUnlessTesting`), no item in the menu bar, no global shortcuts or dictation key,
/// no call detection, no MCP server, no window state saved or restored, no microphone, no permission asked, no
/// links or files taken from other apps; the models are left alone (`DataLocation.keepsOffModels`). Normal runs are
/// unchanged.
enum TestDefaults {
    #if DEBUG
    nonisolated(unsafe) private(set) static var suite: UserDefaults?
    #endif

    /// Whether this is a test run (its settings in the test folder).
    static var isActive: Bool {
        #if DEBUG
        suite != nil
        #else
        false
        #endif
    }

    /// Called first thing in `main`, before anything reads a default.
    static func install() {
        #if DEBUG
        guard suite == nil, ProcessInfo.processInfo.environment["PORRIDGE_TEST_DATA"] != nil else { return }
        guard let folder = DataLocation.testFolder,
              FileManager.default.isWritableFile(atPath: folder.path),
              let defaults = UserDefaults(suiteName: folder.appendingPathComponent("Preferences").path),
              let method = class_getClassMethod(UserDefaults.self, #selector(getter: UserDefaults.standard))
        else { refuse("the test folder or its settings cannot be set up") }
        // The share inbox, the bowls the share sheet offers and the widgets' files: never the real app group's.
        let group = folder.appendingPathComponent("Group", isDirectory: true)
        try? FileManager.default.createDirectory(at: group, withIntermediateDirectories: true)
        ShareInbox.rootOverride = group
        WidgetStore.rootOverride = group
        // A new test folder starts past the onboarding (a test of it passes `-onboardingDone NO`) and on the device's
        // own model: the stored default stays local unless a test chooses otherwise.
        if defaults.object(forKey: AppSettings.onboardingDoneKey) == nil {
            defaults.set(true, forKey: AppSettings.onboardingDoneKey)
        }
        if defaults.object(forKey: AppSettings.billingKey) == nil {
            defaults.set(SummaryBilling.local.rawValue, forKey: AppSettings.billingKey)
        }
        // The windows of the real app come back as they were: a test run neither restores nor saves any.
        defaults.set(true, forKey: "ApplePersistenceIgnoreState")
        defaults.set(false, forKey: "NSQuitAlwaysKeepsWindows")
        suite = defaults
        let block: @convention(block) (AnyObject) -> UserDefaults = { _ in defaults }
        method_setImplementation(method, imp_implementationWithBlock(block))
        guard UserDefaults.standard === defaults else { refuse("the test settings did not replace the standard ones") }
        #endif
    }

    /// Ends the run before it reads or writes anything of the owner's.
    private static func refuse(_ reason: String) -> Never {
        FileHandle.standardError.write(Data("Porridge: PORRIDGE_TEST_DATA is set, but \(reason). Quitting.\n".utf8))
        exit(78)
    }
}

extension NSApplication {
    /// `activate()`, except in a test run: that one never takes the focus from the owner's apps.
    @MainActor
    func activateUnlessTesting() {
        guard !TestDefaults.isActive else { return }
        activate()
    }
}
