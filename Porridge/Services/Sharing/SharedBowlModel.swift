import CryptoKit
import Foundation

// Sharing a bowl with other iCloud users. SwiftData's CloudKit sync has no sharing, so a shared bowl gets a second,
// small layer next to it (`BowlSharing`): its own record zone in the owner's private database ("Bowl-<id>"), shared as
// a whole with a zone-wide `CKShare`. The bowl and its entries are copied into that zone as records of their own
// (`SharedBowl`, `SharedNote`, `SharedFile`) and back out of it into the store of each person. Everything else (the
// other bowls, the inbox, the chats) stays in the private SwiftData sync as before; nothing in it is moved.
//
// This file holds what needs no network: the names of zones and records, a note as the payload of its record,
// what each device knows about a shared bowl, what has to be sent, and how what comes in is merged. How a share
// ends and what happens to the copies then is in `SharedBowlEnding.swift`.

/// Names of the shared zones and of the records in them.
enum SharedBowlNames {
    static let zonePrefix = "Bowl-"
    static let bowlRecordType = "SharedBowl"
    static let noteRecordType = "SharedNote"
    static let fileRecordType = "SharedFile"
    /// The one bowl record of a zone.
    static let bowlRecordName = "bowl"
    static let notePrefix = "note-"
    static let filePrefix = "file-"

    /// The zone of the bowl with this id.
    static func zoneName(for bowlID: UUID) -> String { zonePrefix + bowlID.uuidString }

    /// The bowl whose zone this is; nil for any other zone (the SwiftData zone among them).
    static func bowlID(fromZoneName name: String) -> UUID? {
        guard name.hasPrefix(zonePrefix) else { return nil }
        return UUID(uuidString: String(name.dropFirst(zonePrefix.count)))
    }

    static func noteRecordName(_ id: UUID) -> String { notePrefix + id.uuidString }

    /// Files are named by the store (`AudioStore`), a plain name and never a path; the record is named after it.
    static func fileRecordName(_ fileName: String) -> String { filePrefix + fileName }

    enum RecordKind: Equatable {
        case bowl
        case note(UUID)
        case file(String)
    }

    /// What a record of a shared zone is, by its name; nil for a name of no record of ours (the share, for one).
    static func kind(ofRecordName name: String) -> RecordKind? {
        if name == bowlRecordName { return .bowl }
        if name.hasPrefix(notePrefix) {
            return UUID(uuidString: String(name.dropFirst(notePrefix.count))).map(RecordKind.note)
        }
        if name.hasPrefix(filePrefix) {
            let file = String(name.dropFirst(filePrefix.count))
            return FileLocations.isPlainName(file) ? .file(file) : nil
        }
        return nil
    }

    /// The key of the bowl in `Note.projectIDs`: the same on every device and for every person, as the bowl keeps its
    /// id when it is shared.
    static func bowlKey(_ bowlID: UUID) -> String { bowlID.uuidString }

    /// A zone told apart from every other: its owner and its name.
    static func zoneKey(zoneName: String, ownerName: String) -> String { ownerName + "/" + zoneName }
}

/// A note as the payload of its `SharedNote` record: everything the other person needs to see and change it.
/// Not in it: which bowl it is in (the zone says that), the suggested bowls, and whether it is pinned (each person's own);
/// nor what belongs to one person's devices: the name of the microphone or device a recording was made with
/// (`inputName`) and the link of a to-do to a task of their Reminders or CalDAV account (the `@task` mark). Both stay
/// on the entry here, are never sent and are never taken from what comes in (`private`); the payload stays version 1,
/// which earlier builds read as before (both fields are optional there).
/// Encoded with sorted keys, so the same note is the same bytes on every device (`fingerprint` compares them).
struct SharedNotePayload: Codable, Equatable {
    /// Raised when the payload changes in a way older versions cannot read.
    static let currentVersion = 1

    var version: Int = SharedNotePayload.currentVersion
    var id: UUID
    var title: String
    var text: String
    var createdAt: Date
    var updatedAt: Date
    var statusRaw: String
    var errorMessage: String?
    var audioFileNames: [String]
    var deletedAt: Date?
    var url: String?
    var pageText: String?
    var labels: [String]
    var summary: String?
    var summaryModel: String?
    var summarizedAt: Date?
    var titleIsCustom: Bool
    var duration: Double
    var inputName: String?
    var channelCount: Int
    var speakerModeRaw: String
    var audioFileName: String?
    var speakersData: Data?
    var segmentsData: Data?
    var sourceRaw: String
    var attachmentsData: Data?
    var filedAt: Date?
    var todoStateRaw: String?
    var todoDoneAt: Date?
    var todoSourceID: String?
    var todoDueDay: String?
    var todoSuggestionsRaw: String?

    init(_ note: Note) {
        id = note.id
        title = note.title
        text = note.text
        createdAt = note.createdAt
        updatedAt = note.updatedAt
        statusRaw = note.statusRaw
        errorMessage = note.errorMessage
        audioFileNames = note.audioFileNames
        deletedAt = note.deletedAt
        url = note.url
        pageText = note.pageText
        labels = note.labels
        summary = note.summary
        summaryModel = note.summaryModel
        summarizedAt = note.summarizedAt
        titleIsCustom = note.titleIsCustom
        duration = note.duration
        inputName = nil
        channelCount = note.channelCount
        speakerModeRaw = note.speakerModeRaw
        audioFileName = note.audioFileName
        speakersData = Self.sharedSpeakers(note.speakersData)
        segmentsData = note.segmentsData
        sourceRaw = note.sourceRaw
        attachmentsData = note.attachmentsData
        filedAt = note.filedAt
        todoStateRaw = note.todoStateRaw
        todoDoneAt = note.todoDoneAt
        todoSourceID = note.todoSourceID
        todoDueDay = note.todoDueDay
        todoSuggestionsRaw = Self.sharedMarks(note.todoSuggestionsRaw)
    }

    /// The marks of an entry as they are shared: without the link to a task of one person's account (`@task`).
    static func sharedMarks(_ raw: String?) -> String? {
        TodoMarks.setting(.task, to: nil, in: raw)
    }

    /// Takes out what is one person's own (`inputName`, `@task`), from a payload an earlier build wrote.
    func withoutPrivateFields() -> SharedNotePayload {
        var payload = self
        payload.inputName = nil
        payload.todoSuggestionsRaw = Self.sharedMarks(todoSuggestionsRaw)
        return payload
    }

    /// Writes the payload into `note`, which is then in the bowl with the key `bowlKey` and in that one only (an
    /// entry has one bowl at most). Its pin stays as it is.
    func apply(to note: Note, bowlKey: String) {
        note.id = id
        note.title = title
        note.text = text
        note.createdAt = createdAt
        note.updatedAt = updatedAt
        note.statusRaw = statusRaw
        note.errorMessage = errorMessage
        note.audioFileNames = audioFileNames.filter(FileLocations.isPlainName)
        note.deletedAt = deletedAt
        note.url = url
        note.pageText = pageText
        note.labels = labels
        note.summary = summary
        note.summaryModel = summaryModel
        note.summarizedAt = summarizedAt
        note.titleIsCustom = titleIsCustom
        note.duration = duration
        // The device name of a recording stays as it is here (`private`).
        note.channelCount = channelCount
        note.speakerModeRaw = speakerModeRaw
        note.audioFileName = audioFileName.flatMap { FileLocations.isPlainName($0) ? $0 : nil }
        note.speakersData = speakersData
        note.segmentsData = segmentsData
        note.sourceRaw = sourceRaw
        note.attachmentsData = attachmentsData
        note.filedAt = filedAt
        note.todoStateRaw = todoStateRaw
        note.todoDoneAt = todoDoneAt
        note.todoSourceID = todoSourceID
        note.todoDueDay = todoDueDay
        // The link of the to-do to a task of my account stays as it is here; one that came in is not taken.
        let ownTask = TodoMarks.value(.task, in: note.todoSuggestionsRaw)
        note.todoSuggestionsRaw = TodoMarks.setting(.task, to: ownTask, in: Self.sharedMarks(todoSuggestionsRaw))
        if note.projectIDs != [bowlKey] { note.projectIDs = [bowlKey] }
        if !note.suggestedProjectIDs.isEmpty { note.suggestedProjectIDs = [] }
        note.folderID = nil
    }

    /// Dates as whole milliseconds: CloudKit keeps dates to the millisecond, so a note that reached another device of
    /// the same person through the private sync has its dates cut there. Written finer, the same note would have
    /// another fingerprint on each device and be sent back and forth for ever.
    static func milliseconds(_ date: Date) -> Int64 {
        // The small addition keeps a date that already is whole milliseconds on its millisecond (k / 1000 * 1000 can
        // come out a hair below k).
        Int64((date.timeIntervalSince1970 * 1000 + 0.001).rounded(.down))
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(milliseconds(date))
        }
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer().decode(Int64.self)
            return Date(timeIntervalSince1970: Double(value) / 1000)
        }
        return decoder
    }()

    func encoded() -> Data {
        (try? Self.encoder.encode(self)) ?? Data()
    }

    static func decode(_ data: Data) -> SharedNotePayload? {
        guard var payload = try? decoder.decode(SharedNotePayload.self, from: data) else { return nil }
        // Written by a version that still sent the links to voices, the device name and the task links.
        payload.speakersData = sharedSpeakers(payload.speakersData)
        return payload.withoutPrivateFields()
    }

    /// The speakers of a meeting as they are shared: names, colors and voice prints, without the link to a person
    /// (`Speaker.profileID`). The people someone taught live in that person's own iCloud, so a link means nothing
    /// to the others; each device links the speakers to its own people (`VoiceProfiles.link`). Left in, every
    /// device would write its own links and the meeting would go back and forth.
    static func sharedSpeakers(_ data: Data?) -> Data? {
        guard let data, var speakers = try? JSONDecoder().decode([Speaker].self, from: data) else { return data }
        for index in speakers.indices { speakers[index].profileID = nil }
        return (try? speakerEncoder.encode(speakers)) ?? data
    }

    private static let speakerEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    /// Stands for the content: equal for equal notes, different as soon as anything of it changed.
    var fingerprint: String { SharedBowlNames.fingerprint(encoded()) }

    /// A quick stand-in for the content, to know without encoding it again that `fingerprint` is still what it was
    /// (`SharedNoteFingerprints`): SHA-256 over the raw bytes of every stored field, each with its name. The fields
    /// are found by `Mirror`, so one added later is in it without being named here; equal raw values encode to
    /// equal bytes, so the same key means the same fingerprint. Nil when a field has a type it does not know (the
    /// fingerprint is then worked out every time).
    var contentKey: SHA256.Digest? {
        var hash = SHA256()
        return Self.feed(self, into: &hash) ? hash.finalize() : nil
    }

    private static func feed(_ value: Any, into hash: inout SHA256) -> Bool {
        func bytes<T>(_ value: T) { withUnsafeBytes(of: value) { hash.update(bufferPointer: $0) } }
        func data(_ data: Data) {
            bytes(Int64(data.count))
            hash.update(data: data)
        }
        func text(_ text: String) {
            var text = text
            text.withUTF8 { utf8 in
                bytes(Int64(utf8.count))
                hash.update(bufferPointer: UnsafeRawBufferPointer(utf8))
            }
        }
        let mirror = Mirror(reflecting: value)
        if mirror.displayStyle == .optional {
            guard let wrapped = mirror.children.first?.value else {
                bytes(UInt8(0))
                return true
            }
            bytes(UInt8(1))
            return feed(wrapped, into: &hash)
        }
        switch value {
        case let value as String: text(value)
        case let value as Data: data(value)
        case let value as Int: bytes(Int64(value))
        case let value as Bool: bytes(UInt8(value ? 1 : 0))
        case let value as Double: bytes(value.bitPattern)
        case let value as Date: bytes(value.timeIntervalSinceReferenceDate.bitPattern)
        case let value as UUID: bytes(value.uuid)
        case let values as [String]:
            bytes(Int64(values.count))
            for value in values { text(value) }
        default:
            guard mirror.displayStyle == .struct else { return false }
            bytes(Int64(mirror.children.count))
            for child in mirror.children {
                guard let label = child.label else { return false }
                text(label)
                guard feed(child.value, into: &hash) else { return false }
            }
        }
        return true
    }

    /// The files of the note in the store: its recordings and attachments.
    var fileNames: [String] {
        let attachments = attachmentsData.flatMap { try? JSONDecoder().decode([Attachment].self, from: $0) } ?? []
        return ([audioFileName].compactMap { $0 } + audioFileNames + attachments.map(\.fileName)).filter(FileLocations.isPlainName)
    }
}

extension SharedBowlNames {
    static func fingerprint(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// The bowl record changes with its name only.
    static func bowlFingerprint(name: String) -> String { fingerprint(Data(("bowl:" + name).utf8)) }
}

/// What is said about shared bowls on every platform.
enum SharedBowlNotices {
    /// On a shared bowl's page while iCloud Sync is off: nothing goes out or comes in until it is on again.
    static var syncOff: String {
        String(localized: "iCloud Sync is off: changes in this shared bowl are not sent to the others, and theirs do not arrive. Turn it on in Settings › General.")
    }
}

/// Whose a shared bowl is, seen from this device.
enum SharedBowlRole: String, Codable {
    /// The bowl is mine and I share it: its zone is in my private database.
    case owner
    /// Someone shared the bowl with me: its zone is in my shared database.
    case participant
}

/// A person of a share, as shown with the bowl.
struct SharedBowlPerson: Codable, Equatable, Hashable {
    var name: String
    var isOwner: Bool = false
    var isCurrentUser: Bool = false
    /// Invited and not (yet) joined.
    var isPending: Bool = false
    /// May change the bowl ("Can edit") or only see it ("Can view"); nil when not known (state of an earlier version).
    var canEdit: Bool?
    /// The person's user record name (`CKShare.Participant.userIdentity.userRecordID`), to tell who changed an entry
    /// (`CKRecord.lastModifiedUserRecordID`). Nil for someone invited who has not joined yet.
    var userRecordName: String?
}

/// What this device knows about one shared bowl. Kept in a file of its own (`SharedBowlStore`), not in SwiftData:
/// each device finds its shared zones itself (the owner's devices in the private database, the other person's in
/// their shared database), so nothing of it has to sync.
struct SharedBowlInfo: Codable, Equatable {
    var bowlID: UUID
    var role: SharedBowlRole
    var zoneName: String
    /// The owner of the zone: `CKCurrentUserDefaultName` for my own bowls, the owner's record name for shared ones.
    var zoneOwnerName: String
    /// The bowl's name as last seen, for when the bowl is not in the store (yet).
    var name: String = ""
    var people: [SharedBowlPerson] = []
    /// The fingerprint of each note (`SharedNotePayload.fingerprint`, by its id) as the zone has it, as far as this
    /// device knows: a note whose own fingerprint differs has changed here and is sent.
    var noteHashes: [String: String] = [:]
    /// The files that are in the zone.
    var fileNames: Set<String> = []
    /// `SharedBowlNames.bowlFingerprint` of the bowl record in the zone.
    var bowlHash: String?
    /// The system fields of each record as the zone last had them (by record name), so a change is sent on top of
    /// the server's version.
    var systemFields: [String: Data] = [:]
    /// Notes the zone dropped while they are still in the bowl here (by id, since when). They are taken out of the
    /// bowl only after the private sync brought something newer (`SharedBowlMerge.dueRemovals`): when one of my own
    /// devices took the note out of the bowl (into another one), that move arrives first and is not undone.
    var pendingRemovals: [String: Date] = [:]
    /// Set while the zone is being deleted (sharing stopped, or the bowl deleted) and the server has not confirmed it
    /// yet: nothing is sent or taken for the bowl, and the deletion is tried again until it went through.
    var endingSince: Date?
    /// Notes whose record could not be read (a newer version wrote it, or its file did not come): their files are
    /// unknown, so no file leaves the zone while there are such notes.
    var unreadNotes: Set<String>?
    /// Which note (id) each file of the zone belongs to, as far as this device saw it. A file leaves the zone only
    /// when the note it belongs to is here and no longer has it, or when that note leaves the zone.
    var fileOwners: [String: String]?
    /// A bowl shared with me: whether I may only see it ("Can view"), as the share last said; nil while not known.
    /// Nothing is sent for the bowl unless it is known that I may edit it (`maySend`).
    var readOnly: Bool?
    /// What others added or changed in the bowl and this device has not shown yet, by note id (`SharedBowlActivity`).
    var activity: [String: SharedNoteActivity]?
    /// Since when changes of others are noted (`activity`): set once the bowl's first fetch is done, so the entries
    /// that were there when the bowl was joined do not all count as new.
    var watchingSince: Date?
    /// When the bowl's page was last open on this device ("New since your last visit").
    var lastVisit: Date?
    /// A bowl shared with me: the ids of the entries ever copied from its zone into this store (and not deleted
    /// since). When the share ends they go wherever they are then (`SharedBowlEnding.shareEnd`); a copy taken out
    /// of the bowl here becomes an entry of my own (`SharedBowlEnding.mustFork`). Nil in the state of earlier
    /// versions: filled from the copies in the bowl and the zone's notes (`BowlSharing.scan`).
    var copiedNotes: Set<String>?
    /// Entries of the bowl deleted for good here while the zone did not have them in Recently Deleted yet: the
    /// trashed version of each (by id), sent before its record is deleted (`SharedBowlEnding.trashedVersion`), so
    /// everyone else reads the deletion as one and not as a move out of the bowl. Nil when there are none (and in the
    /// state of earlier versions).
    var deletedNotes: [String: SharedNotePayload]?
    /// The `updatedAt` of each note's version in the zone (by id), as far as this device knows, next to its
    /// fingerprint (`noteHashes`). A note here that is older than that is no change of mine but an earlier state the
    /// private sync brought back (another of my devices had not seen the zone's version yet): it is not sent, the
    /// zone's version is taken again (`SharedBowlPlanner.plan`). Nil in the state of earlier versions, and a note
    /// without a date here is sent as before.
    var noteDates: [String: Date]?
    /// What this device keeps of the zone's version of each note (by id) to merge two changes of it field by field
    /// (`SharedNoteMerge`). Nil in the state of earlier versions; without a base (or with one of another version) the
    /// later change wins whole, as before.
    var noteBases: [String: SharedNoteBase]?
    /// Entries of my own made here from copies taken out of the bowl (`SharedBowlEnding.fork`), by id, since when.
    /// Two of my devices that see the same move both make it, with the same id; when the private sync brings one the
    /// other's, the second goes at once (`LegacyMigration.duplicatesToDelete`). Kept for `forkWatch`, then forgotten.
    var forks: [String: Date]?
    /// Entries changed on this device (saved through one of its own contexts, never what the private sync brought) and
    /// not yet in the zone: the fingerprint of the state saved here, by id. Such a state is a change of mine, also when
    /// its `updatedAt` is older than the zone's version (the other device's clock was ahead): it is sent, never taken
    /// for an earlier state the private sync brought back (`SharedBowlMerge.isStale`). Forgotten once the zone has
    /// another version. Nil when there are none (and in the state of earlier versions).
    var localEdits: [String: String]?

    /// How long a fork is watched for a second one.
    static let forkWatch: TimeInterval = 30 * 86400

    init(bowlID: UUID, role: SharedBowlRole, zoneOwnerName: String, name: String = "") {
        self.bowlID = bowlID
        self.role = role
        zoneName = SharedBowlNames.zoneName(for: bowlID)
        self.zoneOwnerName = zoneOwnerName
        self.name = name
    }

    /// The zone has this version of the note now (its fingerprint and, when known, its `updatedAt` and what is kept
    /// to merge against it).
    mutating func noteZoneVersion(_ noteID: String, print: String, updatedAt: Date?, base: SharedNoteBase? = nil) {
        if noteHashes[noteID] != print { forgetLocalEdit(noteID) }
        noteHashes[noteID] = print
        var dates = noteDates ?? [:]
        dates[noteID] = updatedAt
        noteDates = dates.isEmpty ? nil : dates
        var bases = noteBases ?? [:]
        bases[noteID] = base
        noteBases = bases.isEmpty ? nil : bases
    }

    /// The zone has this version of the note now.
    mutating func noteZoneVersion(_ noteID: String, payload: SharedNotePayload) {
        let base = SharedNoteBase(payload)
        noteZoneVersion(noteID, print: base.print, updatedAt: payload.updatedAt, base: base)
    }

    /// The zone no longer has the note.
    mutating func forgetZoneVersion(_ noteID: String) {
        forgetLocalEdit(noteID)
        noteHashes[noteID] = nil
        if noteDates?[noteID] != nil {
            noteDates?[noteID] = nil
            if noteDates?.isEmpty == true { noteDates = nil }
        }
        if noteBases?[noteID] != nil {
            noteBases?[noteID] = nil
            if noteBases?.isEmpty == true { noteBases = nil }
        }
    }

    /// The note was saved on this device with the fingerprint `print` (`localEdits`); the zone's own version is no
    /// change.
    mutating func noteLocalEdit(_ noteID: String, print: String) {
        guard print != noteHashes[noteID] else { return forgetLocalEdit(noteID) }
        var edits = localEdits ?? [:]
        edits[noteID] = print
        localEdits = edits
    }

    mutating func forgetLocalEdit(_ noteID: String) {
        guard localEdits?[noteID] != nil else { return }
        localEdits?[noteID] = nil
        if localEdits?.isEmpty == true { localEdits = nil }
    }

    /// The note's state `print` is one saved on this device (`localEdits`): a change of mine, whatever its date.
    func isLocalEdit(_ noteID: String, print: String) -> Bool {
        localEdits?[noteID] == print
    }

    /// What is kept of the zone's version of the note, when it is the version the zone is known to have.
    func base(of noteID: String) -> SharedNoteBase? {
        guard let base = noteBases?[noteID], base.print == noteHashes[noteID] else { return nil }
        return base
    }

    /// The others: everyone but me, those who left excluded (they are not in `people`).
    var others: [SharedBowlPerson] { people.filter { !$0.isCurrentUser } }

    /// The bowl is shared with me and may not be changed here: to see only ("Can view"), or while it is not known yet
    /// what I may do (`readOnly` nil, e.g. joined on another of my devices and the share not fetched here yet). Nothing
    /// is sent for it then (`maySend`) and the zone's version always wins (`SharedBowlMerge.decide`), so a change
    /// made here would only be lost. My own bowls are never read-only.
    var isReadOnly: Bool { role == .participant && readOnly != false }

    /// The share said that I may only see the bowl ("Can view"): what is shown with it ("view only", the eye).
    var isViewOnly: Bool { role == .participant && readOnly == true }

    /// Changes made here may go to the zone: always for my own bowl; for someone else's only once the share said
    /// that I may edit it. A bowl I may only see never sends anything.
    var maySend: Bool { role == .owner || readOnly == false }

    /// "Shared with Anna and Ben", "Shared by Anna", or, before anyone joined, "Shared, waiting for others to join".
    var summary: String {
        if endingSince != nil {
            return role == .owner ? String(localized: "Stopping sharing…") : String(localized: "Leaving…")
        }
        switch role {
        case .owner:
            let joined = others.filter { !$0.isPending }.map(\.name)
            if joined.isEmpty {
                return others.isEmpty ? String(localized: "Shared") : String(localized: "Shared, waiting for others to join")
            }
            return String(localized: "Shared with \(ListFormatter.localizedString(byJoining: joined))")
        case .participant:
            guard let owner = people.first(where: \.isOwner) else {
                return isViewOnly ? String(localized: "Shared with you, view only") : String(localized: "Shared with you")
            }
            return isViewOnly ? String(localized: "Shared by \(owner.name), view only") : String(localized: "Shared by \(owner.name)")
        }
    }
}

/// Something someone else did to an entry of a shared bowl that this device has not shown yet.
struct SharedNoteActivity: Codable, Equatable {
    enum Kind: String, Codable {
        case added
        case changed
    }

    var kind: Kind
    /// Who did it: their user record name (`CKRecord.lastModifiedUserRecordID`).
    var by: String?
    /// Their name when it happened, for when they are no longer among the people of the share.
    var name: String?
    var at: Date
}

/// Who changed what in a shared bowl, and what of it is new to me. No network: `BowlSharing` hands in what the
/// records say and keeps the result in `SharedBowlInfo.activity`.
enum SharedBowlActivity {
    /// Whether an entry that came from the zone counts as added or changed by someone else, and by whom.
    /// `modifiedBy`: the record's `lastModifiedUserRecordID`. `lastSynced`: the fingerprint this device knew of the
    /// zone's version before (nil: it never saw the entry). `applied`: the entry is in the bowl here after the merge
    /// (not skipped or kept out). Nothing counts before the bowl's first fetch (`watchingSince`), or when it was me.
    static func change(
        modifiedBy: String?, lastSynced: String?, incoming: String, applied: Bool, info: SharedBowlInfo
    ) -> SharedNoteActivity.Kind? {
        guard applied, info.watchingSince != nil, let modifiedBy, !isMe(modifiedBy, in: info) else { return nil }
        guard let lastSynced else { return .added }
        return lastSynced == incoming ? nil : .changed
    }

    /// `CKCurrentUserDefaultName` ("__defaultOwner__") stands for me in what CloudKit says about records.
    static let currentUserName = "__defaultOwner__"

    static func isMe(_ userRecordName: String, in info: SharedBowlInfo) -> Bool {
        if userRecordName == currentUserName { return true }
        return info.people.contains { $0.isCurrentUser && $0.userRecordName == userRecordName }
    }

    /// Notes what someone did to the entry; something added and then changed before I saw it stays "added".
    static func note(_ kind: SharedNoteActivity.Kind, noteID: String, by: String, at: Date, in info: inout SharedBowlInfo) {
        var all = info.activity ?? [:]
        let name = person(by, in: info)?.name
        if let earlier = all[noteID], earlier.kind == .added {
            all[noteID] = SharedNoteActivity(kind: .added, by: earlier.by, name: earlier.name ?? name, at: at)
        } else {
            all[noteID] = SharedNoteActivity(kind: kind, by: by, name: name, at: at)
        }
        info.activity = all
    }

    /// The entry was opened here (or left the zone): it is no longer new.
    static func seen(_ noteID: String, in info: inout SharedBowlInfo) {
        guard info.activity?[noteID] != nil else { return }
        info.activity?[noteID] = nil
        if info.activity?.isEmpty == true { info.activity = nil }
    }

    /// Something was added or changed by someone else since the bowl's page was last open here.
    static func hasNewSinceLastVisit(_ info: SharedBowlInfo) -> Bool {
        guard let activity = info.activity, !activity.isEmpty else { return false }
        guard let lastVisit = info.lastVisit else { return true }
        return activity.values.contains { $0.at > lastVisit }
    }

    /// The person behind a user record name: among the people of the share; else the owner, when it is the zone's
    /// owner; else the only other person there is.
    static func person(_ userRecordName: String?, in info: SharedBowlInfo) -> SharedBowlPerson? {
        if let userRecordName {
            if let found = info.people.first(where: { $0.userRecordName == userRecordName }) { return found }
            if userRecordName == info.zoneOwnerName, let owner = info.people.first(where: \.isOwner) { return owner }
        }
        let others = info.others.filter { !$0.isPending }
        return others.count == 1 ? others.first : nil
    }

    /// "New from Anna", "Changed by Ben".
    static func line(_ activity: SharedNoteActivity, in info: SharedBowlInfo) -> String {
        let name = person(activity.by, in: info)?.name ?? activity.name ?? String(localized: "Someone")
        switch activity.kind {
        case .added: return String(localized: "New from \(name)")
        case .changed: return String(localized: "Changed by \(name)")
        }
    }
}

/// What has to be sent for one shared bowl, worked out from the store and from what the zone has (`SharedBowlInfo`).
struct SharedBowlOutgoing: Equatable {
    var saveBowl = false
    var noteSaves: [UUID] = []
    var noteDeletes: [UUID] = []
    var fileSaves: [String] = []
    var fileDeletes: [String] = []
    /// Files the zone should have that are not readable here yet (in iCloud, not downloaded): fetched first.
    var filesToDownload: [String] = []
    /// The note each file of the notes here belongs to (kept in `SharedBowlInfo.fileOwners`).
    var fileOwners: [String: String] = [:]
    /// Notes that differ from the zone's version but are older here than it (`SharedBowlMerge.isStale`): nothing is
    /// sent for them, their record is fetched again and its version taken.
    var noteRefreshes: [UUID] = []

    var isEmpty: Bool {
        !saveBowl && noteSaves.isEmpty && noteDeletes.isEmpty && fileSaves.isEmpty && fileDeletes.isEmpty
    }
}

/// The fingerprints of the entries of the shared bowls (`SharedNotePayload.fingerprint`), kept from one scan to the
/// next (`BowlSharing.scan`): an entry whose payload has the same `contentKey` as at the last scan has the same
/// fingerprint, so its payload is not encoded again. Nothing is taken from `updatedAt` (some changes do not set
/// it), every field of the payload counts. Forgotten for entries a scan did not look at.
@MainActor
final class SharedNoteFingerprints {
    private var known: [UUID: (key: SHA256.Digest, print: String)] = [:]
    private var seen = Set<UUID>()

    func print(of note: Note) -> String {
        let payload = SharedNotePayload(note)
        seen.insert(note.id)
        guard let key = payload.contentKey else {
            known[note.id] = nil
            return payload.fingerprint
        }
        if let entry = known[note.id], entry.key == key { return entry.print }
        let print = payload.fingerprint
        known[note.id] = (key, print)
        return print
    }

    /// At the end of a scan: what it did not look at is forgotten.
    func endScan() {
        known = known.filter { seen.contains($0.key) }
        seen = []
    }
}

enum SharedBowlPlanner {
    /// Notes in the middle of their work (a recording waiting for its transcript, files being read) are sent once
    /// they are done, as the files of notes move into iCloud only then (`CloudFiles`).
    static func isSendable(_ note: Note) -> Bool {
        (note.status == .ready || note.status == .failed) && note.pendingAudioFileName == nil
    }

    /// `notes`: all notes of the store. `isReadable`: whether a file can be read here right now.
    /// A note leaves the zone when it left the bowl here or is gone from this device altogether.
    /// Nothing at all while the share ends, or for a bowl I may only see (or do not know yet that I may edit).
    /// `fingerprint`: the note's `SharedNotePayload.fingerprint` (from `SharedNoteFingerprints` in the scan).
    static func plan(
        bowlID: UUID, bowlName: String?, info: SharedBowlInfo, notes: [Note],
        fingerprint: (Note) -> String = { SharedNotePayload($0).fingerprint }, isReadable: (String) -> Bool
    ) -> SharedBowlOutgoing {
        var result = SharedBowlOutgoing()
        guard info.endingSince == nil, info.maySend else { return result }
        let key = SharedBowlNames.bowlKey(bowlID)
        if let bowlName, SharedBowlNames.bowlFingerprint(name: bowlName) != info.bowlHash { result.saveBowl = true }

        let inBowl = notes.filter { $0.projectIDs.contains(key) }
        var present = Set<String>()
        var referenced = Set<String>()
        var wanted = Set<String>()
        var saves: [UUID] = []
        for note in inBowl {
            let id = note.id.uuidString
            present.insert(id)
            // Recordings are never sent (owner, 2026-12-02: they stay on the device they were made on, `AudioRetention`);
            // they still count as the note's, so a recording an earlier version sent leaves the zone only once its note
            // lets go of it.
            let recordings = ([note.audioFileName, note.pendingAudioFileName].compactMap { $0 } + note.audioFileNames)
                .filter(FileLocations.isPlainName)
            let attachments = note.attachments.map(\.fileName).filter(FileLocations.isPlainName)
            let files = attachments
            referenced.formUnion(recordings + attachments)
            for file in recordings { result.fileOwners[file] = id }
            for file in files { result.fileOwners[file] = id }
            guard isSendable(note), info.pendingRemovals[id] == nil else { continue }
            // In Recently Deleted and not in the zone: someone deleted it for good (it stays here in Recently
            // Deleted, `SharedBowlEnding.removal`), or it was deleted before the bowl was shared. Never sent again
            // from there; restored, it is sent like a new entry.
            guard !SharedBowlEnding.staysOutOfTheZone(isTrashed: note.deletedAt != nil, zoneHasIt: info.noteHashes[id] != nil) else { continue }
            let print = fingerprint(note)
            if print != info.noteHashes[id] {
                // Older here than the zone's version: an earlier state the private sync brought back, never sent
                // over a newer one; the zone's version is taken again.
                if SharedBowlMerge.isStale(note.updatedAt, zoneUpdatedAt: info.noteDates?[id]), !info.isLocalEdit(id, print: print) {
                    result.noteRefreshes.append(note.id)
                } else if !saves.contains(note.id) {
                    saves.append(note.id)
                }
            }
            wanted.formUnion(files)
        }
        // Gone from the bowl here: its record goes. One deleted for good here before the zone had it in Recently
        // Deleted first sends that trashed version, and goes once the zone has it (`SharedBowlEnding.trashedVersion`).
        var deletes: [UUID] = []
        for id in info.noteHashes.keys.filter({ !present.contains($0) }).sorted() {
            guard let uuid = UUID(uuidString: id) else { continue }
            if let trashed = info.deletedNotes?[id], trashed.fingerprint != info.noteHashes[id] {
                if !saves.contains(uuid) { saves.append(uuid) }
            } else {
                deletes.append(uuid)
            }
        }
        result.noteSaves = saves
        result.noteDeletes = deletes
        for name in wanted.subtracting(info.fileNames).sorted() {
            if isReadable(name) { result.fileSaves.append(name) } else { result.filesToDownload.append(name) }
        }
        // A file leaves the zone only when it is known whose it is and that note let go of it: it is here and no
        // longer has it, or it leaves the zone now. Never while a note of the zone could not be read.
        let leaving = Set(result.noteDeletes.map(\.uuidString))
        if (info.unreadNotes ?? []).isEmpty {
            let owners = info.fileOwners ?? [:]
            result.fileDeletes = info.fileNames.subtracting(referenced).filter { file in
                guard let owner = owners[file] else { return false }
                return present.contains(owner) || leaving.contains(owner)
            }.sorted()
        }
        return result
    }

    /// The copies of a bowl from which nothing may be sent (`SharedBowlInfo.maySend` false) that differ from the zone's
    /// version: they are fetched again and take it (a change made before the bowl became "Can view", or one that
    /// was refused). Never while the share ends, never for an entry the zone does not have or of my own.
    static func deviations(
        bowlID: UUID, info: SharedBowlInfo, notes: [Note], fingerprint: (Note) -> String = { SharedNotePayload($0).fingerprint }
    ) -> [UUID] {
        guard info.endingSince == nil, !info.maySend else { return [] }
        let key = SharedBowlNames.bowlKey(bowlID)
        return notes.filter { note in
            guard note.shareCopyToken != nil, note.projectIDs.contains(key), isSendable(note),
                  let zonePrint = info.noteHashes[note.id.uuidString] else { return false }
            return fingerprint(note) != zonePrint
        }.map(\.id)
    }
}

/// How what comes in from a shared zone meets what is here.
enum SharedBowlMerge {
    enum Decision: Equatable {
        /// The note is not here: it is added.
        case insert
        /// The note is not here and is not added: the owner's own notes come through the private sync, never as a
        /// copy (a copy could bring back a note deleted on another device).
        case skip
        /// The note was taken out of the bowl here and that is not sent yet: it stays out.
        case keepOut
        /// The zone's version replaces the one here.
        case apply
        /// The note changed here after the zone's version and the change was not sent yet: it stays and is sent.
        case keepLocal
        /// Both changed it, different parts of it: the two merged (`SharedNoteMerge`) replace the one here and are sent.
        case merged(SharedNotePayload)
    }

    /// `lastSynced`: the fingerprint of the zone's version this device knew before (`SharedBowlInfo.noteHashes`).
    /// `isInBowl`: the note here is in the shared bowl. `mayInsert`: see `mayInsert(role:createdByMe:)`.
    /// `maySend`: changes made here may go to the zone (`SharedBowlInfo.maySend`); when not, nothing made here can
    /// ever reach the others, so the zone's version always wins.
    /// `base`: what this device kept of the zone's version `lastSynced` (`SharedBowlInfo.base(of:)`), to merge two
    /// changes field by field; `zoneUpdatedAt`: that version's `updatedAt` (`SharedBowlInfo.noteDates`).
    /// `isLocalEdit`: the note's state here was saved on this device (`SharedBowlInfo.localEdits`), so it is a change of
    /// mine also when it is dated before the zone's version.
    /// `baseText`: the text of the base kept apart (`SharedNoteBaseTexts`), asked for only when both changed the entry
    /// and the base does not hold it itself; nil (no file, another version): the text goes to the later change whole.
    static func decide(local: Note?, isInBowl: Bool, lastSynced: String?, incoming: SharedNotePayload, mayInsert: Bool,
                       maySend: Bool = true, base: SharedNoteBase? = nil, zoneUpdatedAt: Date? = nil,
                       isLocalEdit: (String) -> Bool = { _ in false },
                       baseText: (SharedNoteBase) -> String? = { _ in nil }) -> Decision {
        guard let local else { return mayInsert ? .insert : .skip }
        if !isInBowl, lastSynced != nil { return .keepOut }
        if !maySend { return .apply }
        let here = SharedNotePayload(local)
        let localPrint = here.fingerprint
        // Nothing changed here since the zone's last version, or both say the same: the zone's version is taken.
        if localPrint == lastSynced || localPrint == incoming.fingerprint { return .apply }
        let changedHere = isLocalEdit(localPrint)
        // Changed here, and the zone still has the version this device knew: my change stays and is sent, whatever
        // the clocks say.
        if changedHere, lastSynced != nil, incoming.fingerprint == lastSynced { return .keepLocal }
        // Older here than the zone's version and not changed here: an earlier state the private sync brought back.
        if !changedHere, isStale(local.updatedAt, zoneUpdatedAt: zoneUpdatedAt) { return .apply }
        // Both changed since the version this device knows: merged field by field.
        if var base, let lastSynced, base.print == lastSynced, incoming.fingerprint != lastSynced {
            if base.baseText == nil { base.plainText = baseText(base) }
            guard let merged = SharedNoteMerge.merge(local: here, incoming: incoming, base: base) else {
                return incoming.updatedAt >= local.updatedAt ? .apply : .keepLocal
            }
            var asIncoming = merged
            asIncoming.updatedAt = incoming.updatedAt
            if asIncoming.fingerprint == incoming.fingerprint { return .apply }
            var asLocal = merged
            asLocal.updatedAt = local.updatedAt
            if asLocal.fingerprint == localPrint { return .keepLocal }
            return .merged(merged)
        }
        // Both changed: the later change wins, the zone's on a tie (it was there first).
        return incoming.updatedAt >= local.updatedAt ? .apply : .keepLocal
    }

    /// A note here is older than the zone's version this device knows (to the millisecond, as CloudKit keeps dates):
    /// it is an earlier state, not a change made here. False when the zone's date is not known (earlier versions).
    /// One millisecond after `date` (as CloudKit keeps it): a change dated so is later than the zone's version.
    static func dateAfter(_ date: Date) -> Date {
        Date(timeIntervalSince1970: Double(SharedNotePayload.milliseconds(date) + 1) / 1000)
    }

    static func isStale(_ localUpdatedAt: Date, zoneUpdatedAt: Date?) -> Bool {
        guard let zoneUpdatedAt else { return false }
        return SharedNotePayload.milliseconds(localUpdatedAt) < SharedNotePayload.milliseconds(zoneUpdatedAt)
    }

    /// Whether a note of the zone that is not here is added. The other person's notes always are. On the owner's
    /// devices only notes someone else made: the owner's own come through the private sync (and one deleted there
    /// must not come back as a copy).
    static func mayInsert(role: SharedBowlRole, createdByMe: Bool) -> Bool {
        role == .participant || !createdByMe
    }

    /// The removals that may be done now: those the private sync brought something newer since (`lastImport`). A
    /// removal is never done on time alone, nor at launch before the private sync spoke.
    static func dueRemovals(_ pending: [String: Date], lastImport: Date?) -> [String] {
        guard let lastImport else { return [] }
        return pending.filter { lastImport > $0.value }.map(\.key).sorted()
    }

    enum Removal: Equatable {
        case none
        /// The note leaves the bowl and is back in the inbox; nothing of it is deleted.
        case moveToInbox
        /// A copy taken from the zone goes, with its files where no other entry points at them.
        case deleteCopy
        /// Deleted for good by someone else while it was in Recently Deleted: it stays there (and in the bowl), is
        /// deleted for good after the usual days (`NoteStore.purgeExpired`), and is not sent again unless restored.
        case keepInTrash
    }

    // What happens to the entries when the zone drops one or the share ends, and to a copy taken out of the bowl
    // here: `SharedBowlEnding`.

    /// The same note or bowl (same id) can end up twice in the store: two devices of one person both took it from
    /// the zone, and the private sync brings each one the other's copy. Every device has to keep the same one, or
    /// each deletes the other's and both are gone: the original (no token) is kept, else the copy with the smallest
    /// token. Returns the ones to delete; nil tokens of two originals are left alone (not a copy of ours).
    static func duplicatesToDelete<Item>(_ items: [Item], token: (Item) -> String?) -> [Item] {
        guard items.count > 1 else { return [] }
        if items.contains(where: { token($0) == nil }) { return items.filter { token($0) != nil } }
        let sorted = items.sorted { (token($0) ?? "") < (token($1) ?? "") }
        return Array(sorted.dropFirst())
    }
}
