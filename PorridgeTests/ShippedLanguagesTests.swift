import XCTest
@testable import Porridge

/// Translation, stages 6 and 7: every language that ships (`XCSTRINGS_LANGUAGES_TO_COMPILE`) is complete in the built app and its
/// extensions. The catalogs themselves, the Mac's too, are checked by `scripts/translations.py check`.
final class ShippedLanguagesTests: XCTestCase {
    private static let catalogs = [
        ("Porridge", "Porridge/Localization/Localizable.xcstrings"),
        ("PorridgeWidgets", "PorridgeWidgets/Localizable.xcstrings"),
        ("PorridgeShare", "PorridgeShare/Localizable.xcstrings"),
    ]

    /// The app's languages, as in `XCSTRINGS_LANGUAGES_TO_COMPILE` (project.yml).
    private static let languages: Set<String> = ["en", "de", "fr", "es", "it", "nl", "pt", "pl"]

    func testLanguagesShip() throws {
        for (target, _) in Self.catalogs {
            XCTAssertEqual(Set(try bundle(target).localizations), Self.languages, target)
        }
    }

    /// Every text of the catalog has a translation, which puts in what the English text does.
    func testEveryTextIsTranslated() throws {
        for (target, path) in Self.catalogs {
            let keys = try catalogKeys(path)
            for language in try bundle(target).localizations where language != "en" {
                let texts = try table(language, of: target)
                XCTAssertEqual(keys.subtracting(texts.keys), [], "\(target) \(language)")
                for (key, forms) in texts {
                    for form in forms {
                        XCTAssertFalse(form.isEmpty, "\(target) \(language): \(key)")
                        XCTAssertEqual(Self.places(form), Self.places(key), "\(target) \(language): \(key)")
                    }
                }
            }
        }
    }

    /// A key that is no English text ("action.file") never shows: English comes from the code, the others from the catalog.
    func testKeysOfTheirOwnShowWords() throws {
        func texts(_ language: String) throws -> [String] {
            let bundle = try lproj(language)
            return [
                String(localized: "action.file", defaultValue: "File", bundle: bundle),
                String(localized: "key.delete", defaultValue: "Delete", bundle: bundle),
                String(localized: "state.done", defaultValue: "Done", bundle: bundle),
            ]
        }
        XCTAssertEqual(try texts("en"), ["File", "Delete", "Done"])
        XCTAssertEqual(try texts("de"), ["Ablegen", "Löschtaste", "Erledigt"])
        for language in Self.languages.subtracting(["en"]) {
            let table = try table(language, of: "Porridge")
            for key in table.keys where key.wholeMatch(of: /[a-z]+\.[a-zA-Z]+/) != nil && key != "example.com" {
                XCTAssertNotEqual(table[key], [key], language)
            }
        }
    }

    /// One English word, several in other languages: "None" of a priority, the pinned bowls, the one suggested bowl.
    func testOneEnglishWordSplitByKey() throws {
        func texts(_ language: String) throws -> [String] {
            let bundle = try lproj(language)
            return [
                String(localized: "None", bundle: bundle),
                String(localized: "value.noneFeminine", defaultValue: "None", bundle: bundle),
                String(localized: "Pinned", bundle: bundle),
                String(localized: "pinned.bowls", defaultValue: "Pinned", bundle: bundle),
            ]
        }
        XCTAssertEqual(try texts("en"), ["None", "None", "Pinned", "Pinned"])
        let german = try texts("de")
        XCTAssertEqual(german[0], german[1])
        XCTAssertEqual(german[2], german[3])
        let french = try texts("fr")
        XCTAssertEqual(french[1], "Aucune")
        XCTAssertEqual(french[3], "Épinglés")
    }

    func testPlurals() throws {
        func texts(_ language: String) throws -> [String] {
            let bundle = try lproj(language)
            return [1, 2].map { String(localized: "\($0) entries", bundle: bundle, locale: Locale(identifier: language)) }
        }
        XCTAssertEqual(try texts("en"), ["1 entry", "2 entries"])
        XCTAssertEqual(try texts("de"), ["1 Eintrag", "2 Einträge"])
        for language in Self.languages { XCTAssertEqual(Set(try texts(language)).count, 2, language) }
        // Polish has a form of its own for 5 and more.
        let polish = try lproj("pl")
        let forms = [1, 2, 5].map { String(localized: "\($0) entries", bundle: polish, locale: Locale(identifier: "pl")).drop { $0.isNumber } }
        XCTAssertEqual(Set(forms).count, 3)
    }

    // MARK: Helpers

    private func bundle(_ target: String) throws -> Bundle {
        guard target != "Porridge" else { return .main }
        let plugIns = try XCTUnwrap(Bundle.main.builtInPlugInsURL)
        return try XCTUnwrap(Bundle(url: plugIns.appendingPathComponent("\(target).appex")))
    }

    private func lproj(_ language: String) throws -> Bundle {
        try XCTUnwrap(Bundle(url: try XCTUnwrap(Bundle.main.url(forResource: language, withExtension: "lproj"))))
    }

    /// The texts of one language in the built product: all plural forms of each.
    private func table(_ language: String, of target: String) throws -> [String: [String]] {
        let bundle = try bundle(target)
        var result: [String: [String]] = [:]
        if let url = bundle.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: language) {
            for (key, text) in try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String]) { result[key] = [text] }
        }
        if let url = bundle.url(forResource: "Localizable", withExtension: "stringsdict", subdirectory: nil, localization: language) {
            for (key, entry) in try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: [String: Any]]) {
                let value = try XCTUnwrap(entry["value"] as? [String: String], key)
                result[key] = value.filter { !$0.key.hasPrefix("NSString") }.map(\.value)
            }
        }
        return result
    }

    /// The keys in the repository's catalog (the simulator reads the Mac's files).
    private func catalogKeys(_ path: String) throws -> Set<String> {
        let url = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: path)
        guard let data = try? Data(contentsOf: url) else { throw XCTSkip("The sources are not on this device") }
        let catalog = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try XCTUnwrap(catalog["strings"] as? [String: [String: Any]])
        return Set(strings.filter { !$0.key.isEmpty && $0.value["extractionState"] as? String != "stale" }.keys)
    }

    /// What a format puts in, by its place: ["1@", "2lld"].
    private static func places(_ format: String) -> Set<String> {
        var next = 0
        return Set(format.replacing("%%", with: "").matches(of: /%(?:(\d)\$)?(lld|@)/).map { match in
            next += 1
            return (match.1.map(String.init) ?? "\(next)") + match.2
        })
    }
}
