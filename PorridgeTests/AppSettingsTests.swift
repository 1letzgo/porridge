import XCTest
@testable import Porridge

final class AppSettingsTests: XCTestCase {
    func testNewNotesDoNotRecordByDefault() {
        AppSettings.registerDefaults()
        let defaults = UserDefaults.standard.volatileDomain(forName: UserDefaults.registrationDomain)
        XCTAssertEqual(defaults[AppSettings.recordsNewNotesKey] as? Bool, false)
    }

    /// The InfoPlist catalog's English text wins over Info.plist. A difference means that a permission text changed in
    /// project.yml without `scripts/update-string-catalogs.py --info-only` after it.
    func testPermissionTextsInTheCatalogAreThoseOfInfoPlist() throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary).filter { $0.key.hasSuffix("UsageDescription") }
        let url = try XCTUnwrap(Bundle.main.url(forResource: "InfoPlist", withExtension: "strings", subdirectory: nil, localization: "en"))
        let strings = try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String]).filter { $0.key.hasSuffix("UsageDescription") }
        XCTAssertFalse(info.isEmpty)
        XCTAssertEqual(strings, info.compactMapValues { $0 as? String })
    }

    /// The same for the Mac, which has no tests of its own: read from the sources.
    func testPermissionTextsInTheMacCatalogAreThoseOfItsInfoPlist() throws {
        let mac = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "PorridgeMac")
        guard let data = try? Data(contentsOf: mac.appending(path: "Localization/InfoPlist.xcstrings")) else { throw XCTSkip("The sources are not on this device") }
        let info = try XCTUnwrap(NSDictionary(contentsOf: mac.appending(path: "Info.plist")) as? [String: Any]).filter { $0.key.hasSuffix("UsageDescription") }
        let catalog = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let texts = try XCTUnwrap(catalog["strings"] as? [String: [String: Any]]).filter { $0.key.hasSuffix("UsageDescription") }
        func text(_ entry: [String: Any], _ language: String) -> String? {
            let localization = (entry["localizations"] as? [String: [String: Any]])?[language]
            return (localization?["stringUnit"] as? [String: String])?["value"]
        }
        XCTAssertFalse(info.isEmpty)
        XCTAssertEqual(texts.compactMapValues { text($0, "en") }, info.compactMapValues { $0 as? String })
        XCTAssertEqual(Set(texts.compactMapValues { text($0, "de") }.keys), Set(info.keys))
    }

    func testPermissionTextsAreTranslated() throws {
        let english = try XCTUnwrap(Bundle.main.infoDictionary).filter { $0.key.hasSuffix("UsageDescription") }.compactMapValues { $0 as? String }
        for language in Bundle.main.localizations where language != "en" {
            let url = try XCTUnwrap(Bundle.main.url(forResource: "InfoPlist", withExtension: "strings", subdirectory: nil, localization: language))
            let strings = try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String])
            for (key, text) in english { XCTAssertNotEqual(try XCTUnwrap(strings[key], "\(language): \(key)"), text, "\(language): \(key)") }
        }
    }
}
