import SwiftData
import XCTest
@testable import Porridge

/// The store of the users must be opened exactly as it always was: the same file, the same name, the same CloudKit
/// database and the same entities. A difference here leaves their notes behind (a new empty store, or a store that
/// no longer syncs). Pinned before the records got a sync provider (code review, 2026-11-30).
final class RecordStoreConfigurationTests: XCTestCase {
    /// The schema as `AppContainer.make` has always listed it.
    private let schema = Schema([Meeting.self, Note.self, NoteFolder.self, VoiceProfile.self, ChatThread.self, ChatEntry.self])

    /// The app group of the entitlements: SwiftData keeps the default store in its container, not the app's own.
    private let appGroup = "group.de.letzgo.porridge"

    private var applicationSupport: URL {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)!
            .appendingPathComponent("Library/Application Support", isDirectory: true)
    }

    /// What a configuration is made of, as text, so two can be compared field by field.
    private func fingerprint(_ configuration: ModelConfiguration) -> [String] {
        [
            "url=\(configuration.url.standardizedFileURL.path)",
            "name=\(configuration.name)",
            "cloudKitDatabase=\(String(describing: configuration.cloudKitDatabase))",
            "cloudKitContainer=\(configuration.cloudKitContainerIdentifier ?? "-")",
            "group=\(configuration.groupAppContainerIdentifier ?? "-")",
            "memory=\(configuration.isStoredInMemoryOnly)",
            "allowsSave=\(configuration.allowsSave)",
            "entities=\((configuration.schema?.entities.map(\.name) ?? []).sorted().joined(separator: ","))",
        ]
    }

    func testTheSchemaKeepsItsEntities() {
        XCTAssertEqual(
            schema.entities.map(\.name).sorted(),
            ["ChatEntry", "ChatThread", "Meeting", "Note", "NoteFolder", "VoiceProfile"]
        )
    }

    func testTheSyncedStoreIsTheDefaultFileMirroredAutomatically() {
        let synced = ModelConfiguration(schema: schema, cloudKitDatabase: .automatic)
        XCTAssertEqual(synced.url.standardizedFileURL, applicationSupport.appendingPathComponent("default.store").standardizedFileURL)
        XCTAssertEqual(synced.name, "default")
        XCTAssertFalse(synced.isStoredInMemoryOnly)
        XCTAssertTrue(synced.allowsSave)
        XCTAssertEqual(synced.groupAppContainerIdentifier, appGroup)
        XCTAssertEqual(String(describing: synced.cloudKitDatabase), String(describing: ModelConfiguration.CloudKitDatabase.automatic))
        XCTAssertNotEqual(String(describing: synced.cloudKitDatabase), String(describing: ModelConfiguration.CloudKitDatabase.none))
    }

    func testTurningSyncOffKeepsTheSameFile() {
        let synced = ModelConfiguration(schema: schema, cloudKitDatabase: .automatic)
        let local = ModelConfiguration(schema: schema, cloudKitDatabase: .none)
        XCTAssertEqual(local.url, synced.url, "sync off opens the same store, only without CloudKit")
        XCTAssertEqual(local.name, synced.name)
        XCTAssertEqual(String(describing: local.cloudKitDatabase), String(describing: ModelConfiguration.CloudKitDatabase.none))
    }

    // MARK: - The providers open it the same way

    func testTheAppListsTheSameSchema() {
        XCTAssertEqual(AppContainer.schema.entities.map(\.name).sorted(), schema.entities.map(\.name).sorted())
    }

    func testCloudKitMirroringOpensTheStoreAsBefore() {
        let before = ModelConfiguration(schema: schema, cloudKitDatabase: .automatic)
        XCTAssertEqual(fingerprint(CloudKitMirroringProvider().configuration(schema: AppContainer.schema)), fingerprint(before))
    }

    func testTheLocalStoreOpensAsBefore() {
        XCTAssertEqual(
            fingerprint(LocalOnlyProvider().configuration(schema: AppContainer.schema)),
            fingerprint(ModelConfiguration(schema: schema, cloudKitDatabase: .none))
        )
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("test.store")
        XCTAssertEqual(
            fingerprint(LocalOnlyProvider(.file(url)).configuration(schema: AppContainer.schema)),
            fingerprint(ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none))
        )
        XCTAssertEqual(
            fingerprint(LocalOnlyProvider(.memory).configuration(schema: AppContainer.schema)),
            fingerprint(ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        )
    }

    @MainActor
    func testTheLocalStoreTellsNoSync() {
        XCTAssertEqual(LocalOnlyProvider().status, .off)
    }
}
