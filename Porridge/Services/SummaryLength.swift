import Foundation

/// How full a meeting summary is, from how much was said (owner, 2026-12-04: "die zusammenfassung von langen
/// meetings ist zu kurz"). A meeting up to about 15 minutes keeps the summary it always had; a longer one asks for
/// more sentences and key points, and leaves the model the room to write them. Counted in words of the transcript
/// (the user's own notes included), not in minutes: a recording with long silences says less than its length.
struct SummaryLength: Equatable {
    let words: Int
    /// The model can only write a short answer (the Apple model: about 4,000 tokens for question and answer together),
    /// so the targets stop lower.
    let isRoomLimited: Bool

    init(words: Int, isRoomLimited: Bool = false) {
        self.words = max(0, words)
        self.isRoomLimited = isRoomLimited
    }

    init(material: String, isRoomLimited: Bool = false) {
        self.init(words: Self.wordCount(material), isRoomLimited: isRoomLimited)
    }

    /// The length of a short meeting, whose summary stays as it was: `systemPrompt` is the same, character for character.
    static let short = SummaryLength(words: 0)

    /// Up to about 15 minutes of talk.
    static let shortLimit = 2_000

    /// About 140 spoken words a minute.
    static let wordsPerMinute = 140

    static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace }).count
    }

    var isShort: Bool { words < Self.shortLimit }

    /// The talk in minutes, rounded to five, for the prompt ("about 90 minutes of talk").
    var minutes: Int {
        max(5, Int((Double(words) / Double(Self.wordsPerMinute) / 5).rounded()) * 5)
    }

    /// Sentences of the summary section: 2–4 as before for a short meeting; from 3–6 at 15 minutes, 5–8 at 60, up
    /// to 7–10 (4–7 for the Apple model) from about 90 minutes.
    var summarySentences: ClosedRange<Int> {
        guard !isShort else { return 2...4 }
        let low = min(isRoomLimited ? 4 : 7, max(3, 2 + words / 2_500))
        return low...(low + 3)
    }

    /// Points of the default "Key Points" section; nil for a short meeting (no number asked, as before). One point
    /// per 600 words: 4–6 at 15 minutes, 10–15 at 45, 20–30 (8–12 for the Apple model) from about 85 minutes.
    var keyPoints: ClosedRange<Int>? {
        guard !isShort else { return nil }
        let low = min(isRoomLimited ? 8 : 20, max(4, words / 600))
        return low...(low * 3 / 2)
    }

    /// Output tokens of the final answer: `base` (what every summary had) for a short meeting; a longer one gets
    /// 2,000 plus a third of its words, never less than `base` and never more than `cap`.
    func outputTokens(base: Int, cap: Int) -> Int {
        guard !isShort else { return base }
        return min(max(base, cap), max(base, 2_000 + words / 3))
    }

    // MARK: - Reading a long text in parts

    /// Characters a token stands for in the notes, on the safe side (German takes more tokens than English).
    static let charsPerNoteToken = 3
    /// The notes of one part: never more than before, never so few that a part's tasks and decisions get lost.
    static let noteTokenRange = 250...700

    /// The tokens each of `parts` notes may take so that all of them together fit in the final pass (`finalLimit`
    /// characters). Notes of a long meeting that fit are read by the final pass as they are, instead of being
    /// condensed once more into a few lines.
    static func noteTokens(parts: Int, finalLimit: Int) -> Int {
        let share = finalLimit / charsPerNoteToken / max(1, parts)
        return min(noteTokenRange.upperBound, max(noteTokenRange.lowerBound, share))
    }

    /// About how many words fit in `tokens`, for the notes prompts.
    static func words(forTokens tokens: Int) -> Int { tokens * 3 / 5 }

    /// Consecutive notes put together for one merge, each group at most `size` characters and, when there are
    /// several notes, at least two of them, so every round leaves fewer notes. The order is kept, nothing is left out.
    static func groups(of notes: [String], size: Int) -> [[String]] {
        var groups: [[String]] = []
        var current: [String] = []
        var length = 0
        for note in notes {
            if current.count >= 2, length + note.count + 2 > size {
                groups.append(current)
                current = []
                length = 0
            }
            current.append(note)
            length += note.count + 2
        }
        if !current.isEmpty {
            // A last note alone would be merged with nothing: it joins the group before it.
            if current.count == 1, !groups.isEmpty {
                groups[groups.count - 1].append(contentsOf: current)
            } else {
                groups.append(current)
            }
        }
        return groups
    }
}

extension SummaryModel {
    /// Whether the model's answer has little room (the Apple model), so a long meeting's targets stop lower.
    var isRoomLimited: Bool {
        if case .local(.apple) = self { return true }
        return false
    }
}
