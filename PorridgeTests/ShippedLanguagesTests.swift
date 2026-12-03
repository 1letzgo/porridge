import XCTest
@testable import Porridge

/// Translation, stage 6: every language that ships (`XCSTRINGS_LANGUAGES_TO_COMPILE`) is complete in the built app and its
/// extensions. The catalogs themselves, the Mac's too, are checked by `scripts/translations.py check`.
final class ShippedLanguagesTests: XCTestCase {
    private static let catalogs = [
        ("Porridge", "Porridge/Localization/Localizable.xcstrings"),
        ("PorridgeWidgets", "PorridgeWidgets/Localizable.xcstrings"),
        ("PorridgeShare", "PorridgeShare/Localizable.xcstrings"),
    ]

    func testGermanShips() throws {
        for (target, _) in Self.catalogs {
            XCTAssertEqual(Set(try bundle(target).localizations), ["en", "de"], target)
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

    /// A key that is no English text ("action.file") never shows: English comes from the code, German from the catalog.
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
        let german = try table("de", of: "Porridge")
        for key in german.keys where key.wholeMatch(of: /[a-z]+\.[a-z]+/) != nil && key != "example.com" {
            XCTAssertNotEqual(german[key], [key])
        }
    }

    func testPluralsInBothLanguages() throws {
        func texts(_ language: String) throws -> [String] {
            let bundle = try lproj(language)
            return [1, 2].map { String(localized: "\($0) entries", bundle: bundle, locale: Locale(identifier: language)) }
        }
        XCTAssertEqual(try texts("en"), ["1 entry", "2 entries"])
        XCTAssertEqual(try texts("de"), ["1 Eintrag", "2 Einträge"])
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
