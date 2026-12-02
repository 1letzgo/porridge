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

    /// A text both sides changed since `base`, merged line by line: what only one side changed in a line is taken from
    /// it; a line one side added stays at its place (after the line it followed, lines of the later side first); a line
    /// one side deleted stays deleted unless the other changed it (then the changed one stays); the ticks both sides set
    /// or cleared stay; where both changed the same line, `winner` (the later change) wins. A line one side only moved
    /// (the same text taken out and put in elsewhere, also next to other changed lines) is no deleted line: it stands at
    /// its new place, with the tick or the new text the other side gave it (both moved it: the later side's place). A
    /// line counts as changed into another only when the two are alike (`similar`); a line put where an unlike one was
    /// taken out is a new line, so a conflict keeps both rather than lose one. Empty lines are no lines of their own: the
    /// empty lines after a line (its gap) go with it and are merged as one of its parts, so a paragraph keeps its
    /// separation wherever it goes and no side's empty line is doubled or lost. No line stands more often than in the
    /// side that has it most often. Lines are told apart by their text with the box of a subtask taken as unticked, so a
    /// tick is no change of the line itself. The result depends only on which side is `winner`, so every device that
    /// merges the same two versions gets the same text.
    static func mergeText(base: String, winner: String, loser: String) -> String {
        let old = Layout(base), w = Layout(winner), l = Layout(loser)
        let we = LineEdits(old: old, new: w), le = LineEdits(old: old, new: l)
        /// A line of the result: its text, its gap (nil: not known), and whether it is the loser's own.
        struct Placed { var line: String; var gap: [String]?; var isLoser: Bool; var isNew: Bool }
        var placed: [Placed] = []

        /// What becomes of the old line `i` (nil: gone).
        func merged(_ i: Int) -> Placed? {
            let line = old.lines[i]
            let a = we.fate[i].new.map { (line: w.lines[$0], gap: w.gaps[$0]) }
            let b = le.fate[i].new.map { (line: l.lines[$0], gap: l.gaps[$0]) }
            let gap = mergedGap(a?.gap, b?.gap, base: old.gaps[i])
            switch (a, b) {
            case (nil, nil):
                return nil
            case (nil, let b?):
                // Deleted by the later side: gone, unless the other side changed it (its text or its tick).
                return b.line != line ? Placed(line: b.line, gap: gap, isLoser: true, isNew: false) : nil
            case (let a?, nil):
                return a.line != line ? Placed(line: a.line, gap: gap, isLoser: false, isNew: false) : nil
            case (let a?, let b?):
                if unticked(a.line) == old.keys[i], unticked(b.line) != old.keys[i] {
                    return Placed(line: ticked(b.line, from: a.line, base: line), gap: gap, isLoser: true, isNew: false)
                }
                return Placed(line: ticked(a.line, from: b.line, base: line), gap: gap, isLoser: false, isNew: false)
            }
        }
        func insertions(at slot: Int) {
            for j in we.inserted[slot] ?? [] {
                if let i = we.movedFrom[j] {
                    if let item = merged(i) { placed.append(item) }
                } else {
                    placed.append(Placed(line: w.lines[j], gap: w.gaps[j], isLoser: false, isNew: true))
                }
            }
            for j in le.inserted[slot] ?? [] {
                if let i = le.movedFrom[j] {
                    // Moved on both sides: at the later side's place.
                    if !we.fate[i].isMoved, let item = merged(i) { placed.append(item) }
                } else {
                    placed.append(Placed(line: l.lines[j], gap: l.gaps[j], isLoser: true, isNew: true))
                }
            }
        }
        for i in old.lines.indices {
            insertions(at: i)
            // A moved line stands at its new place (`insertions`).
            if !we.fate[i].isMoved, !le.fate[i].isMoved, let item = merged(i) { placed.append(item) }
        }
        insertions(at: old.lines.count)

        // No line more often than in the side that has it most often (the same line added on both sides, at the same
        // place or not, or made of two different lines): the loser's own, added ones first, go.
        var most: [String: Int] = [:]
        for side in [w, l] {
            var count: [String: Int] = [:]
            for key in side.keys { count[key, default: 0] += 1 }
            for (key, n) in count { most[key] = max(most[key] ?? 0, n) }
        }
        var count: [String: Int] = [:]
        for item in placed { count[unticked(item.line), default: 0] += 1 }
        var dropped = Set<Int>()
        for added in [true, false] {
            for k in placed.indices.reversed() where placed[k].isLoser && placed[k].isNew == added {
                let key = unticked(placed[k].line)
                guard count[key, default: 0] > most[key, default: 0] else { continue }
                count[key, default: 0] -= 1
                dropped.insert(k)
            }
        }
        let result = placed.indices.filter { !dropped.contains($0) }.map { placed[$0] }

        // Empty lines: at the start and the end as either side changed them, between lines the line's gap, else the
        // gap seen most in the texts (at most one empty line when only the base had one).
        var lines = mergedEdge(w.head, l.head, base: old.head)
        guard !result.isEmpty else { return lines.joined(separator: "\n") }
        let usual = w.usualGap ?? l.usualGap ?? old.usualGap.map { Array($0.prefix(1)) } ?? []
        for (k, item) in result.enumerated() {
            lines.append(item.line)
            if k < result.count - 1 { lines += item.gap ?? usual }
        }
        lines += mergedEdge(w.tail, l.tail, base: old.tail)
        return lines.joined(separator: "\n")
    }

    /// The gap of a line both sides may have (nil: the side does not have the line, or has it last): the one a side
    /// changed, the later side's first; nil when neither has it.
    private static func mergedGap(_ w: [String]?, _ l: [String]?, base: [String]?) -> [String]? {
        if let w, w != base { return w }
        if let l, l != base { return l }
        return w ?? l
    }

    /// The empty lines at the start or the end: as a side changed them, the later side first.
    private static func mergedEdge(_ w: [String], _ l: [String], base: [String]) -> [String] {
        w != base ? w : l
    }

    private static func isBlank(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// A text as its lines that are not empty, each with the empty lines after it (its gap; nil for the last), and the
    /// empty lines before the first and after the last. A text of empty lines only is all start.
    private struct Layout {
        var head: [String] = []
        var lines: [String] = []
        var gaps: [[String]?] = []
        var tail: [String] = []
        /// The lines as they are told apart: unticked.
        var keys: [String] = []

        init(_ text: String) {
            if !text.isEmpty {
                var pending: [String] = []
                for line in text.components(separatedBy: "\n") {
                    if SharedNoteMerge.isBlank(line) { pending.append(line); continue }
                    if lines.isEmpty { head = pending } else { gaps.append(pending) }
                    lines.append(line)
                    pending = []
                }
                if lines.isEmpty { head = pending } else { gaps.append(nil); tail = pending }
            }
            keys = lines.map(SharedNoteMerge.unticked)
        }

        /// The gap seen most often between two lines (the first of equals); nil with fewer than two lines.
        var usualGap: [String]? {
            var seen: [[String]: Int] = [:]
            var best: [String]?, most = 0
            for case let gap? in gaps {
                seen[gap, default: 0] += 1
                if seen[gap]! > most { best = gap; most = seen[gap]! }
            }
            return best
        }
    }

    /// What became of each line of the old text in the new one (empty lines aside, `Layout`), and the lines added
    /// before each old line (by its index; `old.count`: at the end). A deleted line that is added again elsewhere (the
    /// same text, ticked or not) was moved; this is found first, so a moved line is never taken for a changed one.
    /// Deleted and added lines next to each other count as changed lines, in their order, where they are alike.
    private struct LineEdits {
        enum Fate {
            case kept(Int), changed(Int), deleted, moved(Int)
            /// The index of the line in the new text.
            var new: Int? {
                switch self {
                case .kept(let j), .changed(let j), .moved(let j): return j
                case .deleted: return nil
                }
            }
            var isMoved: Bool {
                if case .moved = self { return true }
                return false
            }
        }
        var fate: [Fate]
        /// The new lines added before each old line, by their index in the new text.
        var inserted: [Int: [Int]] = [:]
        /// The old line a new line is, moved here.
        var movedFrom: [Int: Int] = [:]

        init(old: Layout, new: Layout) {
            fate = Array(repeating: .deleted, count: old.lines.count)
            var removed: [Int] = [], added = Set<Int>()
            for change in new.keys.difference(from: old.keys) {
                switch change {
                case .remove(let offset, _, _): removed.append(offset)
                case .insert(let offset, _, _): added.insert(offset)
                }
            }
            var addedByKey: [String: [Int]] = [:]
            for j in added.sorted() { addedByKey[new.keys[j], default: []].append(j) }
            for i in removed.sorted() {
                guard var candidates = addedByKey[old.keys[i]], !candidates.isEmpty else { continue }
                let j = candidates.removeFirst()
                addedByKey[old.keys[i]] = candidates
                fate[i] = .moved(j)
                movedFrom[j] = i
            }
            let removedSet = Set(removed)
            var i = 0, j = 0
            var gone: [Int] = [], came: [Int] = []
            func flush(slot: Int) {
                let free = gone.filter { !fate[$0].isMoved }
                let fresh = came.filter { movedFrom[$0] == nil }
                var pairedWith: [Int: Int] = [:]
                for (g, c) in SharedNoteMerge.pairs(free.map { old.lines[$0] }, fresh.map { new.lines[$0] }) {
                    fate[free[g]] = .changed(fresh[c])
                    pairedWith[fresh[c]] = free[g]
                }
                // Each other line goes before the next changed one, or before the next kept one.
                var pending: [Int] = []
                for c in came {
                    if let g = pairedWith[c] {
                        if !pending.isEmpty { inserted[g, default: []] += pending }
                        pending = []
                    } else {
                        pending.append(c)
                    }
                }
                if !pending.isEmpty { inserted[slot, default: []] += pending }
                gone = []
                came = []
            }
            while i < old.lines.count || j < new.lines.count {
                if j < new.lines.count, added.contains(j) {
                    came.append(j); j += 1
                } else if i < old.lines.count, removedSet.contains(i) {
                    gone.append(i); i += 1
                } else if i < old.lines.count, j < new.lines.count {
                    flush(slot: i)
                    fate[i] = .kept(j); i += 1; j += 1
                } else {
                    break
                }
            }
            flush(slot: old.lines.count)
        }
    }

    /// The lines of `a` and `b` that are one line changed: the most pairs of alike lines in their order (none for
    /// very long runs, where every line counts as deleted and added).
    private static func pairs(_ a: [String], _ b: [String]) -> [(Int, Int)] {
        guard !a.isEmpty, !b.isEmpty, a.count * b.count <= 10_000 else { return [] }
        let ga = a.map(Bigrams.init), gb = b.map(Bigrams.init)
        let alike = ga.map { x in gb.map { y in x.isAlike(y) } }
        var table = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for x in stride(from: a.count - 1, through: 0, by: -1) {
            for y in stride(from: b.count - 1, through: 0, by: -1) {
                table[x][y] = alike[x][y] ? table[x + 1][y + 1] + 1 : max(table[x + 1][y], table[x][y + 1])
            }
        }
        var result: [(Int, Int)] = []
        var x = 0, y = 0
        while x < a.count, y < b.count {
            if alike[x][y], table[x][y] == table[x + 1][y + 1] + 1 {
                result.append((x, y)); x += 1; y += 1
            } else if table[x + 1][y] >= table[x][y + 1] {
                x += 1
            } else {
                y += 1
            }
        }
        return result
    }

    /// The pairs of letters of a line's text (of a subtask: without its box), to tell whether two lines are alike.
    private struct Bigrams {
        var counts: [String: Int] = [:]
        var total = 0

        init(_ line: String) {
            let text = (Todos.subtasks(in: line).first?.text ?? line).lowercased().trimmingCharacters(in: .whitespaces)
            let letters = Array(text)
            guard letters.count > 1 else { return }
            for k in 0..<(letters.count - 1) { counts[String([letters[k], letters[k + 1]]), default: 0] += 1 }
            total = letters.count - 1
        }

        /// At least half the pairs of letters in common (Dice). A line of a letter or none is alike to any: such a line
        /// is told by its place, as before.
        func isAlike(_ other: Bigrams) -> Bool {
            guard total > 0, other.total > 0 else { return true }
            let common = counts.reduce(0) { $0 + min($1.value, other.counts[$1.key] ?? 0) }
            return 4 * common >= total + other.total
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
