import CryptoKit
import Foundation

// Two people (or two devices) changed the same entry of a shared bowl before either saw the other's change. Without
// more, the later change won whole and the other was lost, a ticked subtask as much as a new title. Each device keeps
// what it knows of the zone's last version of every entry (`SharedNoteBase`, in `SharedBowlInfo.noteBases`, on the
// device only), and the two versions are merged against it field by field (`SharedNoteMerge.merge`): what only one side
// changed is taken from that side; ticks of subtasks are merged one by one (`Todos.mergeTicks`); where both changed the
// same thing, the later change wins as before. No conflict copies, nothing new in the records.

/// What a device keeps of a version of an entry in the zone, to merge against it: a short hash of each group of
/// fields, and the text itself, to merge it line by line. A text with subtasks is kept here (in `SharedBowls.json`);
/// any other text of up to `SharedNoteBaseTexts.limit` bytes in a file of its own next to it (`plainText`, never
/// encoded here: `SharedNoteBaseTexts`), as `SharedBowls.json` is written whole at every save. Transcripts, pages and
/// files are never kept twice.
struct SharedNoteBase: Codable, Equatable {
    /// The fingerprint of the version (`SharedNotePayload.fingerprint`): the base counts only for that version.
    var print: String
    /// A short hash of each group of fields (`SharedNoteMerge.groups`), by the group's name.
    var groups: [String: String]
    /// The text, when it has subtasks: their ticks are merged one by one.
    var text: String?
    /// The text, when it has no subtasks and is not empty or too long: in memory only, kept on the device in
    /// `SharedNoteBaseTexts` (read back from there when the base comes from `SharedBowls.json`).
    var plainText: String?

    private enum CodingKeys: String, CodingKey {
        case print, groups, text
    }

    init(_ payload: SharedNotePayload) {
        print = payload.fingerprint
        let fields = SharedNoteMerge.fields(of: payload)
        groups = Dictionary(uniqueKeysWithValues: SharedNoteMerge.groups.map { ($0.name, SharedNoteMerge.hash(fields, $0.keys)) })
        text = Todos.subtasks(in: payload.text).isEmpty ? nil : payload.text
        if text == nil, !payload.text.isEmpty, payload.text.utf8.count <= SharedNoteBaseTexts.limit { plainText = payload.text }
    }

    /// The text of the version, when it is known here: the lines of a text both sides changed are merged against it.
    var baseText: String? { text ?? plainText }

    /// The short hash of the text of the version: a text kept apart (`SharedNoteBaseTexts`) counts only when it has it.
    var textHash: String? { groups["text"] }

    /// The short hash `SharedNoteBase` keeps of a text.
    static func textHash(of text: String) -> String {
        SharedNoteMerge.hash(["text": text], ["text"])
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
    /// that changed it; both, the later one (`incoming` on a tie, as it was there first), and the text line by line
    /// (`mergeText`) when the base knows it (else whole, as the later one). `updatedAt` is the later of the two. Nil when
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
                if group.name == "text", changedHere, changedThere, let baseText = base.baseText {
                    merged["text"] = mergeText(base: baseText, winner: incoming.text, loser: local.text)
                }
                continue
            }
            for key in group.keys { merged[key] = mine[key] }
            if group.name == "text", changedThere, let baseText = base.baseText {
                merged["text"] = mergeText(base: baseText, winner: local.text, loser: incoming.text)
            }
        }
        merged["updatedAt"] = SharedNotePayload.milliseconds(max(local.updatedAt, incoming.updatedAt))
        guard let data = try? JSONSerialization.data(withJSONObject: merged, options: [.sortedKeys]) else { return nil }
        return SharedNotePayload.decode(data)
    }

    // MARK: Text line by line

    /// A text both sides changed since `base`, merged line by line: what only one
    /// side changed in a line is taken from it; a line one side added stays at its place (after the line it followed,
    /// lines of the later side first); a line one side deleted stays deleted unless the other changed it (then the
    /// changed one stays); the ticks both sides set or cleared stay; where both changed the same line, `winner` (the
    /// later change) wins. A line one side only moved (the same text taken out and put in elsewhere) is no deleted
    /// line: it stands at its new place, with the tick or the new text the other side gave it (both moved it: the
    /// later side's place). Lines are told apart by their text with the box of a subtask taken as unticked, so a tick
    /// is no change of the line itself. The result depends only on which side is `winner`, so every device that
    /// merges the same two versions gets the same text.
    static func mergeText(base: String, winner: String, loser: String) -> String {
        let old = base.components(separatedBy: "\n")
        let w = LineEdits(old: old, new: winner.components(separatedBy: "\n"))
        let l = LineEdits(old: old, new: loser.components(separatedBy: "\n"))
        var lines: [String] = []
        /// A line one side moved (`a`, at its new place), with what the other side did to it.
        func moved(_ a: String, from index: Int, other: LineEdits.Fate, isWinner: Bool) -> String? {
            let line = old[index]
            switch other {
            case .kept(let b): return ticked(a, from: b, base: line)
            case .changed(let b): return ticked(b, from: a, base: line)
            case .deleted: return a != line ? a : nil
            case .moved(let b): return isWinner ? ticked(a, from: b, base: line) : nil
            }
        }
        func insertions(at slot: Int) {
            let mine = w.inserted[slot] ?? [], theirs = l.inserted[slot] ?? []
            for insert in mine {
                if let from = insert.from {
                    if let line = moved(insert.line, from: from, other: l.fate[from], isWinner: true) { lines.append(line) }
                } else {
                    lines.append(insert.line)
                }
            }
            let added = mine.filter { $0.from == nil }.map { unticked($0.line) }
            // The same lines added on both sides: once.
            let same = theirs.filter { $0.from == nil }.map { unticked($0.line) } == added
            var left = added
            for insert in theirs {
                if let from = insert.from {
                    if let line = moved(insert.line, from: from, other: w.fate[from], isWinner: false) { lines.append(line) }
                    continue
                }
                guard !same else { continue }
                let line = insert.line
                // An empty line is no line of its own: a paragraph each side added keeps the one before it.
                if !line.trimmingCharacters(in: .whitespaces).isEmpty, let index = left.firstIndex(of: unticked(line)) {
                    left.remove(at: index)
                } else {
                    lines.append(line)
                }
            }
        }
        for (index, line) in old.enumerated() {
            insertions(at: index)
            switch (w.fate[index], l.fate[index]) {
            case (.moved, _), (_, .moved):
                // At its new place (`insertions`).
                break
            case (.kept(let a), .kept(let b)):
                lines.append(ticked(a, from: b, base: line))
            case (.changed(let a), .kept(let b)):
                lines.append(ticked(a, from: b, base: line))
            case (.kept(let a), .changed(let b)):
                lines.append(ticked(b, from: a, base: line))
            case (.changed(let a), .changed):
                lines.append(a)
            case (.deleted, .kept(let b)), (.deleted, .changed(let b)):
                // Deleted by the later side: gone, unless the other side changed it (its text or its tick).
                if b != line { lines.append(b) }
            case (.kept(let a), .deleted), (.changed(let a), .deleted):
                if a != line { lines.append(a) }
            case (.deleted, .deleted):
                break
            }
        }
        insertions(at: old.count)
        return lines.joined(separator: "\n")
    }

    /// What became of each line of the old text in the new one, and the lines added before each old line (by its
    /// index; `old.count`: at the end). Deleted and added lines next to each other count as changed lines, one by one;
    /// a deleted line that is added again elsewhere (the same text, ticked or not; not an empty line) was moved.
    private struct LineEdits {
        enum Fate { case kept(String), changed(String), deleted, moved(String) }
        /// A line added; `from`: the old line it is, moved here.
        struct Insert { var line: String; var from: Int? }
        var fate: [Fate]
        var inserted: [Int: [Insert]] = [:]

        init(old: [String], new: [String]) {
            fate = Array(repeating: .deleted, count: old.count)
            let difference = new.map(unticked).difference(from: old.map(unticked))
            var removed = Set<Int>(), added = Set<Int>()
            for change in difference {
                switch change {
                case .remove(let offset, _, _): removed.insert(offset)
                case .insert(let offset, _, _): added.insert(offset)
                }
            }
            var i = 0, j = 0
            var gone: [Int] = [], came: [String] = []
            func flush(slot: Int) {
                for (k, index) in gone.enumerated() {
                    fate[index] = k < came.count ? .changed(came[k]) : .deleted
                }
                if came.count > gone.count { inserted[slot, default: []] += came[gone.count...].map { Insert(line: $0) } }
                gone = []
                came = []
            }
            while i < old.count || j < new.count {
                if j < new.count, added.contains(j) {
                    came.append(new[j]); j += 1
                } else if i < old.count, removed.contains(i) {
                    gone.append(i); i += 1
                } else if i < old.count, j < new.count {
                    flush(slot: i)
                    fate[i] = .kept(new[j]); i += 1; j += 1
                } else {
                    break
                }
            }
            flush(slot: old.count)
            let slots = inserted.keys.sorted()
            for index in old.indices {
                guard case .deleted = fate[index], !old[index].trimmingCharacters(in: .whitespaces).isEmpty else { continue }
                let text = unticked(old[index])
                search: for slot in slots {
                    for k in inserted[slot, default: []].indices {
                        let insert = inserted[slot, default: []][k]
                        guard insert.from == nil, unticked(insert.line) == text else { continue }
                        inserted[slot, default: []][k].from = index
                        fate[index] = .moved(insert.line)
                        break search
                    }
                }
            }
        }
    }

    /// The line with the box of a subtask unticked: what a line is, apart from its tick.
    private static func unticked(_ line: String) -> String {
        guard Todos.subtasks(in: line).count == 1 else { return line }
        return Todos.setLine(0, done: false, in: line)
    }

    private static func isTicked(_ line: String) -> Bool? {
        Todos.subtasks(in: line).first?.done
    }

    /// `line` with the tick of `other` where `other` changed it from `base` and `line` did not.
    private static func ticked(_ line: String, from other: String, base: String) -> String {
        guard let was = isTicked(base), let theirs = isTicked(other), let mine = isTicked(line),
              theirs != was, mine == was else { return line }
        return Todos.setLine(0, done: theirs, in: line)
    }
}
