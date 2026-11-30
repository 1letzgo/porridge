import Foundation
import Observation

/// The smart filters of this person, kept as one JSON file, not in the database (no new fields in the synced store).
///
/// A copy is always on this device (Application Support/Porridge/smart-filters.json). With iCloud sync the same file
/// is also in the app's iCloud container (`Settings/smart-filters.json`, `ICloudDriveSettingsFile`), and iCloud brings
/// it to the other devices. Both copies are merged by filter (`SmartFilterFile.merged`, through `SyncedJSONFile`):
/// the newer change wins, a deletion is remembered. Without iCloud only the copy here is used.
@MainActor
@Observable
final class SmartFilterStore {
    static let shared = SmartFilterStore(
        localURL: DataLocation.applicationSupport.appendingPathComponent("Porridge", isDirectory: true).appendingPathComponent(fileName),
        transport: { await ICloudDriveSettingsFile.find(fileName) },
        watches: DataLocation.testFolder == nil
    )

    static let fileName = "smart-filters.json"

    /// The filters by name.
    private(set) var filters: [SmartFilter] = []

    @ObservationIgnored private let synced: SyncedJSONFile<SmartFilterFile>

    /// `transport` finds the copy for the other devices (nil without sync); `watches` follows changes made on them.
    init(localURL: URL, transport: @escaping () async -> (any SettingsFileTransport)?, watches: Bool = false) {
        synced = SyncedJSONFile(localURL: localURL, transport: transport)
        synced.start(watches: watches) { [weak self] next in self?.adopt(next) }
    }

    /// `cloudFolder` is the folder of the copy for the other devices (nil without one).
    convenience init(localURL: URL, cloudFolder: @escaping () async -> URL?, watches: Bool = false) {
        self.init(localURL: localURL, transport: {
            await cloudFolder().map { ICloudDriveSettingsFile(folder: $0, name: SmartFilterStore.fileName) }
        }, watches: watches)
    }

    func filter(_ id: UUID) -> SmartFilter? {
        filters.first { $0.id == id }
    }

    // MARK: Changing

    @discardableResult
    func add(name: String, criteria: SmartFilterCriteria, now: Date = Date()) -> SmartFilter {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let filter = SmartFilter(
            name: clean.isEmpty ? SmartFilters.suggestedName(for: criteria) : clean, criteria: criteria,
            createdAt: SettingsFileDates.wholeMillis(now)
        )
        synced.file.filters.append(filter)
        changed()
        return filter
    }

    func rename(_ id: UUID, to name: String, now: Date = Date()) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let index = synced.file.filters.firstIndex(where: { $0.id == id }), synced.file.filters[index].name != clean else { return }
        synced.file.filters[index].name = clean
        synced.file.filters[index].updatedAt = SettingsFileDates.later(now, than: synced.file.filters[index].updatedAt)
        changed()
    }

    func update(_ id: UUID, name: String? = nil, criteria: SmartFilterCriteria, now: Date = Date()) {
        guard let index = synced.file.filters.firstIndex(where: { $0.id == id }) else { return }
        let clean = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let clean, !clean.isEmpty { synced.file.filters[index].name = clean }
        synced.file.filters[index].criteria = criteria
        synced.file.filters[index].updatedAt = SettingsFileDates.later(now, than: synced.file.filters[index].updatedAt)
        changed()
    }

    func delete(_ id: UUID, now: Date = Date()) {
        guard let filter = synced.file.filters.first(where: { $0.id == id }) else { return }
        synced.file.filters.removeAll { $0.id == id }
        synced.file.deleted[id.uuidString] = SettingsFileDates.later(now, than: filter.updatedAt)
        changed()
    }

    private func changed() {
        filters = SmartFilters.sorted(synced.file.filters)
        synced.save()
    }

    private func adopt(_ next: SmartFilterFile) {
        let sorted = SmartFilters.sorted(next.filters)
        if sorted != filters { filters = sorted }
    }

    // MARK: Files

    /// Reads both copies again and merges them (at launch, when the app comes to the front, when iCloud brought a
    /// new version). Writes back what the merge changed.
    func reload() async {
        await synced.reload()
    }

    /// Waits until what was changed is written (tests).
    func flush() async {
        await synced.flush()
    }
}

extension SmartFilterFile: MergeableFile {
    static var empty: SmartFilterFile { SmartFilterFile() }
}
