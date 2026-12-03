import XCTest
@testable import Porridge

/// Translation, stage 5: texts with a number are one key with plural variants in the string catalogs. They only work
/// when the built app and its extensions hold the English variants too (`Localizable.stringsdict`).
@MainActor
final class PluralTextTests: XCTestCase {
    private let english = Locale(identifier: "en_US")

    func testTextsWithOneNumber() {
        XCTAssertEqual([0, 1, 2].map(SearchAsk.entriesText), ["0 entries", "1 entry", "2 entries"])
        XCTAssertEqual([0, 1, 2].map(Todos.countText), ["0 to-dos", "1 to-do", "2 to-dos"])
        XCTAssertEqual([0, 1, 2].map(Vocabulary.countText), ["None added", "1 term", "2 terms"])
        XCTAssertEqual([0, 1, 2].map(settingsTemplateCount), ["None added", "1 template", "2 templates"])
        XCTAssertEqual([1, 2, 60, 120, 1440, 2880].map { AppointmentAlert.title(-Double($0) * 60) },
                       ["1 minute before", "2 minutes before", "1 hour before", "2 hours before", "1 day before", "2 days before"])
        XCTAssertEqual([0, 1, 2].map { NoteTextStats(words: $0, characters: $0).summary(locale: english) },
                       ["0 words · 0 characters", "1 word · 1 character · <1 min read", "2 words · 2 characters · <1 min read"])
    }

    /// The number is not the first thing put in: the variants name the places ("%2$lld").
    func testTextsWithANameAndANumber() {
        func summary(created: Bool, made: Int) -> String {
            BowlChange(bowlID: UUID(), bowlName: "Garden", createdBowl: created, createdNoteIDs: (0..<made).map { _ in UUID() }, moved: []).summary
        }
        XCTAssertEqual([1, 2].map { summary(created: true, made: $0) }, ["Bowl “Garden” made with 1 entry", "Bowl “Garden” made with 2 entries"])
        XCTAssertEqual([1, 2].map { summary(created: false, made: $0) }, ["Into bowl “Garden” with 1 entry", "Into bowl “Garden” with 2 entries"])
    }

    /// Two numbers are two texts.
    func testTextsWithTwoNumbers() {
        let now = Date()
        func line(_ lists: Int, _ todos: Int) -> String? { TaskSyncStatus(lastSync: now, lists: lists, todos: todos).line(now: now) }
        XCTAssertEqual(line(1, 0), "Synced just now · 1 list · 0 to-dos")
        XCTAssertEqual(line(2, 1), "Synced just now · 2 lists · 1 to-do")
    }

    func testTheWidgetsHaveTheirOwnVariants() throws {
        let url = try XCTUnwrap(Bundle.main.builtInPlugInsURL).appendingPathComponent("PorridgeWidgets.appex")
        let widgets = try XCTUnwrap(Bundle(url: url))
        XCTAssertEqual([0, 1, 2].map { String(localized: "\($0) open to-dos", bundle: widgets) }, ["0 open to-dos", "1 open to-do", "2 open to-dos"])
    }

    /// Every variant has both English forms and puts in nothing its key does not.
    func testEveryVariantFitsItsKey() throws {
        let plugIns = try XCTUnwrap(Bundle.main.builtInPlugInsURL)
        for bundle in [Bundle.main, try XCTUnwrap(Bundle(url: plugIns.appendingPathComponent("PorridgeWidgets.appex")))] {
            let url = try XCTUnwrap(bundle.url(forResource: "Localizable", withExtension: "stringsdict", subdirectory: nil, localization: "en"))
            let texts = try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: [String: Any]])
            XCTAssertFalse(texts.isEmpty)
            for (key, entry) in texts {
                let value = try XCTUnwrap(entry["value"] as? [String: String], key)
                for form in ["one", "other"] {
                    XCTAssertEqual(Self.places(try XCTUnwrap(value[form], "\(key): \(form)")), Self.places(key), "\(key): \(form)")
                }
            }
        }
    }

    /// What a format puts in, by its place: ["1@", "2lld"].
    private static func places(_ format: String) -> [String] {
        var next = 0
        return format.matches(of: /%(?:(\d)\$)?(lld|@)/).map { match in
            next += 1
            return (match.1.map(String.init) ?? "\(next)") + match.2
        }.sorted()
    }
}
