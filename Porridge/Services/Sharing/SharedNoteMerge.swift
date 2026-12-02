import CryptoKit
import Foundation

// Two people (or two devices) changed the same entry of a shared bowl before either saw the other's change. Without
// more, the later change won whole and the other was lost, a ticked subtask as much as a new title. Each device keeps
// what it knows of the zone's last version of every entry (`SharedNoteBase`, in `SharedBowlInfo.noteBases`, on the
// device only), and the two versions are merged against it field by field (`SharedNoteMerge.merge`): what only one side
// changed is taken from that side; ticks of subtasks are merged one by one (`Todos.mergeTicks`); where both changed the
// same thing, the later change wins as before. No conflict copies, nothing new in the records.

/// What a device keeps of a version of an entry in the zone, to merge against it: a short hash of each group of
/// fields, and the text itself only when it has subtasks (the rest of the text is compared by its hash). Transcripts,
/// pages and files are never kept twice.
struct SharedNoteBase: Codable, Equatable {
    /// The fingerprint of the version (`SharedNotePayload.fingerprint`): the base counts only for that version.
    var print: String
    /// A short hash of each group of fields (`SharedNoteMerge.groups`), by the group's name.
    var groups: [String: String]
    /// The text, when it has subtasks: their ticks are merged one by one.
    var text: String?

    init(_ payload: SharedNotePayload) {
        print = payload.fingerprint
        let fields = SharedNoteMerge.fields(of: payload)
        groups = Dictionary(uniqueKeysWithValues: SharedNoteMerge.groups.map { ($0.name, SharedNoteMerge.hash(fields, $0.keys)) })
        text = Todos.subtasks(in: payload.text).isEmpty ? nil : payload.text
    }
}

enum SharedNoteMerge {
    /// The fields of an entry that change together, merged as one: a summary with its model and date, a recording
    /// with its transcript and speakers, a page with its address, the done state with its date. `createdAt`, `id`,
    /// `version` and `updatedAt` are not merged (the zone's, and the later date).
    static let groups: [(name: String, keys: [String])] = [
        ("title", ["title", "titleIsCustom"]),
        ("text", ["text"]),
        ("recording", ["statusRaw", "errorMessage", "audioFileName", "audioFileNames", "duration", "channelCount",
                       "speakerModeRaw", "speakersData", "segmentsData", "inputName"]),
        ("page", ["url", "pageText"]),
        ("labels", ["labels"]),
        ("summary", ["summary", "summaryModel", "summarizedAt"]),
        ("deleted", ["deletedAt"]),
        ("source", ["sourceRaw"]),
        ("attachments", ["attachmentsData"]),
        ("filed", ["filedAt"]),
        ("todoState", ["todoStateRaw", "todoDoneAt"]),
        ("due", ["todoDueDay"]),
        ("todoSource", ["todoSourceID"]),
        ("marks", ["todoSuggestionsRaw"]),
    ]

    /// Not merged field by field.
    static let unmerged: Set<String> = ["version", "id", "createdAt", "updatedAt"]

    /// The payload as its JSON object (the form it has in the record).
    static func fields(of payload: SharedNotePayload) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: payload.encoded())) as? [String: Any] ?? [:]
    }

    /// A short hash of the group's fields; a field that is not set counts as absent.
    static func hash(_ fields: [String: Any], _ keys: [String]) -> String {
        var subset: [String: Any] = [:]
        for key in keys { subset[key] = fields[key] }
        let data = (try? JSONSerialization.data(withJSONObject: subset, options: [.sortedKeys, .fragmentsAllowed])) ?? Data()
        return SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// `local` and `incoming` merged against `base` (the version both started from): per group of fields, the side
    /// that changed it; both, the later one (`incoming` on a tie, as it was there first), with the ticks of the
    /// other side's subtasks kept where the later one left them alone. `updatedAt` is the later of the two. Nil when
    /// the base does not know a group (kept by another version) or the result cannot be read.
    static func merge(local: SharedNotePayload, incoming: SharedNotePayload, base: SharedNoteBase) -> SharedNotePayload? {
        let mine = fields(of: local), theirs = fields(of: incoming)
        guard !mine.isEmpty, !theirs.isEmpty else { return nil }
        let localIsLater = SharedNotePayload.milliseconds(local.updatedAt) > SharedNotePayload.milliseconds(incoming.updatedAt)
        var merged = theirs
        for group in groups {
            guard let was = base.groups[group.name] else { return nil }
            let changedHere = hash(mine, group.keys) != was
            let changedThere = hash(theirs, group.keys) != was
            guard changedHere, !changedThere || localIsLater else {
                if group.name == "text", changedHere, changedThere, let baseText = base.text {
                    merged["text"] = Todos.mergeTicks(base: baseText, winner: incoming.text, loser: local.text)
                }
                continue
            }
            for key in group.keys { merged[key] = mine[key] }
            if group.name == "text", changedThere, let baseText = base.text {
                merged["text"] = Todos.mergeTicks(base: baseText, winner: local.text, loser: incoming.text)
            }
        }
        merged["updatedAt"] = SharedNotePayload.milliseconds(max(local.updatedAt, incoming.updatedAt))
        guard let data = try? JSONSerialization.data(withJSONObject: merged, options: [.sortedKeys]) else { return nil }
        return SharedNotePayload.decode(data)
    }
}
