import CloudKit
import CoreData
import Foundation
import Observation
import SwiftData

/// What a device knows about its shared bowls and where its sync engines stand, in a file of its own.
struct SharedBowlStore {
    struct Saved: Codable {
        var bowls: [SharedBowlInfo] = []
        var privateEngine: CKSyncEngine.State.Serialization?
        var sharedEngine: CKSyncEngine.State.Serialization?
    }

    let url: URL

    func load() -> Saved {
        guard let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return Saved() }
        return saved
    }

    func save(_ saved: Saved) {
        guard let data = try? JSONEncoder().encode(saved) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

enum BowlSharingError: LocalizedError {
    case unavailable
    case notShared
    /// Sharing of the bowl is being stopped (or the bowl left) and the server has not confirmed it yet.
    case ending
    /// The zone could not be deleted now; it is tried again. Until then the others keep their access.
    case stopPending(String)
    /// The shared zone could not be left now; it is tried again. Until then I stay in the bowl.
    case leavePending(String)

    var errorDescription: String? {
        switch self {
        case .unavailable: String(localized: "Sharing needs iCloud Sync. Turn it on in Settings › General.")
        case .notShared: String(localized: "This bowl is not shared any more.")
        case .ending: String(localized: "Sharing of this bowl is still being stopped. Try again in a moment.")
        case .stopPending(let reason):
            String(localized: "Porridge could not reach iCloud to stop sharing (\(reason)). Until it does, the people you shared the bowl with keep their access. It tries again by itself.")
        case .leavePending(let reason):
            String(localized: "Porridge could not reach iCloud to leave the bowl (\(reason)). Until it does, you stay in it. It tries again by itself.")
        }
    }
}

/// Shares bowls with other iCloud users (see `SharedBowlModel.swift` for the design).
///
/// Two `CKSyncEngine`s: one on the private database for the bowls I share (their zones are mine), one on the shared
/// database for the bowls shared with me. Changes in the store are looked for after each save (`scan`): what differs
/// from what the zone has is sent; what the zones bring is written into the store. Only with iCloud sync on; with it
/// off the shared bowls are still known (left or deleted then, it is done on the server once sync is back on).
///
/// Sharing never deletes what someone may still want: on the owner's devices an entry that leaves a shared bowl goes
/// to the inbox, or stays in Recently Deleted when someone deleted it for good (`SharedBowlEnding.removal`). Only copies taken from someone else's bowl are deleted (`SharedBowlEnding`): when the owner takes
/// the entry out of the bowl or deletes it, and when the share ends, wherever the copy is then; their files go only
/// where no entry left points at them. A copy I take out of such a bowl becomes an entry of my own.
@MainActor
@Observable
final class BowlSharing {
    static let shared = BowlSharing()

    /// Sharing works with iCloud sync only (and never on test data or on the empty store of a failed launch).
    static var isAvailable: Bool {
        #if DEBUG
        if let debugAvailable { return debugAvailable }
        #endif
        return SyncSettings.isSyncing && DataLocation.testFolder == nil && AppContainer.storeError == nil
    }

    private static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    /// The shared bowls of this device are known (`SharedBowls.json` read) also with iCloud sync off, so a bowl
    /// shared with me stays one (Leave, not Delete; its copies never pass for entries of my own). Never on test data
    /// or on the empty store of a failed launch.
    private static var keepsState: Bool {
        DataLocation.testFolder == nil && AppContainer.storeError == nil
    }

    /// Sync engines run (iCloud sync on): something can be sent and fetched.
    private var isOnline: Bool { privateEngine != nil }

    /// The shared bowls by their id: mine that I share, and those shared with me.
    private(set) var bowls: [UUID: SharedBowlInfo] = [:]
    /// Bowls whose share is being set up right now.
    private(set) var preparing: Set<UUID> = []
    /// Something to tell the person, e.g. a shared bowl that could not be opened; the app shows it and clears it.
    var notice: String?

    @ObservationIgnored private var modelContainer: ModelContainer?
    @ObservationIgnored private(set) var cloud: CKContainer?
    @ObservationIgnored private var privateEngine: CKSyncEngine?
    @ObservationIgnored private var sharedEngine: CKSyncEngine?
    @ObservationIgnored private var engineDelegates: [SharingEngineDelegate] = []
    @ObservationIgnored private var store: SharedBowlStore?
    /// The texts of the zone's versions of entries without subtasks, kept next to `store` (`SharedNoteBaseTexts`).
    @ObservationIgnored private var baseTexts: SharedNoteBaseTexts?
    @ObservationIgnored private var engineStates: (private: CKSyncEngine.State.Serialization?, shared: CKSyncEngine.State.Serialization?) = (nil, nil)
    /// What was written into records being sent, by "zone/record": becomes what the zone has once they are saved.
    @ObservationIgnored private var inFlight: [String: String] = [:]
    /// What is kept to merge against each note being sent (`SharedNoteBase`), by "zone/record", like `inFlight`.
    @ObservationIgnored private var inFlightBases: [String: SharedNoteBase] = [:]
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    /// The entries' fingerprints from the last scan, so an unchanged entry is not encoded again.
    @ObservationIgnored private let fingerprints = SharedNoteFingerprints()
    /// Entries saved on this device since the last scan (`noteSavedHere`).
    @ObservationIgnored private var savedHere = Set<UUID>()
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var downloading: Set<String> = []
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    /// Shares accepted before the app was ready for them.
    @ObservationIgnored private var waitingShares: [CKShare.Metadata] = []
    /// When the private sync last brought something (in this run): removals wait for it (`SharedBowlMerge.dueRemovals`).
    @ObservationIgnored private var lastImport: Date?
    /// Zone deletions being tried right now, and when each was last tried.
    @ObservationIgnored private var endingAttempts: [UUID: Date] = [:]
    @ObservationIgnored private var endingRunning: Set<UUID> = []
    /// Records whose conflict is being resolved by fetching them whole.
    @ObservationIgnored private var refetching: Set<String> = []

    private var temporaryDirectory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("SharedBowlPayloads", isDirectory: true)
    }

    // MARK: - Asking

    func info(for bowlID: UUID?) -> SharedBowlInfo? {
        bowlID.flatMap { bowls[$0] }
    }

    func isShared(_ bowlID: UUID?) -> Bool { info(for: bowlID) != nil }

    /// Shared with me (not mine).
    func isSharedWithMe(_ bowlID: UUID?) -> Bool { info(for: bowlID)?.role == .participant }

    /// Shared with me to see only ("Can view"): its entries are shown and cannot be changed here.
    func isReadOnly(_ bowlID: UUID?) -> Bool {
        #if DEBUG
        if let debugReadOnly, bowlID?.uuidString == debugReadOnly { return true }
        #endif
        return info(for: bowlID)?.isReadOnly ?? false
    }

    #if DEBUG
    /// Debug builds on test data (`debugShare`): sharing counts as available (iCloud Sync on) or not.
    static var debugAvailable: Bool?

    /// Debug builds on test data only (`-emptyStore YES` with `-seedSharedBowls on|off` on iOS, the Mac debug driver's
    /// `shared-bowls`): bowls shown as shared, in memory, to look at the sharing menus and notices without a second
    /// account. Nothing is sent, fetched or saved, no share is made and no engine runs; `available` stands for iCloud
    /// Sync on or off. Opening the system's sheet for a share does nothing then (no container).
    func debugShare(mine: UUID?, withMe: UUID?, viewOnly: UUID?, available: Bool) {
        guard DataLocation.testFolder != nil || UserDefaults.standard.bool(forKey: "emptyStore"), cloud == nil else { return }
        Self.debugAvailable = available
        let me = SharedBowlPerson(name: "Me", isCurrentUser: true, canEdit: true)
        var shared: [UUID: SharedBowlInfo] = [:]
        if let mine {
            var info = SharedBowlInfo(bowlID: mine, role: .owner, zoneOwnerName: CKCurrentUserDefaultName)
            info.people = [SharedBowlPerson(name: "Me", isOwner: true, isCurrentUser: true, canEdit: true),
                           SharedBowlPerson(name: "Anna Berger", canEdit: true), SharedBowlPerson(name: "Ben", isPending: true, canEdit: false)]
            shared[mine] = info
        }
        for (id, readOnly) in [(withMe, false), (viewOnly, true)] {
            guard let id else { continue }
            var info = SharedBowlInfo(bowlID: id, role: .participant, zoneOwnerName: "_debugOwner")
            info.people = [SharedBowlPerson(name: "Anna Berger", isOwner: true, canEdit: true), me]
            info.readOnly = readOnly
            shared[id] = info
        }
        bowls = shared
    }

    /// Debug builds: one bowl (`Projects.key`) treated as shared with me to view only, in memory (the Mac debug
    /// driver's `view-only`), to look at the view-only menus without a second account.
    var debugReadOnly: String?
    #endif

    /// The note is in a bowl I may only see.
    func isReadOnly(_ note: Note) -> Bool {
        #if DEBUG
        if let debugReadOnly, note.projectIDs.contains(debugReadOnly) { return true }
        #endif
        guard !bowls.isEmpty else { return false }
        return note.projectIDs.contains { isReadOnly(UUID(uuidString: $0)) }
    }

    /// The bowl of a note, if it is a shared one (an entry is in one bowl at most).
    private func sharedBowl(of note: Note) -> SharedBowlInfo? {
        guard !bowls.isEmpty else { return nil }
        return note.projectIDs.lazy.compactMap { UUID(uuidString: $0).flatMap { self.bowls[$0] } }.first
    }

    // MARK: - Who changed what

    /// "New from Anna", "Changed by Ben": what someone else did to the note and this device has not shown yet.
    func activityLine(for note: Note) -> String? {
        guard let info = sharedBowl(of: note), let activity = info.activity?[note.id.uuidString] else { return nil }
        return SharedBowlActivity.line(activity, in: info)
    }

    /// The note was opened here: it is no longer new.
    func markSeen(_ note: Note) {
        guard var info = sharedBowl(of: note), info.activity?[note.id.uuidString] != nil else { return }
        SharedBowlActivity.seen(note.id.uuidString, in: &info)
        store(info)
        persist()
    }

    /// Someone else added or changed something in the bowl since its page was last open here.
    func hasNewSinceLastVisit(_ bowlID: UUID?) -> Bool {
        info(for: bowlID).map(SharedBowlActivity.hasNewSinceLastVisit) ?? false
    }

    /// The bowl's page is open (or was left): what was new is seen as far as the bowl goes; its entries keep their
    /// mark until each is opened.
    func markVisited(_ bowlID: UUID?) {
        // Only when something was new: every change of `bowls` redraws whatever shows a shared bowl.
        guard var info = info(for: bowlID), SharedBowlActivity.hasNewSinceLastVisit(info) else { return }
        info.lastVisit = Date()
        store(info)
        persist()
    }

    // MARK: - Start

    /// At launch (both apps): finds the shared bowls of this device and starts following them.
    func start(_ modelContainer: ModelContainer) {
        #if DEBUG
        // Bowls only shown as shared (`debugShare`): nothing of the real sharing starts.
        if UserDefaults.standard.string(forKey: "seedSharedBowls") != nil { return }
        #endif
        guard self.modelContainer == nil, Self.keepsState, !Self.isRunningTests else { return }
        self.modelContainer = modelContainer
        let store = SharedBowlStore(url: DataLocation.applicationSupport.appendingPathComponent("SharedBowls.json"))
        self.store = store
        baseTexts = SharedNoteBaseTexts(directory: DataLocation.applicationSupport.appendingPathComponent("SharedBowlTexts", isDirectory: true))
        let saved = store.load()
        bowls = Dictionary(saved.bowls.map { ($0.bowlID, $0) }, uniquingKeysWith: { a, _ in a })
        engineStates = (saved.privateEngine, saved.sharedEngine)

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { notification in
            let ids = Self.savedNoteIdentifiers(notification)
            MainActor.assumeIsolated {
                BowlSharing.shared.noteSavedHere(ids)
                // A save of the scan itself is no news for the next scan (it saw all of it).
                guard !BowlSharing.shared.isScanning else { return }
                BowlSharing.shared.scanSoon()
            }
        })
        // iCloud sync off: nothing is sent or fetched. The bowls stay known; a copy taken out of a bowl shared with
        // me still becomes an entry of my own (`scan`), and leaving or deleting is done on the server at the next
        // start with sync on (`retryEndings`).
        guard Self.isAvailable else {
            scanSoon(after: .seconds(3))
            return
        }
        try? FileManager.default.removeItem(at: temporaryDirectory)
        cloud = CKContainer(identifier: SyncSettings.iCloudContainerIdentifier)
        makeEngines()
        observers.append(AppContainer.records.observeRemoteChanges {
            MainActor.assumeIsolated {
                BowlSharing.shared.lastImport = Date()
                BowlSharing.shared.scanSoon()
            }
        })
        let waiting = waitingShares
        waitingShares = []
        for metadata in waiting { Task { await accept(metadata) } }
        retryEndings()
        scanSoon(after: .seconds(3))
        Task { await refreshPeople() }
        // Meetings shared with me: their speakers linked to the people known here (also those that synced since).
        // The same person taught on two devices (or under a name typed elsewhere) becomes one first, where that is sure.
        if let context {
            VoiceProfiles.mergeDuplicates(context: context)
            VoiceProfiles.linkSharedMeetings(context: context)
        }
    }

    /// The entries a save of one of this device's contexts inserted or changed. The private sync's imports do not
    /// come this way (they arrive as remote changes, `observeRemoteChanges`), so these are changes made here.
    nonisolated private static func savedNoteIdentifiers(_ notification: Notification) -> [PersistentIdentifier] {
        let keys = [ModelContext.NotificationKey.insertedIdentifiers, .updatedIdentifiers].map(\.rawValue)
        return keys.flatMap { (notification.userInfo?[$0] as? [PersistentIdentifier]) ?? [] }
            .filter { $0.entityName == "Note" }
    }

    /// Notes saved here, as their ids, until the next scan notes their state (`SharedBowlInfo.localEdits`).
    private func noteSavedHere(_ identifiers: [PersistentIdentifier]) {
        guard !bowls.isEmpty, let context else { return }
        for identifier in identifiers {
            if let note = context.model(for: identifier) as? Note, !note.projectIDs.isEmpty { savedHere.insert(note.id) }
        }
    }

    private func makeEngines() {
        guard let cloud else { return }
        let privateDelegate = SharingEngineDelegate(scope: .private)
        let sharedDelegate = SharingEngineDelegate(scope: .shared)
        engineDelegates = [privateDelegate, sharedDelegate]
        privateEngine = CKSyncEngine(.init(database: cloud.privateCloudDatabase, stateSerialization: engineStates.private, delegate: privateDelegate))
        sharedEngine = CKSyncEngine(.init(database: cloud.sharedCloudDatabase, stateSerialization: engineStates.shared, delegate: sharedDelegate))
    }

    private func engine(for role: SharedBowlRole) -> CKSyncEngine? {
        role == .owner ? privateEngine : sharedEngine
    }

    private func engine(for scope: CKDatabase.Scope) -> CKSyncEngine? {
        scope == .private ? privateEngine : sharedEngine
    }

    /// An engine replaced after an account change may still be finishing: what it says is not listened to.
    func isCurrent(_ engine: CKSyncEngine, scope: CKDatabase.Scope) -> Bool {
        self.engine(for: scope) === engine
    }

    private func database(for role: SharedBowlRole) -> CKDatabase? {
        role == .owner ? cloud?.privateCloudDatabase : cloud?.sharedCloudDatabase
    }

    private var context: ModelContext? { modelContainer?.mainContext }
    /// A scan is running: its own saves do not ask for the next one.
    @ObservationIgnored private var isScanning = false

    /// Stores the bowl's state only when it changed (every change redraws what shows it).
    private func store(_ info: SharedBowlInfo) {
        if bowls[info.bowlID] != info { bowls[info.bowlID] = info }
    }

    // MARK: - Sharing

    /// The share of the bowl, made now if it is not shared yet: the bowl gets its own zone, its entries are copied
    /// into it, and the zone is shared as a whole. Hand the share to the system's sharing sheet.
    func share(_ bowl: NoteFolder) async throws -> CKShare {
        try await share(bowlID: bowl.id, name: bowl.name)
    }

    /// `share(_:)` by the bowl's id and name (for the system's share sheet, which prepares the share itself).
    func share(bowlID: UUID, name: String) async throws -> CKShare {
        guard let database = cloud?.privateCloudDatabase, privateEngine != nil else { throw BowlSharingError.unavailable }
        if let info = bowls[bowlID] {
            guard info.endingSince == nil else { throw BowlSharingError.ending }
            return try await fetchShare(info)
        }
        preparing.insert(bowlID)
        defer { preparing.remove(bowlID) }
        let info = SharedBowlInfo(bowlID: bowlID, role: .owner, zoneOwnerName: CKCurrentUserDefaultName, name: name)
        let zoneID = SharedBowlRecords.zoneID(info)
        let shareID = CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: zoneID)

        // Shared already from another of my devices: that share is the one (a second one cannot be made).
        if let existing = try await existingShare(shareID, in: database) { return adopt(existing, info) }

        var madeZone = false
        do {
            _ = try await database.recordZone(for: zoneID)
        } catch let error as CKError where error.code == .zoneNotFound || error.code == .userDeletedZone {
            let zones = try await database.modifyRecordZones(saving: [CKRecordZone(zoneID: zoneID)], deleting: [])
            if case .failure(let error)? = zones.saveResults[zoneID] { throw error }
            madeZone = true
        }
        do {
            let share = CKShare(recordZoneID: zoneID)
            share[CKShare.SystemFieldKey.title] = name
            share.publicPermission = .none
            let saved = try await database.modifyRecords(saving: [share], deleting: [])
            guard let result = saved.saveResults[share.recordID] else { throw BowlSharingError.notShared }
            switch result {
            case .success(let record):
                return adopt((record as? CKShare) ?? share, info)
            case .failure(let error):
                // Made at the same moment on another of my devices: that one is taken.
                if (error as? CKError)?.code == .serverRecordChanged, let existing = try await existingShare(shareID, in: database) {
                    return adopt(existing, info)
                }
                throw error
            }
        } catch {
            // Only a zone this call made is taken back; an existing one may be shared and in use.
            if madeZone { _ = try? await database.deleteRecordZone(withID: zoneID) }
            throw error
        }
    }

    private func existingShare(_ id: CKRecord.ID, in database: CKDatabase) async throws -> CKShare? {
        do {
            return try await database.record(for: id) as? CKShare
        } catch let error as CKError where [.unknownItem, .zoneNotFound, .userDeletedZone].contains(error.code) {
            return nil
        }
    }

    /// The bowl is shared with this share from now on; its entries go into the zone right away.
    private func adopt(_ share: CKShare, _ fresh: SharedBowlInfo) -> CKShare {
        var info = bowls[fresh.bowlID] ?? fresh
        info.people = SharedBowlRecords.people(of: share)
        // What happened before the bowl was shared is nobody else's doing.
        if info.watchingSince == nil { info.watchingSince = Date() }
        store(info)
        persist()
        scan()
        let engine = privateEngine
        Task { try? await engine?.sendChanges() }
        return share
    }

    /// The share of a shared bowl as the server has it now; also brings the people of it up to date.
    func fetchShare(_ info: SharedBowlInfo) async throws -> CKShare {
        guard let database = database(for: info.role) else { throw BowlSharingError.unavailable }
        let id = CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: SharedBowlRecords.zoneID(info))
        guard let share = try await database.record(for: id) as? CKShare else { throw BowlSharingError.notShared }
        take(share, for: info.bowlID)
        return share
    }

    /// The people of every shared bowl, from the server (who joined, who left). A zone the server says is gone ends
    /// a share here; for my own bowls nothing else does (a missing share alone never does: another of my devices may
    /// be making it right now). A bowl shared with me also ends when the owner took me out of it: the share is gone
    /// for me or refused, and the zone is too, while my account is there (`SharedBowlEnding.access`, `zoneCheck`).
    func refreshPeople() async {
        for info in bowls.values where info.endingSince == nil {
            do {
                _ = try await fetchShare(info)
            } catch {
                // No share (yet), offline, or another passing failure: asked again the next time.
                switch SharedBowlEnding.access(role: info.role, shareFetchError: (error as? CKError)?.code) {
                case .keep:
                    continue
                case .ended:
                    break
                case .confirm:
                    guard await accessIsGone(info) else { continue }
                }
                if let current = bowls[info.bowlID], current.endingSince == nil { end(current) }
            }
        }
    }

    /// Asked after the share of a bowl shared with me could not be had: whether the zone cannot be had either, with
    /// my iCloud account available (an account in transition says nothing about the share).
    private func accessIsGone(_ info: SharedBowlInfo) async -> Bool {
        guard info.role == .participant, let cloud, let database = database(for: info.role),
              (try? await cloud.accountStatus()) == .available else { return false }
        do {
            _ = try await database.recordZone(for: SharedBowlRecords.zoneID(info))
            return false
        } catch {
            return SharedBowlEnding.zoneCheck(role: info.role, zoneFetchError: (error as? CKError)?.code)
        }
    }

    /// The people of the share and what I may do in the bowl, as the share says now. Allowed to only see it, the
    /// changes waiting to be sent are dropped (they stay here); allowed to edit again, what differs is sent.
    private func take(_ share: CKShare, for bowlID: UUID) {
        guard var info = bowls[bowlID] else { return }
        let wasSending = info.maySend
        info.people = SharedBowlRecords.people(of: share)
        if info.role == .participant, let readOnly = SharedBowlRecords.isReadOnlyForMe(share) { info.readOnly = readOnly }
        guard info != bowls[bowlID] else { return }
        store(info)
        persist()
        permissionChanged(info, wasSending: wasSending)
    }

    /// Allowed to only see the bowl now: what waits to be sent is dropped and the copies changed here take the zone's
    /// version again (`scan`, `SharedBowlPlanner.deviations`). Allowed to edit again: what differs is sent.
    private func permissionChanged(_ info: SharedBowlInfo, wasSending: Bool) {
        if wasSending, !info.maySend { dropPending(info) }
        if wasSending != info.maySend {
            scanSoon()
            // Copies of a bowl I may only see do not ring (`TodoReminders.isSilenced`).
            TodoReminderScheduler.shared.setNeedsRefresh()
        }
    }

    /// The zones (`SharedBowlNames.zoneKey`) whose changes may not be sent (`SharedBowlInfo.maySend`).
    func zonesNotToSend() -> Set<String> {
        Set(bowls.values.filter { !$0.maySend }.map { SharedBowlNames.zoneKey(zoneName: $0.zoneName, ownerName: $0.zoneOwnerName) })
    }

    // MARK: - Stopping and leaving

    /// Mine: nobody else sees the bowl any more. Its entries stay here as they are. The bowl counts as shared until
    /// the server confirmed it; if it cannot be reached now, it is tried again and the error says so.
    func stopSharing(_ bowlID: UUID) async throws {
        guard let info = bowls[bowlID], info.role == .owner else { return }
        guard isOnline else { throw BowlSharingError.unavailable }
        try await deleteZone(of: beginEnding(info))
    }

    /// Shared with me: I leave it, and the copies of its entries are removed from my devices (what I made myself
    /// goes to my inbox). The owner keeps everything. With iCloud sync off the copies go now and the zone is left
    /// once sync is back on.
    func leave(_ bowlID: UUID) async throws {
        guard let info = bowls[bowlID], info.role == .participant else { return }
        let ending = beginEnding(info)
        guard isOnline else {
            removeLocalCopy(ending)
            return
        }
        try await deleteZone(of: ending)
    }

    /// The bowl is being deleted here: its sharing ends first (and is tried again until it did, with iCloud sync off
    /// from the next start with it on), so its entries do not leave the zone one by one while the bowl is taken
    /// apart. A bowl shared with me loses its copies first, so they do not end up in the inbox as entries of mine.
    func bowlWillBeDeleted(_ bowlID: UUID) {
        guard let info = bowls[bowlID] else { return }
        let ending = beginEnding(info)
        if ending.role == .participant { removeLocalCopy(ending, keepFolder: true) }
        guard isOnline else { return }
        Task { try? await deleteZone(of: ending) }
    }

    /// From now on nothing is sent or taken for the bowl: its pending changes are dropped.
    private func beginEnding(_ original: SharedBowlInfo) -> SharedBowlInfo {
        var info = original
        if info.endingSince == nil { info.endingSince = Date() }
        dropPending(info)
        store(info)
        persist()
        return info
    }

    /// Deletes the bowl's zone (mine) or leaves it (someone else's). Only once the server confirmed it (or the zone
    /// is gone already) is the share forgotten here.
    private func deleteZone(of info: SharedBowlInfo) async throws {
        guard let database = database(for: info.role) else { throw BowlSharingError.unavailable }
        endingRunning.insert(info.bowlID)
        endingAttempts[info.bowlID] = Date()
        defer { endingRunning.remove(info.bowlID) }
        do {
            _ = try await database.deleteRecordZone(withID: SharedBowlRecords.zoneID(info))
        } catch let error as CKError where [.zoneNotFound, .userDeletedZone].contains(error.code) {
            // Gone already.
        } catch {
            throw info.role == .owner
                ? BowlSharingError.stopPending(error.localizedDescription)
                : BowlSharingError.leavePending(error.localizedDescription)
        }
        // Joined again meanwhile (`accept`): that share stays.
        if let current = bowls[info.bowlID], current.endingSince != nil { end(current) }
    }

    /// Zone deletions that did not go through yet are tried again (at launch, then at most once a minute).
    private func retryEndings() {
        guard isOnline else { return }
        let now = Date()
        for info in bowls.values where info.endingSince != nil && !endingRunning.contains(info.bowlID) {
            if let last = endingAttempts[info.bowlID], now.timeIntervalSince(last) < 60 { continue }
            Task { try? await deleteZone(of: info) }
        }
    }

    private func dropPending(_ info: SharedBowlInfo) {
        guard let engine = engine(for: info.role) else { return }
        let zoneID = SharedBowlRecords.zoneID(info)
        let pending = engine.state.pendingRecordZoneChanges.filter { change in
            switch change {
            case .saveRecord(let id), .deleteRecord(let id): id.zoneID == zoneID
            @unknown default: false
            }
        }
        if !pending.isEmpty { engine.state.remove(pendingRecordZoneChanges: pending) }
    }

    /// The share ended (stopped, left, or gone on the server): it is forgotten here and nothing more is sent for it.
    /// Of a bowl shared with me, the copies go (`SharedBowlEnding.shareEnd`).
    private func end(_ info: SharedBowlInfo) {
        bowls[info.bowlID] = nil
        dropPending(info)
        removeLocalCopy(info)
        persist()
    }

    /// A bowl shared with me is no longer: every copy of its zone goes, wherever it is (a copy I moved out a moment
    /// ago becomes mine first, as `scan` would have done), what I made myself goes to my inbox, the bowl goes (unless
    /// `keepFolder`: it is being deleted by the caller) and so do the appointments filed into it. Never on the
    /// owner's side.
    private func removeLocalCopy(_ info: SharedBowlInfo, keepFolder: Bool = false) {
        guard info.role == .participant, let context else { return }
        let key = SharedBowlNames.bowlKey(info.bowlID)
        var tracking = info
        for note in (try? context.fetch(FetchDescriptor<Note>())) ?? [] {
            forkIfMovedOut(note, info: &tracking, in: context)
        }
        let tracked = tracking.copiedNotes ?? []
        let otherShared = Set(bowls.keys.filter { $0 != info.bowlID }.map(SharedBowlNames.bowlKey))
        var doomed: [Note] = []
        for note in (try? context.fetch(FetchDescriptor<Note>())) ?? [] {
            let decision = SharedBowlEnding.shareEnd(
                role: info.role, isCopy: note.shareCopyToken != nil, isInBowl: note.projectIDs.contains(key),
                isTracked: tracked.contains(note.id.uuidString),
                isInOtherSharedBowl: note.projectIDs.contains { otherShared.contains($0) }
            )
            switch decision {
            case .deleteCopy: doomed.append(note)
            case .moveToInbox: note.projectIDs.removeAll { $0 == key }
            case .keepInTrash, .none: break
            }
        }
        deleteCopies(doomed, in: context)
        if !keepFolder {
            let bowlID = info.bowlID
            for folder in (try? context.fetch(FetchDescriptor<NoteFolder>(predicate: #Predicate { $0.id == bowlID }))) ?? []
            where folder.shareCopyToken != nil {
                Projects.deleteForGood(folder, in: context)
            }
        }
        try? context.save()
        AppointmentLinks.shared.bowlWasDeleted(key)
    }

    /// Deletes copies taken from a shared zone (never an original: anything without a token is left alone), their
    /// files where no entry left points at them (here and in iCloud Drive, as `NoteStore.deletePermanently`), and
    /// their appointment links.
    private func deleteCopies(_ notes: [Note], in context: ModelContext) {
        let doomed = notes.filter { $0.shareCopyToken != nil }
        guard !doomed.isEmpty else { return }
        let gone = Set(doomed.map(ObjectIdentifier.init))
        let remaining = ((try? context.fetch(FetchDescriptor<Note>())) ?? []).filter { !gone.contains(ObjectIdentifier($0)) }
        let meetingFiles = Set(((try? context.fetch(FetchDescriptor<Meeting>())) ?? []).compactMap(\.audioFileName))
        let files = SharedBowlEnding.unreferencedFiles(of: doomed, remaining: remaining, otherReferences: meetingFiles)
        let ids = Set(doomed.map(\.id.uuidString)).subtracting(remaining.map(\.id.uuidString))
        doomed.forEach { NoteStore.deleteForGood($0, in: context) }
        try? context.save()
        files.forEach(AudioStore.delete)
        AppointmentLinks.shared.notesWereDeleted(ids)
    }

    /// A copy of a bowl shared with me that I took out of the bowl (here, or on another of my devices) while the zone
    /// has it (`SharedBowlEnding.mustFork`): it becomes an entry of my own where I put it (new id, no token, its
    /// readable files copied under new names, the others pointed at), and the copy goes back into the shared bowl
    /// with a new token. Nothing is sent for the move: the owner's entry stays as it is. The zone's version counts
    /// as the copy's again, unless an edit of it was still waiting to be sent (then that edit goes on). Nil when the
    /// note is no such copy; else the new entry, when one was made here.
    @discardableResult
    private func forkIfMovedOut(_ note: Note, info: inout SharedBowlInfo, in context: ModelContext) -> MovedCopy? {
        guard info.role == .participant, let token = note.shareCopyToken else { return nil }
        let id = note.id.uuidString
        let key = SharedBowlNames.bowlKey(info.bowlID)
        guard SharedBowlEnding.mustFork(
            role: info.role, isCopy: true, isTracked: info.copiedNotes?.contains(id) ?? false,
            isInBowl: note.projectIDs.contains(key), zoneHasIt: info.noteHashes[id] != nil || info.pendingRemovals[id] != nil
        ) else { return nil }
        let forkID = SharedBowlEnding.forkID(of: note.id, token: token)
        var forks = info.forks ?? [:]
        if forks[forkID.uuidString] == nil { forks[forkID.uuidString] = Date() }
        info.forks = forks
        var made: Note?
        // Made already (another of my devices saw the same move first): not made twice.
        if ((try? context.fetchCount(FetchDescriptor<Note>(predicate: #Predicate { $0.id == forkID }))) ?? 0) == 0 {
            var renamed: [String: String] = [:]
            let attachmentNames = Set(note.attachments.map(\.fileName))
            for name in Set(note.storedFileNames) where FileLocations.isPlainName(name) {
                let kind: StoredFileKind = attachmentNames.contains(name) ? .attachment : .recording
                let newName = SharedBowlEnding.forkFileName(name, forkID: forkID)
                if AudioStore.isObtainable(newName, kind: kind) {
                    renamed[name] = newName
                    continue
                }
                let source: URL
                switch AudioStore.state(of: name, kind: kind) {
                case .local(let url), .downloaded(let url): source = url
                default: continue
                }
                if (try? FileManager.default.copyItem(at: source, to: AudioStore.localURL(for: newName))) != nil { renamed[name] = newName }
            }
            let fork = SharedBowlEnding.fork(of: note, id: forkID, renamed: renamed)
            context.insert(fork)
            AppointmentLinks.shared.copyLink(from: note.id, to: forkID)
            made = fork
        }
        let unsent = hasUnsentSave(note.id, info: info)
        note.projectIDs = [key]
        if !note.suggestedProjectIDs.isEmpty { note.suggestedProjectIDs = [] }
        note.shareCopyToken = UUID().uuidString
        if !unsent, info.noteHashes[id] != nil { info.noteZoneVersion(id, payload: SharedNotePayload(note)) }
        return MovedCopy(made: made)
    }

    /// A copy that went back into its shared bowl, and the entry of my own made from it here (nil: made before).
    private struct MovedCopy {
        let made: Note?
    }

    /// A save of the note waits to be sent, or is on its way.
    private func hasUnsentSave(_ noteID: UUID, info: SharedBowlInfo) -> Bool {
        guard let engine = engine(for: info.role) else { return false }
        let id = SharedBowlRecords.recordID(.note(noteID), in: SharedBowlRecords.zoneID(info))
        return engine.state.pendingRecordZoneChanges.contains(.saveRecord(id)) || inFlight[Self.flightKey(id)] != nil
    }

    // MARK: - Deleting for good

    /// An entry is about to be deleted for good here (`NoteStore.deletePermanently`). In a shared bowl whose zone does
    /// not have it in Recently Deleted yet, its trashed version is kept and sent before its record is deleted
    /// (`SharedBowlEnding.trashedVersion`), so the others read the deletion as one: gone for the other participants,
    /// in Recently Deleted for the owner and for whoever made it.
    func willDeletePermanently(_ note: Note) {
        guard var info = sharedBowl(of: note), info.endingSince == nil, info.maySend else { return }
        let id = note.id.uuidString
        guard let trashed = SharedBowlEnding.trashedVersion(of: SharedNotePayload(note), zonePrint: info.noteHashes[id]) else { return }
        var deleted = info.deletedNotes ?? [:]
        deleted[id] = trashed
        info.deletedNotes = deleted
        store(info)
        persist()
    }

    private static func forgetDeletion(_ noteID: String, in info: inout SharedBowlInfo) {
        guard info.deletedNotes?[noteID] != nil else { return }
        info.deletedNotes?[noteID] = nil
        if info.deletedNotes?.isEmpty == true { info.deletedNotes = nil }
    }

    // MARK: - Accepting

    /// Someone's invitation was opened (a link in Messages or Mail): the bowl joins the list.
    func accept(_ metadata: CKShare.Metadata) async {
        guard Self.isAvailable else {
            notice = String(localized: "To open bowls others share with you, turn on iCloud Sync in Settings › General.")
            return
        }
        guard let cloud, let sharedEngine else {
            // Opened as soon as iCloud is ready (`start`).
            waitingShares.append(metadata)
            notice = String(localized: "The bowl opens as soon as iCloud is ready.")
            return
        }
        let title = (metadata.share[CKShare.SystemFieldKey.title] as? String) ?? ""
        guard metadata.containerIdentifier == SyncSettings.iCloudContainerIdentifier else {
            notice = String(localized: "This link is not for Porridge (\(metadata.containerIdentifier)).")
            return
        }
        // My own bowl's link: it is in the list already.
        guard metadata.participantRole != .owner else {
            notice = String(localized: "“\(title)” is your own bowl, it is in your list already. To try the invitation, open the link with another Apple Account.")
            return
        }
        do {
            _ = try await cloud.accept(metadata)
            let zoneID = metadata.share.recordID.zoneID
            guard let bowlID = SharedBowlNames.bowlID(fromZoneName: zoneID.zoneName) else {
                notice = String(localized: "The link was accepted, but it does not lead to a bowl (\(zoneID.zoneName)).")
                return
            }
            let bowlHere = ((try? context?.fetchCount(FetchDescriptor<NoteFolder>(predicate: #Predicate { $0.id == bowlID }))) ?? 0) > 0
            let known = bowls[bowlID]
            // New here, or known but deleted or being left here: joined (again) from scratch.
            let fresh = known == nil || known?.endingSince != nil || !bowlHere
            if fresh {
                if known != nil { dropPending(known!) }
                var info = SharedBowlInfo(bowlID: bowlID, role: .participant, zoneOwnerName: zoneID.ownerName, name: title)
                info.people = SharedBowlRecords.people(of: metadata.share)
                info.readOnly = SharedBowlRecords.canEdit(isOwner: false, permission: metadata.participantPermission).map { !$0 }
                    ?? SharedBowlRecords.isReadOnlyForMe(metadata.share)
                bowls[bowlID] = info
                persist()
            }
            try await sharedEngine.fetchChanges()
            if fresh, let info = bowls[bowlID] { try await fetchWholeZone(info) }
            let arrivedFolders = (try? context?.fetch(FetchDescriptor<NoteFolder>(predicate: #Predicate { $0.id == bowlID }))) ?? []
            let arrived = !arrivedFolders.isEmpty
            // Archived here: opening its link again brings it back.
            for folder in arrivedFolders where folder.archivedAt != nil {
                folder.archivedAt = nil
                folder.updatedAt = Date()
            }
            try? context?.save()
            if !arrived {
                notice = String(localized: "“\(title)” was accepted, but the bowl has not arrived from iCloud yet. Open the link again in a moment.")
            } else if fresh {
                notice = String(localized: "“\(title)” was added to your bowls.")
            } else {
                notice = String(localized: "“\(title)” is in your bowls already.")
            }
        } catch {
            notice = String(localized: "The shared bowl could not be opened. \(error.localizedDescription)")
        }
    }

    // MARK: - Looking for changes in the store

    func scanSoon(after delay: Duration = .seconds(2)) {
        guard modelContainer != nil, !bowls.isEmpty else { return }
        scanTask?.cancel()
        scanTask = Task {
            try? await Task.sleep(for: delay)
            // Not while Today's week strip moves (`DayStripMotion`): the scan goes through the store on the main thread.
            await DayStripMotion.shared.waitForRest()
            guard !Task.isCancelled else { return }
            StripDiagnostics.shared.measure(.bowlSharingScan) { scan() }
        }
    }

    /// Works out for every shared bowl what has to be sent (`SharedBowlPlanner`) and hands it to its engine; takes out
    /// of the bowl what the zone dropped once the private sync spoke; and keeps one of every entry that is in the
    /// store twice.
    private func scan() {
        guard let context, !bowls.isEmpty else { return }
        isScanning = true
        defer { isScanning = false }
        retryEndings()
        // A person another device taught too, synced in meanwhile: one again where that is sure (only links change,
        // which are never shared, so nothing is sent for it).
        VoiceProfiles.mergeDuplicates(context: context)
        var notes = (try? context.fetch(FetchDescriptor<Note>())) ?? []
        let folders = (try? context.fetch(FetchDescriptor<NoteFolder>())) ?? []
        var changed = false
        var removed = Set<ObjectIdentifier>()
        for (bowlID, original) in bowls where original.endingSince == nil {
            var info = original
            let key = SharedBowlNames.bowlKey(bowlID)
            let bowlFolders = folders.filter { $0.id == bowlID }
            for extra in SharedBowlMerge.duplicatesToDelete(bowlFolders, token: \.shareCopyToken) {
                Projects.deleteForGood(extra, in: context)
                removed.insert(ObjectIdentifier(extra))
                changed = true
            }
            if info.role == .participant {
                track(&info, notes: notes.filter { !removed.contains(ObjectIdentifier($0)) })
                // A copy I took out of the bowl becomes mine; the copy goes back in.
                for note in notes where !removed.contains(ObjectIdentifier(note)) {
                    guard let moved = forkIfMovedOut(note, info: &info, in: context) else { continue }
                    if let fork = moved.made { notes.append(fork) }
                    changed = true
                }
                // The same entry of my own made on two of my devices: one goes at once, by the rule of the launch.
                for extra in SharedBowlEnding.duplicateForks(info.forks ?? [:], notes: notes.filter { !removed.contains(ObjectIdentifier($0)) }) {
                    NoteStore.deleteForGood(extra, in: context)
                    removed.insert(ObjectIdentifier(extra))
                    changed = true
                }
                if let forks = info.forks {
                    let kept = SharedBowlEnding.watchedForks(forks, now: Date())
                    if kept != forks { info.forks = kept.isEmpty ? nil : kept }
                }
            }
            let inBowl = notes.filter { $0.projectIDs.contains(key) && !removed.contains(ObjectIdentifier($0)) }
            for group in Dictionary(grouping: inBowl, by: \.id).values where group.count > 1 {
                for extra in SharedBowlMerge.duplicatesToDelete(group, token: \.shareCopyToken) {
                    NoteStore.deleteForGood(extra, in: context)
                    removed.insert(ObjectIdentifier(extra))
                    changed = true
                }
            }
            // What the zone dropped leaves the bowl once the private sync brought something newer: a copy of a bowl
            // shared with me goes, everything else goes to the inbox (`SharedBowlEnding.removal`). Its last change
            // stays, so a move another of my devices made (and that is still on its way) wins.
            var doomed: [Note] = []
            for id in SharedBowlMerge.dueRemovals(info.pendingRemovals, lastImport: lastImport) {
                info.pendingRemovals[id] = nil
                guard info.noteHashes[id] == nil else { continue }
                for note in inBowl where note.id.uuidString == id && !removed.contains(ObjectIdentifier(note)) {
                    let removal = SharedBowlEnding.removal(
                        role: info.role, isCopy: note.shareCopyToken != nil, isInBowl: note.projectIDs.contains(key),
                        isTrashed: note.deletedAt != nil
                    )
                    switch removal {
                    case .deleteCopy:
                        doomed.append(note)
                        removed.insert(ObjectIdentifier(note))
                        info.copiedNotes?.remove(id)
                    case .moveToInbox:
                        note.projectIDs.removeAll { $0 == key }
                        changed = true
                    case .keepInTrash, .none:
                        // Deleted for good by someone: it stays in Recently Deleted here, out of the zone
                        // (`SharedBowlEnding.staysOutOfTheZone`), and goes after the usual days.
                        break
                    }
                }
            }
            if !doomed.isEmpty {
                deleteCopies(doomed, in: context)
                changed = true
            }
            notes.removeAll { removed.contains(ObjectIdentifier($0)) }
            // What was saved here is a change of mine, whatever its date (`SharedBowlInfo.localEdits`).
            let present = Set(inBowl.filter { !removed.contains(ObjectIdentifier($0)) }.map(\.id.uuidString))
            for note in inBowl where savedHere.contains(note.id) && present.contains(note.id.uuidString) {
                info.noteLocalEdit(note.id.uuidString, print: fingerprints.print(of: note))
            }
            if let edits = info.localEdits {
                let kept = edits.filter { present.contains($0.key) }
                if kept != edits { info.localEdits = kept.isEmpty ? nil : kept }
            }
            let folder = bowlFolders.first { !removed.contains(ObjectIdentifier($0)) }
            if let folder, info.name != folder.name { info.name = folder.name }
            // iCloud sync off: nothing to send.
            guard isOnline else {
                store(info)
                continue
            }
            // Nothing may be sent from here: a copy that differs from the zone takes the zone's version again.
            for noteID in SharedBowlPlanner.deviations(bowlID: bowlID, info: info, notes: notes, fingerprint: fingerprints.print) {
                refetch(SharedBowlRecords.recordID(.note(noteID), in: SharedBowlRecords.zoneID(info)), scope: info.role == .owner ? .private : .shared)
            }
            // A change made here that is dated before the zone's version (the other device's clock is ahead): dated
            // just after it, so it goes out and the others take it as the later change.
            if info.maySend {
                for note in inBowl where present.contains(note.id.uuidString) {
                    let id = note.id.uuidString
                    guard let zoneDate = info.noteDates?[id], SharedBowlMerge.isStale(note.updatedAt, zoneUpdatedAt: zoneDate),
                          info.isLocalEdit(id, print: fingerprints.print(of: note)) else { continue }
                    note.updatedAt = SharedBowlMerge.dateAfter(zoneDate)
                    info.noteLocalEdit(id, print: fingerprints.print(of: note))
                    changed = true
                }
            }
            // The bowl is not in the store (yet, on a device the private sync has not reached): nothing is sent.
            if let folder {
                let kinds = Self.fileKinds(notes.filter { $0.projectIDs.contains(key) })
                let plan = SharedBowlPlanner.plan(
                    bowlID: bowlID, bowlName: folder.name, info: info, notes: notes, fingerprint: fingerprints.print
                ) { name in
                    AudioStore.exists(name, kind: kinds[name] ?? .recording)
                }
                if !plan.fileOwners.isEmpty {
                    info.fileOwners = (info.fileOwners ?? [:]).merging(plan.fileOwners) { _, new in new }
                }
                enqueue(plan, info: info)
                // Older here than in the zone: the zone's version is fetched and taken again.
                for noteID in plan.noteRefreshes {
                    refetch(SharedBowlRecords.recordID(.note(noteID), in: SharedBowlRecords.zoneID(info)), scope: info.role == .owner ? .private : .shared)
                }
                for name in plan.filesToDownload where !downloading.contains(name) && AudioStore.isInCloud(name, kind: kinds[name] ?? .recording) {
                    downloading.insert(name)
                    let kind = kinds[name] ?? .recording
                    Task {
                        _ = try? await AudioStore.download(name, kind: kind)
                        downloading.remove(name)
                        scanSoon()
                    }
                }
            }
            store(info)
        }
        fingerprints.endScan()
        savedHere = []
        if changed { try? context.save() }
        persist()
    }

    /// The copies of a bowl shared with me (`SharedBowlInfo.copiedNotes`), kept up to date: every copy in the bowl
    /// and every copy of a note the zone has (also in the state of earlier versions, which did not keep them). Ids
    /// that are neither here nor in the zone any more are dropped.
    private func track(_ info: inout SharedBowlInfo, notes: [Note]) {
        let key = SharedBowlNames.bowlKey(info.bowlID)
        var tracked = info.copiedNotes ?? []
        var copies = Set<String>()
        var present = Set<String>()
        for note in notes {
            let id = note.id.uuidString
            present.insert(id)
            guard note.shareCopyToken != nil else { continue }
            copies.insert(id)
            if note.projectIDs.contains(key) { tracked.insert(id) }
        }
        tracked.formUnion(info.noteHashes.keys.filter { copies.contains($0) })
        tracked = tracked.filter { present.contains($0) || info.noteHashes[$0] != nil || info.pendingRemovals[$0] != nil }
        if info.copiedNotes != tracked { info.copiedNotes = tracked }
    }

    /// Which store folder each file of the notes is in.
    private static func fileKinds(_ notes: [Note]) -> [String: StoredFileKind] {
        var kinds: [String: StoredFileKind] = [:]
        for note in notes {
            for name in [note.audioFileName, note.pendingAudioFileName].compactMap({ $0 }) + note.audioFileNames { kinds[name] = .recording }
            for attachment in note.attachments { kinds[attachment.fileName] = .attachment }
        }
        return kinds
    }

    private func enqueue(_ plan: SharedBowlOutgoing, info: SharedBowlInfo) {
        guard !plan.isEmpty, let engine = engine(for: info.role) else { return }
        let zoneID = SharedBowlRecords.zoneID(info)
        func id(_ kind: SharedBowlNames.RecordKind) -> CKRecord.ID { SharedBowlRecords.recordID(kind, in: zoneID) }
        var changes: [CKSyncEngine.PendingRecordZoneChange] = []
        if plan.saveBowl { changes.append(.saveRecord(id(.bowl))) }
        changes += plan.noteSaves.map { .saveRecord(id(.note($0))) }
        changes += plan.fileSaves.map { .saveRecord(id(.file($0))) }
        changes += plan.noteDeletes.map { .deleteRecord(id(.note($0))) }
        changes += plan.fileDeletes.map { .deleteRecord(id(.file($0))) }
        let pending = Set(engine.state.pendingRecordZoneChanges)
        let new = changes.filter { change in
            guard !pending.contains(change) else { return false }
            if case .saveRecord(let id) = change { return inFlight[Self.flightKey(id)] == nil }
            return true
        }
        if !new.isEmpty { engine.state.add(pendingRecordZoneChanges: new) }
    }

    private static func flightKey(_ id: CKRecord.ID) -> String {
        "\(id.zoneID.ownerName)/\(id.zoneID.zoneName)/\(id.recordName)"
    }

    // MARK: - Sending

    /// The record to send for a pending save, made from the store as it is now; nil when there is nothing to send
    /// (the note left the bowl, a file is not readable here), and the pending save is dropped.
    func record(for id: CKRecord.ID) -> CKRecord? {
        guard let record = makeRecord(for: id) else {
            let engines = [privateEngine, sharedEngine].compactMap { $0 }
            Task { @MainActor in engines.forEach { $0.state.remove(pendingRecordZoneChanges: [.saveRecord(id)]) } }
            return nil
        }
        return record
    }

    private func makeRecord(for id: CKRecord.ID) -> CKRecord? {
        guard let context, let bowlID = SharedBowlNames.bowlID(fromZoneName: id.zoneID.zoneName), let info = bowls[bowlID],
              info.endingSince == nil, info.maySend, let kind = SharedBowlNames.kind(ofRecordName: id.recordName) else { return nil }
        let key = SharedBowlNames.bowlKey(bowlID)
        let record = SharedBowlRecords.base(kind, id: id, systemFields: info.systemFields[id.recordName])
        switch kind {
        case .bowl:
            guard let folder = (try? context.fetch(FetchDescriptor<NoteFolder>(predicate: #Predicate { $0.id == bowlID })))?.first else { return nil }
            SharedBowlRecords.fillBowl(record, bowlID: bowlID, name: folder.name)
            inFlight[Self.flightKey(id)] = SharedBowlNames.bowlFingerprint(name: folder.name)
        case .note(let noteID):
            let matches = (try? context.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.id == noteID }))) ?? []
            let payload: SharedNotePayload
            if let note = matches.first(where: { $0.projectIDs.contains(key) }) {
                guard SharedBowlPlanner.isSendable(note) else { return nil }
                // An earlier state brought back by the private sync since the save was planned: not sent over the
                // zone's newer version, which the next scan takes again.
                if SharedBowlMerge.isStale(note.updatedAt, zoneUpdatedAt: info.noteDates?[noteID.uuidString]),
                   !info.isLocalEdit(noteID.uuidString, print: SharedNotePayload(note).fingerprint) {
                    scanSoon()
                    return nil
                }
                payload = SharedNotePayload(note)
            } else if matches.isEmpty, let trashed = info.deletedNotes?[noteID.uuidString] {
                // Deleted for good here: its trashed version goes first, then the record (`SharedBowlPlanner`).
                payload = trashed
            } else {
                return nil
            }
            guard let written = SharedBowlRecords.fillNote(record, payload: payload, temporaryDirectory: temporaryDirectory) else { return nil }
            inFlight[Self.flightKey(id)] = written
            inFlightBases[Self.flightKey(id)] = SharedNoteBase(payload)
        case .file(let name):
            let notes = ((try? context.fetch(FetchDescriptor<Note>())) ?? []).filter { $0.projectIDs.contains(key) }
            let kind = Self.fileKinds(notes)[name] ?? .recording
            let url: URL
            switch AudioStore.state(of: name, kind: kind) {
            case .local(let found), .downloaded(let found): url = found
            default: return nil
            }
            SharedBowlRecords.fillFile(record, fileName: name, kind: kind, url: url)
        }
        return record
    }

    // MARK: - Events of the engines

    func handle(_ event: CKSyncEngine.Event, scope: CKDatabase.Scope, from engine: CKSyncEngine) {
        guard isCurrent(engine, scope: scope) else { return }
        switch event {
        case .stateUpdate(let update):
            if scope == .private { engineStates.private = update.stateSerialization } else { engineStates.shared = update.stateSerialization }
            persist()
        case .accountChange(let change):
            accountChanged(change)
        case .fetchedDatabaseChanges(let changes):
            databaseChanged(changes, scope: scope)
        case .fetchedRecordZoneChanges(let changes):
            apply(changes, scope: scope)
        case .sentRecordZoneChanges(let sent):
            handleSent(sent, scope: scope)
        case .didFetchRecordZoneChanges(let fetched):
            if fetched.error == nil { startWatching(fetched.zoneID) }
        case .didFetchChanges:
            scanSoon()
        default:
            break
        }
    }

    /// Signed out or another account: what this device knew of shares was the other account's. It is forgotten. The
    /// copies of bowls shared with that account go as when the share ends (what I made myself goes to the inbox);
    /// my own bowls, shared or not, and every original stay as they are. Signed in again, the shares come back from
    /// the server and with them the copies.
    private func accountChanged(_ change: CKSyncEngine.Event.AccountChange) {
        switch change.changeType {
        case .signIn:
            break
        case .signOut, .switchAccounts:
            for info in bowls.values where info.role == .participant {
                removeLocalCopy(info)
            }
            bowls = [:]
            inFlight = [:]
            inFlightBases = [:]
            engineStates = (nil, nil)
            makeEngines()
            persist()
        @unknown default:
            break
        }
    }

    /// The only places a share becomes known here are this one (a zone of mine, or one accepted on another of my
    /// devices) and `accept`.
    private func databaseChanged(_ changes: CKSyncEngine.Event.FetchedDatabaseChanges, scope: CKDatabase.Scope) {
        var learned = false
        for modification in changes.modifications {
            let zoneID = modification.zoneID
            guard let bowlID = SharedBowlNames.bowlID(fromZoneName: zoneID.zoneName), bowls[bowlID] == nil else { continue }
            store(SharedBowlInfo(bowlID: bowlID, role: scope == .private ? .owner : .participant, zoneOwnerName: zoneID.ownerName))
            learned = true
        }
        for deletion in changes.deletions {
            guard let bowlID = SharedBowlNames.bowlID(fromZoneName: deletion.zoneID.zoneName), let info = bowls[bowlID],
                  (scope == .private) == (info.role == .owner) else { continue }
            // Stopped on another of my devices, or the owner stopped sharing, or I left on another device.
            end(info)
        }
        persist()
        if learned { Task { await refreshPeople() } }
    }

    /// The zone's first fetch is done: from now on what others add or change counts as new here.
    private func startWatching(_ zoneID: CKRecordZone.ID) {
        guard var info = followed(zoneID), info.watchingSince == nil else { return }
        info.watchingSince = Date()
        store(info)
        persist()
    }

    /// The bowl a record of a zone belongs to, if this device follows that share (and it is not ending).
    private func followed(_ zoneID: CKRecordZone.ID) -> SharedBowlInfo? {
        guard let bowlID = SharedBowlNames.bowlID(fromZoneName: zoneID.zoneName), let info = bowls[bowlID],
              info.endingSince == nil, info.zoneOwnerName == zoneID.ownerName else { return nil }
        return info
    }

    private func apply(_ changes: CKSyncEngine.Event.FetchedRecordZoneChanges, scope: CKDatabase.Scope) {
        guard let context else { return }
        for modification in changes.modifications {
            applyRecord(modification.record, in: context)
        }
        for deletion in changes.deletions {
            guard var info = followed(deletion.recordID.zoneID) else { continue }
            recordWasDeleted(deletion.recordID, info: &info, in: context)
            store(info)
        }
        try? context.save()
        persist()
    }

    private func applyRecord(_ record: CKRecord, in context: ModelContext) {
        guard var info = followed(record.recordID.zoneID) else { return }
        if let share = record as? CKShare {
            // Someone joined or left, or the owner changed what I may do.
            take(share, for: info.bowlID)
            return
        }
        guard let kind = SharedBowlNames.kind(ofRecordName: record.recordID.recordName) else { return }
        var taken = true
        switch kind {
        case .bowl: applyBowl(record, info: &info, in: context)
        case .note(let id): taken = applyNote(record, id: id, info: &info, in: context)
        case .file(let name): applyFile(record, name: name, info: &info)
        }
        // A record that could not be read keeps the old system fields: a change sent on top of it would replace
        // what it holds without anyone having seen it.
        if taken { info.systemFields[record.recordID.recordName] = SharedBowlRecords.systemFields(of: record) }
        store(info)
    }

    /// Everything in a shared bowl's zone, from the start. The engine only brings what changed since its last
    /// fetch, so a bowl that was deleted here and joined again would otherwise stay empty (or missing).
    private func fetchWholeZone(_ info: SharedBowlInfo) async throws {
        guard let database = database(for: info.role), let context else { return }
        let zoneID = SharedBowlRecords.zoneID(info)
        var token: CKServerChangeToken?
        var more = true
        while more {
            let page = try await database.recordZoneChanges(inZoneWith: zoneID, since: token)
            for (_, result) in page.modificationResultsByID {
                if case .success(let modification) = result { applyRecord(modification.record, in: context) }
            }
            token = page.changeToken
            more = page.moreComing
        }
        try? context.save()
        persist()
    }

    /// A record left the zone (someone deleted it): what this device knew of it goes; a note still in the bowl here
    /// waits to be taken out (`scan`: a copy of a bowl shared with me is deleted, anything else goes to the inbox, or
    /// stays in Recently Deleted when it was there: deleted for good by someone, `SharedBowlEnding.removal`).
    /// A copy I had taken out of the bowl here a moment ago becomes mine first.
    private func recordWasDeleted(_ id: CKRecord.ID, info: inout SharedBowlInfo, in context: ModelContext) {
        guard let kind = SharedBowlNames.kind(ofRecordName: id.recordName) else { return }
        info.systemFields[id.recordName] = nil
        switch kind {
        case .note(let noteID):
            let key = noteID.uuidString
            let local = (try? context.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.id == noteID }))) ?? []
            for copy in local where copy.shareCopyToken != nil { forkIfMovedOut(copy, info: &info, in: context) }
            info.forgetZoneVersion(key)
            info.unreadNotes?.remove(key)
            Self.forgetDeletion(key, in: &info)
            SharedBowlActivity.seen(key, in: &info)
            let bowlKey = SharedBowlNames.bowlKey(info.bowlID)
            if local.contains(where: { $0.projectIDs.contains(bowlKey) }) { info.pendingRemovals[key] = Date() }
        case .file(let name):
            info.fileNames.remove(name)
            info.fileOwners?[name] = nil
        case .bowl:
            info.bowlHash = nil
        }
    }

    private func applyBowl(_ record: CKRecord, info: inout SharedBowlInfo, in context: ModelContext) {
        let name = SharedBowlRecords.bowlName(of: record)
        let bowlID = info.bowlID
        let folders = (try? context.fetch(FetchDescriptor<NoteFolder>(predicate: #Predicate { $0.id == bowlID }))) ?? []
        let hadHash = info.bowlHash
        info.bowlHash = SharedBowlNames.bowlFingerprint(name: name)
        if !name.isEmpty { info.name = name }
        if folders.isEmpty {
            // The owner's own bowl comes through the private sync, never as a copy.
            guard info.role == .participant else { return }
            let folder = NoteFolder(name: name.isEmpty ? String(localized: "Shared Bowl") : name)
            folder.id = bowlID
            folder.shareCopyToken = UUID().uuidString
            context.insert(folder)
            return
        }
        for folder in folders where !name.isEmpty && folder.name != name {
            // Renamed here and not sent yet: the name here stays (and is sent).
            if let hadHash, SharedBowlNames.bowlFingerprint(name: folder.name) != hadHash { continue }
            folder.name = name
            folder.updatedAt = Date()
        }
    }

    /// Writes a note of the zone into the store. Returns false when its record could not be read (then nothing of
    /// it is known here, and no file leaves the zone until it is).
    @discardableResult
    private func applyNote(_ record: CKRecord, id: UUID, info: inout SharedBowlInfo, in context: ModelContext) -> Bool {
        let key = id.uuidString
        guard let payload = SharedBowlRecords.payload(of: record), payload.id == id else {
            info.unreadNotes = (info.unreadNotes ?? []).union([key])
            return false
        }
        info.unreadNotes?.remove(key)
        if info.unreadNotes?.isEmpty == true { info.unreadNotes = nil }
        if info.deletedNotes?[key] != nil {
            // Deleted for good here and on its way out of the zone: what comes in does not bring it back. Its
            // trashed version goes on top of this one (`SharedBowlPlanner`), then the record.
            info.noteZoneVersion(key, payload: payload)
            info.pendingRemovals[key] = nil
            return true
        }
        let bowlKey = SharedBowlNames.bowlKey(info.bowlID)
        var matches = (try? context.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.id == id }))) ?? []
        for extra in SharedBowlMerge.duplicatesToDelete(matches, token: \.shareCopyToken) {
            NoteStore.deleteForGood(extra, in: context)
            matches.removeAll { $0 === extra }
        }
        let local = matches.first
        if info.role == .participant, let local, local.shareCopyToken != nil {
            info.copiedNotes = (info.copiedNotes ?? []).union([key])
            // Taken out of the bowl here and not made mine yet (`scan`): made mine first, so what comes in does not
            // pull it back or get overwritten by it.
            forkIfMovedOut(local, info: &info, in: context)
        }
        let createdByMe = record.creatorUserRecordID.map { $0.recordName == CKCurrentUserDefaultName } ?? true
        let decision = SharedBowlMerge.decide(
            local: local, isInBowl: local?.projectIDs.contains(bowlKey) ?? false, lastSynced: info.noteHashes[key],
            incoming: payload, mayInsert: SharedBowlMerge.mayInsert(role: info.role, createdByMe: createdByMe),
            maySend: info.maySend, base: info.base(of: key), zoneUpdatedAt: info.noteDates?[key],
            isLocalEdit: { [savedHere] print in info.isLocalEdit(key, print: print) || savedHere.contains(id) },
            baseText: { [baseTexts, bowlID = info.bowlID] base in baseTexts?.text(bowlID: bowlID, noteID: key, base: base) }
        )
        switch decision {
        case .insert:
            let note = Note()
            payload.apply(to: note, bowlKey: bowlKey)
            note.shareCopyToken = UUID().uuidString
            context.insert(note)
            if info.role == .participant { info.copiedNotes = (info.copiedNotes ?? []).union([key]) }
            linkSpeakers(of: note, previous: [], in: context)
        case .apply:
            if let local, SharedNotePayload(local).fingerprint != payload.fingerprint || local.projectIDs != [bowlKey] {
                let previous = local.speakers
                payload.apply(to: local, bowlKey: bowlKey)
                linkSpeakers(of: local, previous: previous, in: context)
            }
        case .merged(let merged):
            // Both changed it: the merge replaces the version here and goes to the zone (`scan`).
            if let local {
                let previous = local.speakers
                merged.apply(to: local, bowlKey: bowlKey)
                linkSpeakers(of: local, previous: previous, in: context)
            }
        case .keepLocal, .keepOut:
            break
        case .skip:
            // Not here (yet): nothing is known of it here, so nothing is sent or deleted for it.
            return true
        }
        // Someone else added or changed it: shown with the entry until it is opened here.
        let modifiedBy = record.lastModifiedUserRecordID?.recordName
        if let modifiedBy, let kind = SharedBowlActivity.change(
            modifiedBy: modifiedBy, lastSynced: info.noteHashes[key], incoming: payload.fingerprint, applied: decision != .keepOut, info: info
        ) {
            SharedBowlActivity.note(kind, noteID: key, by: modifiedBy, at: Date(), in: &info)
        }
        info.noteZoneVersion(key, payload: payload)
        info.pendingRemovals[key] = nil
        if !payload.fileNames.isEmpty {
            var owners = info.fileOwners ?? [:]
            for file in payload.fileNames { owners[file] = key }
            info.fileOwners = owners
        }
        return true
    }

    /// The speakers of a meeting that came in: linked to the people known here (shared meetings carry no links).
    private func linkSpeakers(of note: Note, previous: [Speaker], in context: ModelContext) {
        guard note.speakersData != nil else { return }
        let profiles = (try? context.fetch(FetchDescriptor<VoiceProfile>())) ?? []
        let speakers = note.speakers
        let linked = VoiceProfiles.link(speakers, previous: previous, profiles: profiles)
        if linked != speakers { note.speakers = linked }
    }

    private func applyFile(_ record: CKRecord, name: String, info: inout SharedBowlInfo) {
        let kind = SharedBowlRecords.fileKind(of: record)
        if !AudioStore.isObtainable(name, kind: kind), let source = SharedBowlRecords.fileURL(of: record) {
            try? FileManager.default.copyItem(at: source, to: AudioStore.localURL(for: name))
        }
        info.fileNames.insert(name)
    }

    private func handleSent(_ sent: CKSyncEngine.Event.SentRecordZoneChanges, scope: CKDatabase.Scope) {
        guard let context else { return }
        var again: [CKSyncEngine.PendingRecordZoneChange] = []
        for record in sent.savedRecords {
            let id = record.recordID
            let sentPrint = inFlight.removeValue(forKey: Self.flightKey(id))
            guard var info = followed(id.zoneID), let kind = SharedBowlNames.kind(ofRecordName: id.recordName) else { continue }
            info.systemFields[id.recordName] = SharedBowlRecords.systemFields(of: record)
            switch kind {
            case .bowl: if let sentPrint { info.bowlHash = sentPrint }
            case .note(let noteID):
                let sentBase = inFlightBases.removeValue(forKey: Self.flightKey(id))
                if let sentPrint {
                    info.noteZoneVersion(
                        noteID.uuidString, print: sentPrint, updatedAt: record[SharedBowlRecords.Field.updatedAt] as? Date,
                        base: sentBase?.print == sentPrint ? sentBase : nil
                    )
                }
            case .file(let name): info.fileNames.insert(name)
            }
            store(info)
        }
        for failure in sent.failedRecordSaves {
            let id = failure.record.recordID
            inFlight[Self.flightKey(id)] = nil
            inFlightBases[Self.flightKey(id)] = nil
            guard var info = followed(id.zoneID), let kind = SharedBowlNames.kind(ofRecordName: id.recordName) else {
                if failure.error.code == .zoneNotFound || failure.error.code == .userDeletedZone,
                   let bowlID = SharedBowlNames.bowlID(fromZoneName: id.zoneID.zoneName), let info = bowls[bowlID], info.endingSince == nil {
                    end(info)
                }
                continue
            }
            switch failure.error.code {
            case .serverRecordChanged:
                // Someone else changed it first: the two are merged field by field against the version this device
                // knew, the later change winning where both changed the same (`SharedBowlMerge.decide`).
                guard let server = failure.error.serverRecord else { break }
                switch kind {
                case .bowl:
                    applyBowl(server, info: &info, in: context)
                    info.systemFields[id.recordName] = SharedBowlRecords.systemFields(of: server)
                    let bowlID = info.bowlID
                    let folder = (try? context.fetch(FetchDescriptor<NoteFolder>(predicate: #Predicate { $0.id == bowlID })))?.first
                    if let folder, SharedBowlNames.bowlFingerprint(name: folder.name) != info.bowlHash { again.append(.saveRecord(id)) }
                case .note(let noteID):
                    if applyNote(server, id: noteID, info: &info, in: context) {
                        info.systemFields[id.recordName] = SharedBowlRecords.systemFields(of: server)
                        // The change here stayed (the later one, or merged with the server's): it goes on top of it.
                        if localDiffers(noteID, from: info, in: context) { again.append(.saveRecord(id)) }
                    } else {
                        // The server's version is in a file the error did not bring: it is fetched whole first.
                        refetch(id, scope: scope)
                    }
                case .file(let name):
                    info.fileNames.insert(name)
                    info.systemFields[id.recordName] = SharedBowlRecords.systemFields(of: server)
                }
            case .zoneNotFound, .userDeletedZone:
                end(info)
                continue
            case .permissionFailure:
                // The server says I may not change the bowl (the owner made it "Can view"): nothing more is sent.
                refused(&info)
            case .unknownItem:
                // Deleted on the server meanwhile: that is someone's removal, not something to bring back.
                switch kind {
                case .bowl:
                    info.systemFields[id.recordName] = nil
                    again.append(.saveRecord(id))
                case .note, .file:
                    recordWasDeleted(id, info: &info, in: context)
                }
            default:
                // Passing failures (network, busy server, rate limits) are tried again by the engine itself.
                print("[sharing] could not save \(id.recordName): \(failure.error)")
            }
            store(info)
        }
        let deleted = sent.deletedRecordIDs + sent.failedRecordDeletes.filter { $0.value.code == .unknownItem }.map(\.key)
        for id in deleted {
            guard var info = followed(id.zoneID), let kind = SharedBowlNames.kind(ofRecordName: id.recordName) else { continue }
            info.systemFields[id.recordName] = nil
            switch kind {
            case .note(let noteID):
                info.forgetZoneVersion(noteID.uuidString)
                Self.forgetDeletion(noteID.uuidString, in: &info)
                SharedBowlActivity.seen(noteID.uuidString, in: &info)
            case .file(let name):
                info.fileNames.remove(name)
                info.fileOwners?[name] = nil
            case .bowl: break
            }
            store(info)
        }
        for (id, error) in sent.failedRecordDeletes where [.zoneNotFound, .userDeletedZone].contains(error.code) {
            if let info = followed(id.zoneID) { end(info) }
        }
        for (id, error) in sent.failedRecordDeletes where error.code == .permissionFailure {
            guard var info = followed(id.zoneID) else { continue }
            refused(&info)
            store(info)
        }
        if !again.isEmpty { engine(for: scope)?.state.add(pendingRecordZoneChanges: again) }
        try? context.save()
        persist()
        // Changes made while their record was on its way were skipped then: they go now.
        scanSoon()
    }

    /// A change of a bowl shared with me was refused: I may only see it. What waits to be sent is dropped (it stays
    /// here); the share's next word on it (`take`) can allow it again.
    private func refused(_ info: inout SharedBowlInfo) {
        guard info.role == .participant, info.readOnly != true else { return }
        info.readOnly = true
        dropPending(info)
    }

    private func localDiffers(_ noteID: UUID, from info: SharedBowlInfo, in context: ModelContext) -> Bool {
        let key = SharedBowlNames.bowlKey(info.bowlID)
        let local = (try? context.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.id == noteID })))?.first { $0.projectIDs.contains(key) }
        guard let local else { return false }
        return SharedNotePayload(local).fingerprint != info.noteHashes[noteID.uuidString]
    }

    /// Fetches a record whole (with its files) to settle a conflict, then merges it like a fetched change.
    private func refetch(_ id: CKRecord.ID, scope: CKDatabase.Scope) {
        let key = Self.flightKey(id)
        guard !refetching.contains(key), let database = engine(for: scope)?.database else { return }
        refetching.insert(key)
        Task {
            defer { refetching.remove(key) }
            guard let record = try? await database.record(for: id), let context,
                  var info = followed(id.zoneID), case .note(let noteID)? = SharedBowlNames.kind(ofRecordName: id.recordName) else { return }
            guard applyNote(record, id: noteID, info: &info, in: context) else { return }
            info.systemFields[id.recordName] = SharedBowlRecords.systemFields(of: record)
            if localDiffers(noteID, from: info, in: context) { engine(for: scope)?.state.add(pendingRecordZoneChanges: [.saveRecord(id)]) }
            store(info)
            try? context.save()
            persist()
        }
    }

    // MARK: - Saving what this device knows

    private func persist() {
        guard let store else { return }
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            baseTexts?.update(Array(bowls.values))
            let saved = SharedBowlStore.Saved(
                bowls: bowls.values.sorted { $0.bowlID.uuidString < $1.bowlID.uuidString },
                privateEngine: engineStates.private, sharedEngine: engineStates.shared
            )
            store.save(saved)
        }
    }
}

/// Hands the events of a sync engine to `BowlSharing`, on the main actor. Events of an engine that was replaced
/// (after an account change) are dropped there.
final class SharingEngineDelegate: CKSyncEngineDelegate, @unchecked Sendable {
    let scope: CKDatabase.Scope

    init(scope: CKDatabase.Scope) {
        self.scope = scope
    }

    func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        let scope = scope
        await MainActor.run { BowlSharing.shared.handle(event, scope: scope, from: syncEngine) }
    }

    func nextRecordZoneChangeBatch(_ context: CKSyncEngine.SendChangesContext, syncEngine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        let scope = scope
        guard await MainActor.run(body: { BowlSharing.shared.isCurrent(syncEngine, scope: scope) }) else { return nil }
        // A bowl I may only see sends nothing, whatever is still pending for it.
        let blocked = await MainActor.run { BowlSharing.shared.zonesNotToSend() }
        let pending = syncEngine.state.pendingRecordZoneChanges.filter { change in
            guard context.options.scope.contains(change) else { return false }
            switch change {
            case .saveRecord(let id), .deleteRecord(let id):
                return !blocked.contains(SharedBowlNames.zoneKey(zoneName: id.zoneID.zoneName, ownerName: id.zoneID.ownerName))
            @unknown default:
                return true
            }
        }
        guard !pending.isEmpty else { return nil }
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: pending) { id in
            await MainActor.run { BowlSharing.shared.record(for: id) }
        }
    }

    /// The private database holds SwiftData's zone too: its records are never fetched here.
    func nextFetchChangesOptions(_ context: CKSyncEngine.FetchChangesContext, syncEngine: CKSyncEngine) async -> CKSyncEngine.FetchChangesOptions {
        var options = context.options
        if scope == .private, options.scope == .all {
            options.scope = .allExcluding([CKRecordZone.ID(zoneName: SharedBowlRecords.coreDataZoneName, ownerName: CKCurrentUserDefaultName)])
        }
        return options
    }
}
