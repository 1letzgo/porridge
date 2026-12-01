import Foundation
import Observation

// Where the to-do sync keeps what it knows. No new CloudKit fields (the schema stays as it is):
// - which list goes into which bowl (`ListMapping`), the accounts (`SyncAccountList`) and who syncs an account now
//   (`TaskSyncLease`): iCloud key-value storage, merged row by row, the later change wins;
// - the secrets of accounts (`TaskSecrets`): the keychain;
// - the link of a to-do to its task: on the entry as the mark `@task` (`TaskLinkMark`), and on the task (EventKit:
//   the URL `porridge://entry/<UUID>`);
// - what both sides last agreed on, the versions and where a reading stopped (`TaskLinkFile`): only on this device,
//   in a file of the app's data folder. A device that takes over an account compares without it the first time.

/// The bowl key of the Inbox in the sync's tables (a bowl's key is its id, `Projects.key`).
enum TaskSyncBowl {
    static let inbox = "inbox"
}

// MARK: - Lists to bowls

/// Which list goes into which bowl (or the Inbox), set in Settings. A list without a row (or with `target == nil`)
/// is not synced; several lists may go into one bowl, one of them gets the bowl's new to-dos (`isPrimary`).
struct ListMapping: Codable, Hashable, Sendable {
    struct Row: Codable, Hashable, Sendable {
        var accountID: String
        var listID: String
        /// The list's name when it was chosen, for Settings while the list cannot be read.
        var listTitle: String
        /// `TaskSyncBowl.inbox`, a bowl's key, or nil: not synced (also what a row turned off leaves behind).
        var target: String?
        /// New to-dos of the bowl go into this list.
        var isPrimary: Bool
        var changedAt: Date

        var key: String { ListMapping.key(accountID, listID) }
    }

    var rows: [String: Row] = [:]

    static func key(_ account: String, _ list: String) -> String { account + "|" + list }

    /// Row by row, the later change wins (the same moment: the larger row as text, so every device picks the same).
    static func merged(_ a: ListMapping?, _ b: ListMapping?) -> ListMapping {
        guard let a else { return b ?? ListMapping() }
        guard let b else { return a }
        var result = a
        for (key, row) in b.rows {
            guard let mine = result.rows[key] else { result.rows[key] = row; continue }
            if row.changedAt > mine.changedAt || (row.changedAt == mine.changedAt && row.tieKey > mine.tieKey) {
                result.rows[key] = row
            }
        }
        return result
    }

    /// Sets where a list goes (nil: not synced). A list that becomes the bowl's only one, or is chosen as primary,
    /// is the primary list; the bowl's other lists stop being it.
    func setting(account: String, list: String, title: String, target: String?, primary: Bool = false, now: Date = Date()) -> ListMapping {
        var result = self
        let key = Self.key(account, list)
        let others = rows.values.filter { $0.key != key && $0.target != nil && $0.target == target }
        let isPrimary = target != nil && (primary || others.isEmpty)
        result.rows[key] = Row(accountID: account, listID: list, listTitle: title, target: target, isPrimary: isPrimary, changedAt: now)
        if isPrimary {
            for other in others where other.isPrimary {
                var row = other
                row.isPrimary = false
                row.changedAt = now
                result.rows[row.key] = row
            }
        }
        return result
    }

    /// The bowl (or the Inbox) the list goes into; nil: not synced.
    func target(account: String, list: String) -> String? {
        rows[Self.key(account, list)]?.target
    }

    /// The lists of one account that are synced.
    func syncedLists(account: String) -> [Row] {
        rows.values.filter { $0.accountID == account && $0.target != nil }.sorted { $0.key < $1.key }
    }

    /// The list a new to-do of the bowl goes into, of any account: the primary one; without one marked, the first
    /// by account and id, so that every device picks the same.
    func primaryList(forBowl bowl: String) -> Row? {
        let lists = rows.values.filter { $0.target == bowl }.sorted { $0.key < $1.key }
        return lists.first(where: \.isPrimary) ?? lists.first
    }

    /// Every bowl some list goes into.
    var mappedBowls: Set<String> { Set(rows.values.compactMap(\.target)) }
}

private extension ListMapping.Row {
    var tieKey: String { [target ?? "", isPrimary ? "1" : "0", listTitle].joined(separator: "|") }
}

// MARK: - Accounts

/// The accounts, without secrets, merged account by account (the later change wins; a removed one is a tombstone).
struct SyncAccountList: Codable, Hashable, Sendable {
    var accounts: [String: SyncAccount] = [:]

    static func merged(_ a: SyncAccountList?, _ b: SyncAccountList?) -> SyncAccountList {
        guard let a else { return b ?? SyncAccountList() }
        guard let b else { return a }
        var result = a
        for (id, account) in b.accounts where (result.accounts[id]?.changedAt ?? .distantPast) < account.changedAt {
            result.accounts[id] = account
        }
        return result
    }

    /// The accounts in use, Apple's first.
    var active: [SyncAccount] {
        accounts.values.filter { !$0.isRemoved }.sorted { ($0.kind == .apple ? 0 : 1, $0.name, $0.id) < ($1.kind == .apple ? 0 : 1, $1.name, $1.id) }
    }
}

// MARK: - Who syncs

/// One device syncs an account at a time: the one holding its lease (kept in key-value storage, renewed at every
/// run). Another device takes over only once the lease ran out, so iPhone and Mac never both write the same tasks.
struct TaskSyncLease: Codable, Hashable, Sendable {
    var device: String
    var until: Date
    /// The device's name, for Settings ("Syncs on Mac").
    var name: String?

    /// How long a lease holds after a run.
    static let length: TimeInterval = 30 * 60

    /// Whether `device` may sync now, and the lease it then writes.
    static func claim(_ current: TaskSyncLease?, device: String, name: String? = nil, now: Date, length: TimeInterval = length) -> TaskSyncLease? {
        if let current, current.device != device, current.until > now { return nil }
        return TaskSyncLease(device: device, until: now.addingTimeInterval(length), name: name)
    }
}

// MARK: - Key-value storage

/// The mapping, the accounts and the leases in iCloud key-value storage (with a copy in this device's settings),
/// merged with what other devices wrote. Test runs pass no cloud and their own defaults.
@MainActor
@Observable
final class TaskSyncSettingsStore {
    static let mappingKey = "taskListMapping"
    static let accountsKey = "taskSyncAccounts"
    static func leaseKey(_ account: String) -> String { "taskSyncLease." + account }

    private(set) var mapping = ListMapping()
    private(set) var accounts = SyncAccountList()

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let cloud: (any KeyValueSync)?
    @ObservationIgnored private var observer: NSObjectProtocol?

    init(defaults: UserDefaults, cloud: (any KeyValueSync)?) {
        self.defaults = defaults
        self.cloud = cloud
        mapping = Self.decode(ListMapping.self, defaults.data(forKey: Self.mappingKey)) ?? ListMapping()
        accounts = Self.decode(SyncAccountList.self, defaults.data(forKey: Self.accountsKey)) ?? SyncAccountList()
        if let cloud {
            observer = cloud.observeExternalChanges { [weak self] in
                MainActor.assumeIsolated { self?.followCloud() }
            }
            cloud.synchronize()
            followCloud()
        }
    }

    func setMapping(_ new: ListMapping) {
        guard new != mapping else { return }
        mapping = new
        write(mapping, Self.mappingKey)
    }

    func setAccounts(_ new: SyncAccountList) {
        guard new != accounts else { return }
        accounts = new
        write(accounts, Self.accountsKey)
    }

    /// Claims the lease of an account for this device; false: another device holds it.
    func claimLease(account: String, device: String, name: String? = nil, now: Date = Date()) -> Bool {
        guard let lease = TaskSyncLease.claim(lease(account: account), device: device, name: name, now: now) else { return false }
        write(lease, Self.leaseKey(account))
        return true
    }

    /// The lease of an account as it stands (another device's too).
    func lease(account: String) -> TaskSyncLease? {
        let key = Self.leaseKey(account)
        return Self.decode(TaskSyncLease.self, cloud?.data(forKey: key) ?? defaults.data(forKey: key))
    }

    /// Called when another device changed the mapping or the accounts.
    @ObservationIgnored var onExternalChange: (() -> Void)?

    /// Gives the lease up (sync turned off on this device).
    func releaseLease(account: String, device: String) {
        let key = Self.leaseKey(account)
        guard let current = Self.decode(TaskSyncLease.self, cloud?.data(forKey: key) ?? defaults.data(forKey: key)),
              current.device == device else { return }
        defaults.removeObject(forKey: key)
        cloud?.set(nil, forKey: key)
    }

    /// Takes on what other devices wrote (tests call it after changing the stand-in's values); `onExternalChange`
    /// hears when the mapping or the accounts changed.
    func followCloud() {
        var changed = false
        let mergedMapping = ListMapping.merged(mapping, Self.decode(ListMapping.self, cloud?.data(forKey: Self.mappingKey)))
        if mergedMapping != mapping {
            mapping = mergedMapping
            write(mapping, Self.mappingKey)
            changed = true
        }
        let mergedAccounts = SyncAccountList.merged(accounts, Self.decode(SyncAccountList.self, cloud?.data(forKey: Self.accountsKey)))
        if mergedAccounts != accounts {
            accounts = mergedAccounts
            write(accounts, Self.accountsKey)
            changed = true
        }
        if changed { onExternalChange?() }
    }

    private func write<T: Encodable>(_ value: T, _ key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key)
        cloud?.set(data, forKey: key)
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ data: Data?) -> T? {
        data.flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
}

// MARK: - Secrets

/// Where secrets of accounts are kept: the keychain (`Keychain`, synced through iCloud Keychain where it can be).
/// Never logged; test runs use a stand-in.
protocol SecretStore: AnyObject {
    func secret(_ account: String) -> String?
    func setSecret(_ value: String?, for account: String)
}

final class KeychainSecretStore: SecretStore {
    func secret(_ account: String) -> String? { Keychain.get(account) }
    func setSecret(_ value: String?, for account: String) { Keychain.set(value, for: account) }
}

/// The keychain names of an account's secrets.
enum TaskSecrets {
    /// A CalDAV account's app password.
    static func password(account: String) -> String { "taskSync." + account + ".password" }
}

// MARK: - The link on the entry

/// The task a to-do is linked to, on the entry as the mark `@task` in `todoSuggestionsRaw` ("account|list|task"),
/// written when the link is made and taken away when it ends. One task per entry.
struct TaskLinkMark: Hashable, Sendable {
    var accountID: String
    var listID: String
    var taskID: String

    var raw: String { [accountID, listID, taskID].map(Self.escape).joined(separator: "|") }

    /// The list marker of a released to-do: its task was moved into a list that is not synced, so it was let go and is
    /// not sent again while it stays in the bowl named in `taskID`.
    static let releasedList = "~released"

    static func released(account: String, bowl: String) -> TaskLinkMark {
        TaskLinkMark(accountID: account, listID: releasedList, taskID: bowl)
    }

    var isReleased: Bool { listID == Self.releasedList }

    init(accountID: String, listID: String, taskID: String) {
        self.accountID = accountID
        self.listID = listID
        self.taskID = taskID
    }

    init?(raw: String?) {
        guard let raw else { return nil }
        let parts = raw.split(separator: "|", omittingEmptySubsequences: false).map { Self.unescape(String($0)) }
        guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty }) else { return nil }
        self.init(accountID: parts[0], listID: parts[1], taskID: parts[2])
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "%", with: "%25").replacingOccurrences(of: "|", with: "%7C")
    }

    private static func unescape(_ s: String) -> String {
        s.replacingOccurrences(of: "%7C", with: "|").replacingOccurrences(of: "%25", with: "%")
    }
}

extension TodoMark {
    /// The task the to-do is linked to (`TaskLinkMark`); it goes when the entry stops being a to-do.
    static let task = TodoMark("@task", todoOnly: true)
}

extension Note {
    var taskLink: TaskLinkMark? {
        get { TaskLinkMark(raw: mark(.task)) }
        set { setMark(.task, newValue?.raw) }
    }
}

// MARK: - What this device knows

/// One linked to-do: its task and what both sides last agreed on.
struct TaskLink: Codable, Hashable, Sendable {
    var noteID: UUID
    var listID: String
    var taskID: String
    var etag: String?
    /// The fields both sides agreed on after the last sync, in Porridge's form: what the to-do is compared with.
    var base: TaskFields
    /// The task as the provider gave it back after the last sync (projected to its capabilities): what the task is
    /// compared with. Apart from `base` because a provider may keep a written value a little differently; compared
    /// with its own echo, that is no change, and nothing goes back and forth.
    var remoteBase: TaskFields
    /// The bowl (or `TaskSyncBowl.inbox`) the to-do was in then.
    var baseBowl: String
    var syncedAt: Date
}

/// What the sync of one account keeps on this device.
struct TaskLinkFile: Codable, Hashable, Sendable {
    var links: [UUID: TaskLink] = [:]
    /// Where the last reading of each list stopped.
    var cursors: [String: SyncCursor] = [:]
    /// Tasks whose entry is being made (the task got the entry's mark first): made again if a run broke off.
    var importing: [String: UUID] = [:]
    /// To-dos Review's Keep sends again, done ones too (a to-do never linked goes only while it is open).
    var resend: Set<UUID>? = nil
}

/// The link file of an account in a folder of this device (the app's data folder; tests: a temporary one).
final class TaskLinkStore {
    let url: URL

    init(folder: URL, account: String) {
        let safe = account.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "account"
        url = folder.appendingPathComponent("TaskSync-\(safe).json")
    }

    func load() -> TaskLinkFile {
        guard let data = try? Data(contentsOf: url) else { return TaskLinkFile() }
        return (try? JSONDecoder().decode(TaskLinkFile.self, from: data)) ?? TaskLinkFile()
    }

    func save(_ file: TaskLinkFile) {
        guard let data = try? JSONEncoder().encode(file) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }
}
