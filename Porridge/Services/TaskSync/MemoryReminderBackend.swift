#if DEBUG
import Foundation

/// Reminders in memory for test runs of the app (`-taskSyncFake YES`): the to-do sync runs against it as against
/// Apple's Reminders, so UI tests and the Mac's debug driver check the sync without touching real reminders. Two
/// lists, "Reminders" (`R-inbox`) and "Work" (`R-work`).
@MainActor
final class MemoryReminderBackend: ReminderBackend {
    var access: ReminderAccess = .granted
    var listInfos: [ReminderListInfo] = [
        ReminderListInfo(id: "R-inbox", title: "Reminders", isWritable: true, sourceTitle: "Test"),
        ReminderListInfo(id: "R-work", title: "Work", isWritable: true, sourceTitle: "Test"),
    ]
    private(set) var records: [String: ReminderRecord] = [:]
    private var counter = 0

    func lists() -> [ReminderListInfo] { listInfos }

    func reminders(inList id: String) async -> [ReminderRecord] {
        records.values.filter { $0.listID == id }.sorted { $0.localID < $1.localID }
    }

    func reminder(withID id: String) -> ReminderRecord? {
        records[id] ?? records.values.first { $0.externalID == id }
    }

    func save(_ record: ReminderRecord, clearRules: Bool) throws -> ReminderRecord {
        var saved = record
        if saved.localID.isEmpty {
            counter += 1
            saved.localID = "mem-\(counter)"
            saved.externalID = "mem-ext-\(counter)"
            saved.created = Date()
        }
        if clearRules { saved.rules = [] } else if let old = records[saved.localID] { saved.rules = old.rules }
        saved.modified = Date().addingTimeInterval(Double(counter) / 1000)
        counter += 1
        records[saved.localID] = saved
        return saved
    }

    func remove(id: String) throws {
        guard let record = reminder(withID: id) else { throw TaskProviderError.notFound }
        records[record.localID] = nil
    }

    // MARK: As the user would in Reminders

    @discardableResult
    func add(title: String, list: String = "R-inbox", notes: String = "") -> ReminderRecord {
        try! save(ReminderRecord(listID: list, title: title, notes: notes), clearRules: false)
    }

    func record(titled title: String) -> ReminderRecord? {
        records.values.first { $0.title == title }
    }

    func complete(_ title: String) {
        guard var record = record(titled: title) else { return }
        record.isDone = true
        _ = try? save(record, clearRules: false)
    }

    func delete(_ title: String) {
        guard let record = record(titled: title) else { return }
        records[record.localID] = nil
    }

    /// Deletes every reminder of a list (as the user would in Reminders, several at once).
    func deleteAll(inList list: String) {
        records = records.filter { $0.value.listID != list }
    }

    /// "title [done] (list)" per reminder, sorted.
    var summary: [String] {
        records.values.sorted { $0.title < $1.title }.map { "\($0.title)\($0.isDone ? " [done]" : "") (\($0.listID))" }
    }
}
#endif
