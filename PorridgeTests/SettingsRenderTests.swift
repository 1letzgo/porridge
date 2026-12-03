import SwiftData
import SwiftUI
import XCTest
@testable import Porridge

/// The area Settings › Calendars & To-dos and the accounts' pages are drawn and laid out several times without hanging (a view that
/// changes what it reads while it is drawn would loop here and time out).
@MainActor
final class SettingsRenderTests: XCTestCase {
    private func render<V: View>(_ view: V, context: ModelContext) {
        let host = UIHostingController(rootView: NavigationStack { ScrollView { VStack { view } } }.modelContainer(context.container))
        host.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let window = UIWindow(frame: host.view.frame)
        window.rootViewController = host
        window.makeKeyAndVisible()
        let started = Date()
        for _ in 0..<20 {
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 10, "drawing took far too long: a loop")
        window.isHidden = true
    }

    func testTheAreasAndTheAccountPagesDraw() throws {
        let context = try TestStore.context()
        context.insert(NoteFolder(name: "Work"))
        try context.save()
        render(CalendarsTodosCards(), context: context)
        render(CalendarListView(), context: context)
        render(CalendarListView(account: "missing-account"), context: context)
        render(TodoAccountView(), context: context)
        render(TodoAccountView(account: "missing-account"), context: context)
    }
}
