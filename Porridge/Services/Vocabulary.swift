import Foundation
import NaturalLanguage
import SwiftData
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// The names and terms Porridge should spell the user's way (Settings, Recording › Transcription › Vocabulary): the
/// list itself, the terms of one recording (the list, the people invited to its appointment, the known voices), the
/// line that tells the summary's model how they are spelled, and the careful respelling of a transcript. Nothing here
/// touches the audio or a model field; the terms go only where the transcript and the summary's prompt already go.
enum Vocabulary {
    /// The most terms the user's list keeps (it syncs through the small key-value storage).
    static let maxTerms = 200
    /// A longer line is no name or term.
    static let maxTermLength = 60
    /// The most terms named to the summary's model: the Apple model has room for about 4,000 tokens in all.
    static let promptCap = 60
    /// The most terms handed to Apple's speech model as contextual strings.
    static let contextCap = 100
    /// A word of the transcript shorter than this is never touched.
    static let minWordLength = 4

    // MARK: - The list

    /// The terms of a text with one term per line: trimmed, empty and overlong lines dropped, each once (the first
    /// spelling wins), at most `maxTerms`.
    static func parse(_ text: String) -> [String] {
        Array(unique(text.components(separatedBy: .newlines).map(clean).filter { !$0.isEmpty && $0.count <= maxTermLength })
            .prefix(maxTerms))
    }

    /// Whether the text holds more terms than the list keeps (the settings say so only then).
    static func isOverLimit(_ text: String) -> Bool {
        unique(text.components(separatedBy: .newlines).map(clean).filter { !$0.isEmpty && $0.count <= maxTermLength }).count > maxTerms
    }

    /// The list as the settings show it: "None added", "1 term", "12 terms".
    static func countText(_ count: Int) -> String {
        switch count {
        case 0: String(localized: "None added")
        case 1: String(localized: "1 term")
        default: String(localized: "\(count) terms")
        }
    }

    // MARK: - The terms of one recording

    /// The terms for one recording, in a stable order: the user's list, then the people invited to its appointment,
    /// then the known voices; people with their full name and their first name. Never an e-mail address. Each term
    /// once (compared without case; the first spelling wins, so the user's list decides).
    static func terms(list: [String], attendees: [String] = [], voices: [String] = []) -> [String] {
        unique(list.map(clean) + (attendees + voices).flatMap(personTerms)).filter { !$0.isEmpty && !$0.contains("@") }
    }

    /// The terms of `terms(list:attendees:voices:)` that are nothing but the first name of an invited person, folded
    /// (`folded`): a first name the user did not write down, that no voice is called and that is nobody's whole name.
    /// Such a name is often an ordinary word too ("Mark", "Rose"), so `respell` is careful with it.
    static func bareFirstNames(list: [String], attendees: [String] = [], voices: [String] = []) -> Set<String> {
        let wanted = Set((list + voices + attendees).map { folded(clean($0)) })
        let firsts = attendees.map(personTerms).filter { $0.count == 2 }.map { folded($0[1]) }
        return Set(firsts).subtracting(wanted)
    }

    /// A person's full name and first name. A name with a comma ("Berger, Anna") is kept whole only, a title
    /// ("Dr.") or an initial is no first name.
    static func personTerms(_ raw: String) -> [String] {
        let name = clean(raw)
        guard !name.isEmpty, !name.contains("@") else { return [] }
        let words = name.split(separator: " ")
        guard words.count > 1, !name.contains(","), let first = words.first, first.count >= 2, !first.hasSuffix("."),
              first.allSatisfy({ $0.isLetter || $0 == "-" }) else { return [name] }
        return [name, String(first)]
    }

    /// The terms of a recording as the app knows them: the stored list, the people invited to the appointment the
    /// note was recorded for (none for `nil` or a note without one), and the names of the voices in `context`.
    @MainActor
    static func terms(for note: Note?, in context: ModelContext?, store: VocabularyStore = .shared) -> [String] {
        let voices = (try? context?.fetch(FetchDescriptor<VoiceProfile>(sortBy: [SortDescriptor(\.name)]))) ?? []
        return terms(list: store.terms, attendees: note.map { MeetingLinks.attendees(for: $0) } ?? [], voices: voices.map(\.name))
    }

    /// The bare first names among `terms(for:in:)` (`bareFirstNames`).
    @MainActor
    static func bareFirstNames(for note: Note?, in context: ModelContext?, store: VocabularyStore = .shared) -> Set<String> {
        guard let note else { return [] }
        let attendees = MeetingLinks.attendees(for: note)
        guard !attendees.isEmpty else { return [] }
        let voices = (try? context?.fetch(FetchDescriptor<VoiceProfile>())) ?? []
        return bareFirstNames(list: store.terms, attendees: attendees, voices: voices.map(\.name))
    }

    private static func clean(_ term: String) -> String {
        term.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func unique(_ terms: [String]) -> [String] {
        var seen = Set<String>()
        return terms.filter { seen.insert($0.lowercased()).inserted }
    }

    // MARK: - The summary

    /// The line of the summary's prompt on spelling, with a leading line break; empty without terms. At most
    /// `promptCap` terms.
    static func promptLine(_ terms: [String]) -> String {
        let named = terms.map(clean).filter { !$0.isEmpty }.prefix(promptCap)
        guard !named.isEmpty else { return "" }
        return "\nThese names and terms are spelled (use them only where they occur): \(named.joined(separator: ", "))"
    }

    // MARK: - Respelling

    /// Tells whether a word is a correctly spelled ordinary word of the transcript's language: such a word is never
    /// respelled (`SystemWordChecker`; tests pass their own).
    protocol WordChecker {
        func isOrdinaryWord(_ word: String) -> Bool
        /// Whether the word is correct exactly as written ("mark", not "Mark"): asked before a bare first name gets
        /// its capital.
        func isOrdinaryAsWritten(_ word: String) -> Bool
    }

    /// The segments with the terms spelled the user's way; ids, speakers and times stay as they are.
    static func respell(_ segments: [TranscriptSegment], terms: [String], bareFirstNames: Set<String> = [], checker: (any WordChecker)?) -> [TranscriptSegment] {
        let speller = Speller(terms: terms, bareFirstNames: bareFirstNames, checker: checker)
        guard !speller.isEmpty else { return segments }
        return segments.map { segment in
            var segment = segment
            segment.text = speller.respell(segment.text)
            return segment
        }
    }

    /// A text with the terms spelled the user's way. A word (or a run of words) is respelled when it is a term
    /// written with other capitals or without its accents and umlauts, or when it is very close to a term (one
    /// letter off for a term of five letters or more, two for nine or more) and `checker` does not know it as an
    /// ordinary word. Without a checker only capitals, accents and umlauts are put right. Words shorter than
    /// `minWordLength`, punctuation and spacing are never touched (a term heard as two words becomes one word).
    /// `bareFirstNames` (`Vocabulary.bareFirstNames`, folded): a term that is only an invited person's first name
    /// gets its capital or accent only when the checker does not know the word in small letters as an ordinary word
    /// ("mark my words" stays), and never without a checker.
    static func respell(_ text: String, terms: [String], bareFirstNames: Set<String> = [], checker: (any WordChecker)?) -> String {
        let speller = Speller(terms: terms, bareFirstNames: bareFirstNames, checker: checker)
        return speller.isEmpty ? text : speller.respell(text)
    }

    /// Lowercased, without accents and umlauts.
    static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    /// How far a word may be from a term of this many letters and still be taken for it.
    static func allowedDistance(letters: Int) -> Int {
        letters >= 9 ? 2 : (letters >= 5 ? 1 : 0)
    }

    /// The number of single-letter changes (insert, delete, replace) between two texts; `limit + 1` once it is more
    /// than `limit`.
    static func editDistance(_ a: String, _ b: String, limit: Int) -> Int {
        let a = Array(a), b = Array(b)
        guard abs(a.count - b.count) <= limit else { return limit + 1 }
        if a.isEmpty || b.isEmpty { return max(a.count, b.count) }
        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            var best = current[0]
            for j in 1...b.count {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                best = min(best, current[j])
            }
            if best > limit { return limit + 1 }
            swap(&previous, &current)
        }
        return previous[b.count]
    }

    /// The endings a name takes in a sentence ("Müllers", "Annas'"): such a word is the term, not a mistake.
    private static let endings = ["s", "es", "n", "en", "e", "'s", "’s"]

    private struct Term {
        /// The words as the user spells them.
        let words: [String]
        let foldedWords: [String]
        /// All words folded, without spaces.
        let joined: String
        /// How many letters the term has.
        let letters: Int
    }

    /// A piece of the text between two spaces: the word and what stands around it (quotes, brackets, punctuation).
    private struct Token {
        var lead: String
        var core: String
        var trail: String
        /// Folded once; empty for a token without a letter.
        var folded: String
        var isWord: Bool
    }

    private final class Speller {
        private let terms: [Term]
        /// By the folded words with one space between them, and by the folded words without spaces.
        private let exact: [String: Term]
        private let byJoined: [String: [Term]]
        /// Folded single words of all terms: a word that is one of them is never taken for another term.
        private let known: Set<String>
        private let checker: (any WordChecker)?
        private let bareFirstNames: Set<String>
        private var ordinary: [String: Bool] = [:]
        private let longest: Int

        var isEmpty: Bool { terms.isEmpty }

        init(terms: [String], bareFirstNames: Set<String>, checker: (any WordChecker)?) {
            self.bareFirstNames = bareFirstNames
            var seen = Set<String>()
            self.terms = terms.compactMap { raw -> Term? in
                let words = raw.split(whereSeparator: \.isWhitespace).map(String.init)
                let folded = words.map(Vocabulary.folded)
                let joined = folded.joined()
                let letters = joined.filter(\.isLetter).count
                guard !words.isEmpty, letters >= Vocabulary.minWordLength,
                      seen.insert(folded.joined(separator: " ")).inserted else { return nil }
                return Term(words: words, foldedWords: folded, joined: joined, letters: letters)
            }
            exact = Dictionary(self.terms.map { ($0.foldedWords.joined(separator: " "), $0) }, uniquingKeysWith: { first, _ in first })
            byJoined = Dictionary(grouping: self.terms, by: \.joined)
            known = Set(self.terms.flatMap(\.foldedWords) + self.terms.map(\.joined))
            self.checker = checker
            longest = self.terms.map(\.words.count).max() ?? 0
        }

        func respell(_ text: String) -> String {
            // Pieces and the spacing between them, kept exactly: pieces[i] is followed by gaps[i].
            var pieces: [Token] = []
            var gaps: [String] = []
            var lead = ""
            var current = ""
            var gap = ""
            for character in text {
                if character.isWhitespace {
                    if current.isEmpty, pieces.isEmpty { lead.append(character) } else { gap.append(character) }
                } else {
                    if !gap.isEmpty {
                        pieces.append(Self.token(current))
                        gaps.append(gap)
                        current = ""
                        gap = ""
                    }
                    current.append(character)
                }
            }
            if !current.isEmpty {
                pieces.append(Self.token(current))
                gaps.append(gap)
            }
            guard !pieces.isEmpty else { return text }

            var result = lead
            var index = 0
            while index < pieces.count {
                if let hit = match(at: index, in: pieces) {
                    if hit.replacement.count == hit.length {
                        // Word for word: the spacing and the punctuation of every word stay.
                        for offset in 0..<hit.length {
                            let piece = pieces[index + offset]
                            result += piece.lead + hit.replacement[offset] + piece.trail + gaps[index + offset]
                        }
                    } else {
                        // Heard as more or fewer words than the term has: the term stands in their place.
                        let last = index + hit.length - 1
                        result += pieces[index].lead + hit.replacement.joined(separator: " ") + pieces[last].trail + gaps[last]
                    }
                    index += hit.length
                } else {
                    let piece = pieces[index]
                    result += piece.lead + piece.core + piece.trail + gaps[index]
                    index += 1
                }
            }
            return result
        }

        private static func token(_ raw: String) -> Token {
            guard let first = raw.firstIndex(where: { $0.isLetter || $0.isNumber }),
                  let last = raw.lastIndex(where: { $0.isLetter || $0.isNumber }) else {
                return Token(lead: raw, core: "", trail: "", folded: "", isWord: false)
            }
            let core = String(raw[first...last])
            return Token(
                lead: String(raw[..<first]), core: core, trail: String(raw[raw.index(after: last)...]),
                folded: Vocabulary.folded(core), isWord: core.contains(where: \.isLetter)
            )
        }

        /// The term the words from `index` on are, with how many words it takes; the longest run first.
        private func match(at index: Int, in pieces: [Token]) -> (length: Int, replacement: [String])? {
            guard pieces[index].isWord else { return nil }
            let most = min(longest + 1, pieces.count - index)
            guard most >= 1 else { return nil }
            for length in stride(from: most, through: 1, by: -1) {
                let run = Array(pieces[index..<(index + length)])
                // A run is words that stand together: nothing but spaces between them.
                guard run.allSatisfy(\.isWord), run.dropLast().allSatisfy(\.trail.isEmpty), run.dropFirst().allSatisfy(\.lead.isEmpty) else { continue }
                if let words = term(for: run) {
                    // Already spelled that way: nothing to do, and nothing shorter to look for in it.
                    if words == run.map(\.core) { return nil }
                    return (length, words)
                }
            }
            return nil
        }

        private func term(for run: [Token]) -> [String]? {
            let folded = run.map(\.folded)
            let joined = folded.joined()
            let letters = joined.filter(\.isLetter).count
            guard letters >= Vocabulary.minWordLength else { return nil }

            // The term itself, with other capitals or without its accents: always.
            if let term = exact[folded.joined(separator: " ")] {
                // But a bare first name of an invited person: not when the word is an ordinary one in small letters
                // ("mark"), and not without a dictionary to ask.
                if run.count == 1, bareFirstNames.contains(joined), run[0].core != term.words[0] {
                    guard let checker, !checker.isOrdinaryAsWritten(run[0].core.lowercased()) else { return nil }
                }
                return term.words
            }
            // The term heard as more or fewer words ("Letz Go" for "LetzGo"): only when not every word of the run is
            // an ordinary word, and never without a checker.
            if checker != nil, let split = byJoined[joined]?.first(where: { $0.words.count != run.count }),
               run.contains(where: { !isOrdinary($0.core) }) {
                return split.words
            }

            // Close to a term, word for word.
            guard checker != nil else { return nil }
            // A run that is itself made of the terms' words is no mistake for another term.
            if run.count == 1, known.contains(joined) { return nil }
            var best: (term: Term, distance: Int)?
            var isAmbiguous = false
            for term in terms where term.words.count == run.count {
                let limit = Vocabulary.allowedDistance(letters: term.letters)
                guard limit > 0, abs(term.joined.count - joined.count) <= limit else { continue }
                var total = 0
                var fits = true
                for (word, piece) in zip(term.foldedWords, run) {
                    guard word != piece.folded else { continue }
                    // A word that differs has to be long enough, no ordinary word, no number, and not the term with
                    // an ending ("Müllers").
                    guard piece.core.count >= Vocabulary.minWordLength, piece.core.allSatisfy({ $0.isLetter || $0 == "-" || $0 == "'" || $0 == "’" }),
                          !known.contains(piece.folded), !Self.isInflected(piece.folded, of: word) else {
                        fits = false
                        break
                    }
                    // Each word by its own length too: a short word of a long name is not two letters off.
                    let wordLimit = min(limit, Vocabulary.allowedDistance(letters: word.filter(\.isLetter).count))
                    let distance = Vocabulary.editDistance(word, piece.folded, limit: wordLimit)
                    total += distance
                    if distance > wordLimit || total > limit {
                        fits = false
                        break
                    }
                }
                guard fits, total > 0 else { continue }
                if let current = best {
                    if total < current.distance {
                        best = (term, total)
                        isAmbiguous = false
                    } else if total == current.distance {
                        isAmbiguous = true
                    }
                } else {
                    best = (term, total)
                }
            }
            // Two terms equally close: nobody knows which was said.
            guard let best, !isAmbiguous else { return nil }
            // Asked last: the spelling checker is the slow part.
            for (word, piece) in zip(best.term.foldedWords, run) where word != piece.folded {
                if isOrdinary(piece.core) { return nil }
            }
            return best.term.words
        }

        private static func isInflected(_ word: String, of term: String) -> Bool {
            guard word.hasPrefix(term) else { return false }
            return Vocabulary.endings.contains(String(word.dropFirst(term.count)))
        }

        private func isOrdinary(_ word: String) -> Bool {
            guard let checker else { return true }
            if let known = ordinary[word] { return known }
            let answer = checker.isOrdinaryWord(word)
            ordinary[word] = answer
            return answer
        }
    }
}

// MARK: - The stored list

/// The user's list, in the defaults and in the key-value storage the devices share (where the app has it), so it
/// follows to the other devices like the rewrite presets. No model field.
struct VocabularyStore {
    static let key = "vocabularyTerms"

    static var shared: VocabularyStore { VocabularyStore(defaults: .standard, cloud: CloudKeyValue.store) }

    let defaults: UserDefaults
    let cloud: (any KeyValueSync)?

    /// The terms, in the user's order. The shared storage wins when it has a list (another device saved one).
    var terms: [String] {
        if let list = cloud?.array(forKey: Self.key) as? [String] { return Vocabulary.parse(list.joined(separator: "\n")) }
        return Vocabulary.parse((defaults.stringArray(forKey: Self.key) ?? []).joined(separator: "\n"))
    }

    /// The list as the settings edit it: one term per line.
    var text: String { terms.joined(separator: "\n") }

    /// Keeps the terms of a text with one term per line (`Vocabulary.parse`).
    func save(_ text: String) {
        let list = Vocabulary.parse(text)
        defaults.set(list, forKey: Self.key)
        cloud?.set(list, forKey: Self.key)
    }
}

// MARK: - The system's spelling checker

/// The system's spelling checker for one language (`UITextChecker` on iPhone and iPad, `NSSpellChecker` on the Mac).
/// A word counts as ordinary when the checker finds nothing wrong with it as written, in small letters or with a
/// capital (a German noun heard in small letters, a word at the start of a sentence).
struct SystemWordChecker: Vocabulary.WordChecker {
    private let language: String
    #if canImport(UIKit)
    private let checker = UITextChecker()
    #endif

    /// The checker for the language of `text` (or the transcription language when that is set); nil when the system
    /// has no dictionary for it, so only capitals and accents are put right.
    static func make(language: String?, text: String) -> SystemWordChecker? {
        var code = language ?? "auto"
        if code == "auto" {
            let recognizer = NLLanguageRecognizer()
            recognizer.processString(String(text.prefix(4000)))
            guard let best = recognizer.languageHypotheses(withMaximum: 1).first, best.value >= 0.6 else { return nil }
            code = best.key.rawValue
        }
        guard let dictionary = Self.dictionary(for: code, among: available) else { return nil }
        return SystemWordChecker(language: dictionary)
    }

    /// The dictionary for a language code among those the system has: the code itself ("de"), else the one of the
    /// device's region ("en_GB"), else the first of that language.
    static func dictionary(for code: String, among available: [String], region: String? = Locale.current.region?.identifier) -> String? {
        if available.contains(code) { return code }
        let matching = available.filter { $0.hasPrefix(code + "_") || $0.hasPrefix(code + "-") }
        if let region, let regional = matching.first(where: { $0.hasSuffix(region) }) { return regional }
        return matching.sorted().first
    }

    private static var available: [String] {
        #if canImport(UIKit)
        UITextChecker.availableLanguages
        #elseif canImport(AppKit)
        NSSpellChecker.shared.availableLanguages
        #else
        []
        #endif
    }

    private init(language: String) {
        self.language = language
    }

    func isOrdinaryWord(_ word: String) -> Bool {
        let forms = [word, word.lowercased(), word.prefix(1).uppercased() + word.dropFirst().lowercased()]
        var seen = Set<String>()
        return forms.filter { seen.insert($0).inserted }.contains(where: isCorrect)
    }

    func isOrdinaryAsWritten(_ word: String) -> Bool { isCorrect(word) }

    private func isCorrect(_ word: String) -> Bool {
        let range = NSRange(location: 0, length: (word as NSString).length)
        #if canImport(UIKit)
        return checker.rangeOfMisspelledWord(in: word, range: range, startingAt: 0, wrap: false, language: language).location == NSNotFound
        #elseif canImport(AppKit)
        return NSSpellChecker.shared.checkSpelling(of: word, startingAt: 0, language: language, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
        #else
        return true
        #endif
    }
}
