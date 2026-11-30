import Foundation

/// A small key-value storage the devices of one person share (appointment links, daily hints, rewrite presets,
/// dropped bowl suggestions, imported reminders). Today iCloud key-value storage (`ICloudKeyValueSync`); the one
/// place that hands it out is `CloudKeyValue.store`. Values are property-list values (data, arrays of strings and
/// numbers), as `NSUbiquitousKeyValueStore` keeps them; the key names stay as they are.
protocol KeyValueSync: AnyObject, Sendable {
    func data(forKey key: String) -> Data?
    func array(forKey key: String) -> [Any]?
    /// Sets the value (nil removes it).
    func set(_ value: Any?, forKey key: String)
    /// Asks for what other devices wrote and sends what this one wrote, at the storage's pace.
    @discardableResult func synchronize() -> Bool
    /// Calls `handler` on the main queue each time another device changed values; the returned token keeps it.
    func observeExternalChanges(_ handler: @escaping @Sendable () -> Void) -> NSObjectProtocol
}

/// iCloud key-value storage of the app.
final class ICloudKeyValueSync: KeyValueSync, @unchecked Sendable {
    static let shared = ICloudKeyValueSync(.default)

    private let store: NSUbiquitousKeyValueStore

    init(_ store: NSUbiquitousKeyValueStore) {
        self.store = store
    }

    func data(forKey key: String) -> Data? { store.data(forKey: key) }

    func array(forKey key: String) -> [Any]? { store.array(forKey: key) }

    func set(_ value: Any?, forKey key: String) { store.set(value, forKey: key) }

    @discardableResult
    func synchronize() -> Bool { store.synchronize() }

    func observeExternalChanges(_ handler: @escaping @Sendable () -> Void) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: store, queue: .main
        ) { _ in handler() }
    }
}

/// The key-value storage the devices share (`KeyValueSync`, today `ICloudKeyValueSync`: appointment links, daily
/// hints, rewrite presets, dropped bowl suggestions, imported reminders), or nil where it must not be used: with sync
/// off (`SyncSettings.active`, the fallback to a local store included) and on test data (`PORRIDGE_TEST_DATA`, the
/// empty store of UI tests, unit tests), which never reach the real storage. The one place every user of it asks.
enum CloudKeyValue {
    static var store: (any KeyValueSync)? {
        isAllowed(mode: SyncSettings.active, isTestData: isTestData) ? ICloudKeyValueSync.shared : nil
    }

    static func isAllowed(mode: SyncMode, isTestData: Bool) -> Bool {
        mode == .iCloud && !isTestData
    }

    static var isTestData: Bool {
        DataLocation.testFolder != nil || UserDefaults.standard.bool(forKey: "emptyStore")
            || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }
}
