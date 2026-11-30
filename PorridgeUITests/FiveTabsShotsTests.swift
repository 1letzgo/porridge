import XCTest

/// Pictures of the owner revision of 2026-11-27 to look at: the five tabs (Today · Inbox · Bowls · To-dos · Search)
/// with "+" right of them and a three-digit badge on the Inbox, each tab chosen once; Search's bar with Chat and the
/// gear; the chat page pushed onto Search's stack with its back pill, at its start and with an asked question. They go
/// to /tmp/porridge-tabs5-shots (or `SHOTS_DIR`, `TEST_RUNNER_SHOTS_DIR` for xcodebuild) when that folder exists;
/// dark mode and the text size are switched from outside (`xcrun simctl ui …`) and named by `SHOTS_SUFFIX`.
final class FiveTabsShotsTests: XCTestCase {
    private lazy var folder = shotsFolder(default: "/tmp/porridge-tabs5-shots")
    private let suffix = ProcessInfo.processInfo.environment["SHOTS_SUFFIX"] ?? ""

    override func setUp() {
        continueAfterFailure = true
    }

    private func shoot(_ name: String, _ app: XCUIApplication) {
        sleep(1)
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        let width = Int(app.windows.firstMatch.frame.width)
        try? XCUIScreen.main.screenshot().pngRepresentation
            .write(to: folder.appendingPathComponent("ios-\(width)-\(name)\(suffix).png"))
    }

    func testFiveTabsAndTheChatPage() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-onboardingDone", "YES", "-whatsNewSeen", "YES", "-syncMode", "off", "-recordsNewNotes", "NO",
                                "-emptyStore", "YES", "-seedInboxCount", "120", "-seedEntryKinds", "YES",
                                "-seedTodos", "Garden", "-chatStub", "YES"]
        app.launch()
        XCTAssertTrue(app.addButton.waitForExistence(timeout: 30))
        for tab in ["Today", "Bowls", "To-dos", "Inbox", "Search"] {
            app.openTab(tab)
            XCTAssertTrue(app.tab(tab).isSelected, "\(tab) is not chosen")
            shoot("tabs-\(tab.lowercased())", app)
        }
        // Search: the gear in its bar, Chat the round button right of the tab bar.
        XCTAssertTrue(app.buttons["PlaceOpenChat"].waitForExistence(timeout: 5), "Search has no Chat button")
        XCTAssertTrue(app.buttons["PlaceSettings"].exists, "Search has no gear")
        // The chat page, pushed: its start, then a question asked from the search.
        app.buttons["PlaceOpenChat"].tap()
        XCTAssertTrue(app.chatPageShown())
        if app.buttons["ChatNewChat"].exists { app.buttons["ChatNewChat"].tap() }
        shoot("chat-start", app)
        app.buttons["Back"].firstMatch.tap()
        app.search(for: "worktop colour")
        let ask = app.buttons["SearchAsk"]
        XCTAssertTrue(ask.waitForExistence(timeout: 10))
        shoot("search-typed", app)
        ask.tap()
        XCTAssertTrue(app.chatPageShown())
        _ = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'From your notes'")).firstMatch.waitForExistence(timeout: 60)
        shoot("chat-asked", app)
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(app.textFields["SearchField"].waitForExistence(timeout: 5), "back from the chat is not Search")
        shoot("search-back", app)
    }
}
