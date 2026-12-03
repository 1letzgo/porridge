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
}
