import Foundation
import NaturalLanguage

/// The languages besides German and English the user's own words are understood in (to-do days, task lines, chat
/// questions, documents). German and English have their lists in each place and always apply, first. Every other
/// language has one table per place (`TodoDateWords`, `TaskWords`, `ChatWords`, `DocumentWords`), and a table counts
/// only when the text is in its language: words are shared between languages ("due" is two in Italian, "todo" is all
/// in Spanish), so what a table finds is confirmed by the language of the whole text.
enum UserLanguage: String, CaseIterable, Sendable {
    case french = "fr", spanish = "es", italian = "it", dutch = "nl", portuguese = "pt", polish = "pl"

    /// Those among the device's languages.
    static let device: Set<UserLanguage> = Set(Locale.preferredLanguages.compactMap { UserLanguage(rawValue: String($0.prefix(2))) })

    private static let known: [NLLanguage] = [.german, .english] + allCases.map { NLLanguage(rawValue: $0.rawValue) }

    /// How likely a text is in each of the eight languages. Takes a millisecond or two: only asked after a table has
    /// a hit, never for every line.
    private static func likelihood(_ text: String) -> [String: Double] {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = known
        recognizer.processString(String(text.prefix(2000)))
        return Dictionary(uniqueKeysWithValues: recognizer.languageHypotheses(withMaximum: known.count).map { ($0.key.rawValue, $0.value) })
    }

    /// Whether the text is in one of `languages` (tables that had a hit): surely by its words, or likely and one of
    /// the device's languages. When in doubt, no.
    static func confirms(_ languages: Set<UserLanguage>, in text: String, device: Set<UserLanguage> = device) -> Bool {
        guard !languages.isEmpty else { return false }
        let found = likelihood(text)
        let sum = languages.reduce(0) { $0 + (found[$1.rawValue] ?? 0) }
        let own = (found["de"] ?? 0) + (found["en"] ?? 0)
        return sum >= 0.6 || (!languages.isDisjoint(with: device) && sum >= 0.3 && sum > own)
    }

    /// The language the text is surely in, or nil (also for German and English).
    static func sure(of text: String, minimum: Double = 0.8) -> UserLanguage? {
        guard let best = likelihood(text).max(by: { $0.value < $1.value }), best.value >= minimum else { return nil }
        return UserLanguage(rawValue: best.key)
    }

    // MARK: Comparing words

    private static let posix = Locale(identifier: "en_US_POSIX")

    /// A text as the tables are compared: case and accents aside ("Mañana" → "manana", "środa" → "sroda", "ł" → "l"),
    /// with straight apostrophes.
    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: posix)
            .replacingOccurrences(of: "ł", with: "l")
            .replacingOccurrences(of: "’", with: "'")
    }

    /// The folded words or phrases of a table's text, written with commas between them.
    static func list(_ text: String) -> [String] {
        text.split(separator: ",").map { fold($0.trimmingCharacters(in: .whitespacesAndNewlines)) }.filter { !$0.isEmpty }
    }

    static func set(_ text: String) -> Set<String> { Set(list(text)) }
}
