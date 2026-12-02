import XCTest
@testable import Porridge

/// The vocabulary: the list of names and terms, the terms of one recording, the careful respelling of a transcript
/// and the line that tells the summary's model how they are spelled.
final class VocabularyTests: XCTestCase {
    /// Knows the words it is given as ordinary words, whatever their capitals.
    private struct Words: Vocabulary.WordChecker {
        let ordinary: Set<String>

        init(_ words: String...) { ordinary = Set(words.map { $0.lowercased() }) }

        func isOrdinaryWord(_ word: String) -> Bool { ordinary.contains(word.lowercased()) }
        func isOrdinaryAsWritten(_ word: String) -> Bool { ordinary.contains(word) }
    }

    private func respell(_ text: String, _ terms: [String], _ checker: (any Vocabulary.WordChecker)? = Words()) -> String {
        Vocabulary.respell(text, terms: terms, checker: checker)
    }

    // MARK: The list

    func testListIsTrimmedDeduplicatedAndKeepsItsOrder() {
        let text = "  Müller \n\nLetzGo\nmüller\n   \nAnna   Berger\n" + String(repeating: "x", count: 61)
        XCTAssertEqual(Vocabulary.parse(text), ["Müller", "LetzGo", "Anna Berger"])
        XCTAssertFalse(Vocabulary.isOverLimit(text))
    }

    func testListIsCapped() {
        let many = (1...250).map { "Term\($0)" }.joined(separator: "\n")
        XCTAssertEqual(Vocabulary.parse(many).count, Vocabulary.maxTerms)
        XCTAssertEqual(Vocabulary.parse(many).last, "Term200")
        XCTAssertTrue(Vocabulary.isOverLimit(many))
        XCTAssertFalse(Vocabulary.isOverLimit((1...200).map { "Term\($0)" }.joined(separator: "\n")))
    }

    func testStoreKeepsTheListAndTheSharedStorageWins() {
        let name = "VocabularyTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let local = VocabularyStore(defaults: defaults, cloud: nil)
        XCTAssertEqual(local.terms, [])
        local.save("Müller\n\n LetzGo \nmüller")
        XCTAssertEqual(local.terms, ["Müller", "LetzGo"])
        XCTAssertEqual(local.text, "Müller\nLetzGo")

        let cloud = MemoryKeyValueSync()
        let synced = VocabularyStore(defaults: defaults, cloud: cloud)
        XCTAssertEqual(synced.terms, ["Müller", "LetzGo"], "nothing shared yet: this device's list")
        cloud.changeExternally(VocabularyStore.key, ["Kubernetes"])
        XCTAssertEqual(synced.terms, ["Kubernetes"], "another device saved a list")
        synced.save("Porridge")
        XCTAssertEqual(cloud.array(forKey: VocabularyStore.key) as? [String], ["Porridge"])
        XCTAssertEqual(local.terms, ["Porridge"])
    }

    // MARK: The terms of one recording

    func testTermsOfARecordingInOrderWithFirstNamesAndWithoutAddresses() {
        let terms = Vocabulary.terms(
            list: ["LetzGo", " Kubernetes ", "mara@example.com"],
            attendees: ["Anna Berger", "jan.peters@example.com", "Dr. Ines Vogt", "Berger, Tom", "Li"],
            voices: ["Anna", "Mehmet Yılmaz", "letzgo"]
        )
        XCTAssertEqual(terms, ["LetzGo", "Kubernetes", "Anna Berger", "Anna", "Dr. Ines Vogt", "Berger, Tom", "Li", "Mehmet Yılmaz", "Mehmet"])
        XCTAssertFalse(terms.contains { $0.contains("@") })
    }

    func testTermsAreEmptyWithoutAnything() {
        XCTAssertEqual(Vocabulary.terms(list: [], attendees: [], voices: []), [])
        XCTAssertEqual(Vocabulary.terms(list: ["", "  "], attendees: [""], voices: []), [])
    }

    func testTheUsersSpellingWinsOverACalendarsName() {
        XCTAssertEqual(Vocabulary.terms(list: ["Anna BERGER"], attendees: ["Anna Berger"]), ["Anna BERGER", "Anna"])
    }

    func testBareFirstNamesAreOnlyThoseOfInvitedPeopleNobodyElseNamed() {
        let attendees = ["Mark Weber", "Rose Lang", "Anna Berger", "Élodie Martin", "Li"]
        XCTAssertEqual(Vocabulary.bareFirstNames(list: [], attendees: attendees), ["mark", "rose", "anna", "elodie"])
        XCTAssertEqual(
            Vocabulary.bareFirstNames(list: ["mark"], attendees: attendees + ["Rose"], voices: ["Anna"]), ["elodie"],
            "in the user's list, somebody's whole name, a known voice: not bare")
        XCTAssertEqual(Vocabulary.bareFirstNames(list: ["Mark"], attendees: [], voices: ["Rose Lang"]), [], "voices are never bare")
    }

    // MARK: Respelling

    func testABareFirstNameThatIsAnOrdinaryWordKeepsItsSmallLetters() {
        let attendees = ["Mark Weber", "Rose Lang", "Timo Jäger"]
        let terms = Vocabulary.terms(list: [], attendees: attendees)
        let bare = Vocabulary.bareFirstNames(list: [], attendees: attendees)
        let checker = Words("mark", "rose", "words")
        func careful(_ text: String, _ checker: (any Vocabulary.WordChecker)?) -> String {
            Vocabulary.respell(text, terms: terms, bareFirstNames: bare, checker: checker)
        }
        XCTAssertEqual(careful("please mark my words, a rose for timo", checker), "please mark my words, a rose for Timo")
        XCTAssertEqual(careful("then mark weber and rose lang said", checker), "then Mark Weber and Rose Lang said", "the full name: always")
        XCTAssertEqual(careful("then Mark and Rose said", checker), "then Mark and Rose said", "already right")
        XCTAssertEqual(careful("frag timo und herrn jager", nil), "frag timo und herrn jager", "no dictionary: a bare first name is left alone")
        XCTAssertEqual(careful("frag timo jager", nil), "frag Timo Jäger", "no dictionary: the full name still")
        XCTAssertEqual(careful("das ist Marc", Words()), "das ist Marc", "four letters: never guessed")

        // The same names from the user's list or a voice keep the rule "always".
        XCTAssertEqual(Vocabulary.respell("please mark my words", terms: ["Mark"], checker: checker), "please Mark my words")
        let voiced = Vocabulary.bareFirstNames(list: [], attendees: attendees, voices: ["Mark"])
        XCTAssertEqual(Vocabulary.respell("please mark my words", terms: terms, bareFirstNames: voiced, checker: checker), "please Mark my words")
    }

    func testCapitalsAndUmlautsArePutRightEvenWithoutAChecker() {
        XCTAssertEqual(respell("wir nutzen porridge und letzgo", ["Porridge", "LetzGo"], nil), "wir nutzen Porridge und LetzGo")
        XCTAssertEqual(respell("Herr Muller und Frau Jager kommen", ["Müller", "Jäger"], nil), "Herr Müller und Frau Jäger kommen")
        XCTAssertEqual(respell("Das sagt Rene Francois", ["René", "François"], nil), "Das sagt René François")
        XCTAssertEqual(respell("Herr Müller kommt", ["Müller"], nil), "Herr Müller kommt", "already right")
    }

    func testACloseWordBecomesTheTermOnlyWithAChecker() {
        XCTAssertEqual(respell("Wir nehmen Parakeat dafür", ["Parakeet"]), "Wir nehmen Parakeet dafür")
        XCTAssertEqual(respell("Wir nehmen Parakeat dafür", ["Parakeet"], nil), "Wir nehmen Parakeat dafür", "no dictionary: only capitals and accents")
        XCTAssertEqual(respell("Frau Mueller ruft an", ["Müller"]), "Frau Müller ruft an")
    }

    func testDistanceGrowsWithTheLengthOfTheTerm() {
        XCTAssertEqual(Vocabulary.allowedDistance(letters: 4), 0)
        XCTAssertEqual(Vocabulary.allowedDistance(letters: 5), 1)
        XCTAssertEqual(Vocabulary.allowedDistance(letters: 8), 1)
        XCTAssertEqual(Vocabulary.allowedDistance(letters: 9), 2)
        XCTAssertEqual(respell("auf Kubanetes läuft es", ["Kubernetes"]), "auf Kubernetes läuft es", "two letters off a long term")
        XCTAssertEqual(respell("auf Kubanetis läuft es", ["Kubernetes"]), "auf Kubanetis läuft es", "three letters off")
        XCTAssertEqual(respell("Herr Mallar kommt", ["Müller"]), "Herr Mallar kommt", "two letters off a short term")
        XCTAssertEqual(respell("mit Anne und Hans", ["Anna"]), "mit Anne und Hans", "a term of four letters is never guessed")
    }

    func testAnOrdinaryWordIsNeverReplaced() {
        let checker = Words("Meter", "lang", "Miller", "Butter")
        XCTAssertEqual(respell("Der Meter ist lang", ["Meier"], checker), "Der Meter ist lang")
        XCTAssertEqual(respell("Der Meter ist lang", ["Meier"], Words()), "Der Meier ist lang", "the same word, unknown to the checker")
        XCTAssertEqual(respell("mit Butter bitte", ["Bütter"], checker), "mit Bütter bitte", "the term itself without its umlaut: always")
    }

    func testShortWordsAreNeverTouched() {
        XCTAssertEqual(respell("ana und li sind da", ["Ana", "Li"]), "ana und li sind da")
        XCTAssertEqual(respell("ana und li sind da", ["Ana", "Li"], nil), "ana und li sind da")
        XCTAssertEqual(respell("dann kommt li wei dazu", ["Li Wei"], nil), "dann kommt Li Wei dazu", "a whole name of several words is one run")
    }

    func testAWordThatIsAnotherTermOrTheTermWithAnEndingStays() {
        XCTAssertEqual(respell("Maria und Mario kommen", ["Maria", "Mario"]), "Maria und Mario kommen")
        XCTAssertEqual(respell("Müllers Auto und Mullers Hund", ["Müller"]), "Müllers Auto und Mullers Hund")
        XCTAssertEqual(respell("Das ist Muller's Idee", ["Müller"]), "Das ist Muller's Idee")
    }

    func testTwoTermsEquallyCloseLeaveTheWordAlone() {
        XCTAssertEqual(respell("Herr Meiar kommt", ["Meier", "Meiax"]), "Herr Meiar kommt")
        XCTAssertEqual(respell("Herr Meiar kommt", ["Meier", "Mayer"]), "Herr Meier kommt", "the closer one")
    }

    func testTermsOfSeveralWords() {
        XCTAssertEqual(respell("dann sagt anna berger nichts", ["Anna Berger"], nil), "dann sagt Anna Berger nichts")
        XCTAssertEqual(respell("dann sagt Anna Bergar nichts", ["Anna Berger"]), "dann sagt Anna Berger nichts")
        XCTAssertEqual(respell("dann sagt Anna Bergar nichts", ["Anna Berger"], Words("Bergar")), "dann sagt Anna Bergar nichts")
        XCTAssertEqual(respell("dann sagt Anna, Bergar nichts", ["Anna Berger"]), "dann sagt Anna, Bergar nichts", "a comma between: not one name")
        XCTAssertEqual(respell("visual studio code öffnen", ["Visual Studio Code"], nil), "Visual Studio Code öffnen")
    }

    func testATermHeardAsMoreOrFewerWords() {
        XCTAssertEqual(respell("das macht Letz Go schon", ["LetzGo"], Words("Go")), "das macht LetzGo schon")
        XCTAssertEqual(respell("das macht Letz Go schon", ["LetzGo"], nil), "das macht Letz Go schon", "no dictionary")
        XCTAssertEqual(respell("we are now here", ["Nowhere"], Words("now", "here")), "we are now here", "two ordinary words")
        XCTAssertEqual(respell("frag Annalena bitte", ["Anna Lena"]), "frag Anna Lena bitte")
    }

    func testPunctuationAndSpacingAreKept() {
        XCTAssertEqual(respell("  „muller“,  sagte (jager).\nUnd parakeat?", ["Müller", "Jäger", "Parakeet"]), "  „Müller“,  sagte (Jäger).\nUnd Parakeet?")
        XCTAssertEqual(respell("", ["Müller"]), "")
        XCTAssertEqual(respell(" … ", ["Müller"]), " … ")
        XCTAssertEqual(respell("Code M0ller gilt", ["Müller"]), "Code M0ller gilt", "a word with a digit is no misheard name")
    }

    func testSegmentsKeepTheirTimesSpeakersAndIds() {
        let segments = [
            TranscriptSegment(speakerId: "a", start: 0, end: 2.5, text: "Hallo Herr Muller"),
            TranscriptSegment(speakerId: nil, start: 2.5, end: 4, text: "Guten Tag"),
        ]
        let out = Vocabulary.respell(segments, terms: ["Müller"], checker: nil)
        XCTAssertEqual(out.map(\.text), ["Hallo Herr Müller", "Guten Tag"])
        XCTAssertEqual(out.map(\.id), segments.map(\.id))
        XCTAssertEqual(out.map(\.start), [0, 2.5])
        XCTAssertEqual(out.map(\.end), [2.5, 4])
        XCTAssertEqual(out.map(\.speakerId), ["a", nil])
        XCTAssertEqual(Vocabulary.respell(segments, terms: [], checker: nil), segments)
    }

    func testEditDistance() {
        XCTAssertEqual(Vocabulary.editDistance("muller", "muller", limit: 2), 0)
        XCTAssertEqual(Vocabulary.editDistance("muller", "miller", limit: 2), 1)
        XCTAssertEqual(Vocabulary.editDistance("muller", "mueller", limit: 2), 1)
        XCTAssertEqual(Vocabulary.editDistance("kubanetes", "kubernetes", limit: 2), 2)
        XCTAssertEqual(Vocabulary.editDistance("abc", "xyz", limit: 1), 2, "over the limit: limit + 1")
        XCTAssertEqual(Vocabulary.folded("MÜLLER François"), "muller francois")
    }

    func testDictionaryForALanguage() {
        let available = ["en_US", "en_GB", "de", "fr_FR", "fr_CA"]
        XCTAssertEqual(SystemWordChecker.dictionary(for: "de", among: available, region: "DE"), "de")
        XCTAssertEqual(SystemWordChecker.dictionary(for: "en", among: available, region: "GB"), "en_GB")
        XCTAssertEqual(SystemWordChecker.dictionary(for: "en", among: available, region: "DE"), "en_GB", "the first of the language")
        XCTAssertEqual(SystemWordChecker.dictionary(for: "fr", among: available, region: nil), "fr_CA")
        XCTAssertNil(SystemWordChecker.dictionary(for: "pl", among: available, region: "PL"))
    }

    // MARK: The summary

    func testPromptLineNamesTheTerms() {
        XCTAssertEqual(
            Vocabulary.promptLine(["Müller", "LetzGo"]),
            "\nThese names and terms are spelled (use them only where they occur): Müller, LetzGo"
        )
    }

    func testPromptLineIsAbsentWithoutTerms() {
        XCTAssertEqual(Vocabulary.promptLine([]), "")
        XCTAssertEqual(Vocabulary.promptLine(["", "  "]), "")
    }

    func testPromptLineIsCapped() {
        let line = Vocabulary.promptLine((1...150).map { "Term\($0)" })
        XCTAssertTrue(line.hasSuffix("Term\(Vocabulary.promptCap)"))
        XCTAssertFalse(line.contains("Term\(Vocabulary.promptCap + 1),"))
        XCTAssertEqual(line.components(separatedBy: ", ").count, Vocabulary.promptCap)
        XCTAssertEqual(line.components(separatedBy: "\n").count, 2, "one line")
    }

    @MainActor
    func testEveryPartOfALongTranscriptReadsTheSpelling() {
        let header = "Date: today" + Vocabulary.promptLine(["Müller"])
        let parts = SummaryService.partPrompts(of: String(repeating: "Ein Satz über Müller.\n", count: 60), header: header, size: 300)
        XCTAssertGreaterThan(parts.count, 1)
        XCTAssertTrue(parts.allSatisfy { $0.hasPrefix(header) })
    }
}
