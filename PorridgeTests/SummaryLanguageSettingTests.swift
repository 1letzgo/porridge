import XCTest
@testable import Porridge

/// The setting "Summary Language" (`SummaryLanguage.forSummary`): Automatic writes as before, in the language of
/// what is summarized; a chosen language is the one the whole summary is written in.
@MainActor
final class SummaryLanguageSettingTests: XCTestCase {
    private let german = "Wir haben heute besprochen, dass die Heizung nächste Woche repariert wird und die Miete pünktlich gezahlt werden muss."

    private func prompts(_ language: SummaryLanguage) -> [String] {
        [
            SummaryService.systemPrompt(language, template: .general),
            SummaryService.notePrompt(language, isLink: false),
            SummaryService.notePrompt(language, isLink: true, isDocument: false),
            SummaryService.notePrompt(language, isLink: true, isDocument: true),
            SummaryService.notesPrompt(language, noun: "meeting"),
            SummaryService.notesPrompt(language, noun: "note"),
        ]
    }

    func testAutomaticKeepsTheDetectedLanguageAndTheSamePrompts() {
        let automatic = SummaryLanguage.forSummary(of: german, chosen: nil)
        let detected = SummaryLanguage.detect(in: german)
        XCTAssertEqual(automatic.code, "de")
        XCTAssertEqual(automatic.name, automatic.sourceName)
        XCTAssertEqual(prompts(automatic), prompts(detected), "Automatic writes the prompts of today, character for character")
        XCTAssertEqual(prompts(automatic), prompts(SummaryLanguage(code: "de")))
        XCTAssertTrue(SummaryService.systemPrompt(automatic).contains("The meeting was held in German. Write the whole summary in German"))
    }

    func testTheChosenLanguageIsTheOneEverythingIsWrittenIn() {
        let french = SummaryLanguage.forSummary(of: german, chosen: "fr")
        XCTAssertEqual(french.code, "fr")
        XCTAssertEqual(french.name, "French")
        XCTAssertEqual(french.sourceName, "German")
        let meeting = SummaryService.systemPrompt(french)
        XCTAssertTrue(meeting.contains("The meeting was held in German. Write the whole summary in French and in no other language"))
        XCTAssertTrue(meeting.contains("everything after it and all headings are in French"), "the title follows it")
        XCTAssertTrue(meeting.contains("## Résumé"))
        XCTAssertTrue(meeting.contains("## Actions à mener"), "the tasks follow it")
        XCTAssertTrue(meeting.contains("TAGS: <3 to 5 short keywords in French"))
        let note = SummaryService.notePrompt(french, isLink: false)
        XCTAssertTrue(note.contains("The note is written in German. Write the whole summary in French"))
        XCTAssertTrue(SummaryService.notesPrompt(french, noun: "meeting").contains("The text is in German; write the notes in French only."))
        // A saved page still gives no tasks.
        let link = SummaryService.notePrompt(french, isLink: true)
        XCTAssertTrue(link.contains("Write the whole summary in French"))
        XCTAssertFalse(link.contains("Actions à mener"))
    }

    func testChoosingTheLanguageOfTheMaterialChangesNothing() {
        XCTAssertEqual(prompts(SummaryLanguage.forSummary(of: german, chosen: "de")), prompts(SummaryLanguage(code: "de")))
    }

    func testTheSettingOffersAutomaticThenTheLanguagesInEnglish() throws {
        let options = SummaryLanguage.settingOptions
        XCTAssertEqual(options.first?.code, "")
        XCTAssertEqual(options.first?.name, "Automatic")
        XCTAssertEqual(SummaryLanguage.choices.map(SummaryLanguage.displayName), ["German", "English", "French", "Spanish", "Italian", "Dutch", "Portuguese", "Polish"],
                       "the prompts name the languages in English")
        XCTAssertEqual(options.dropFirst().map(\.name), ["German", "English", "French", "Spanish", "Italian", "Dutch", "Portuguese", "Polish"])

        let defaults = try XCTUnwrap(UserDefaults(suiteName: "SummaryLanguageSettingTests"))
        defaults.removePersistentDomain(forName: "SummaryLanguageSettingTests")
        XCTAssertNil(SummaryLanguage.chosenCode(defaults), "Automatic is the default")
        defaults.set("es", forKey: SummaryLanguage.settingKey)
        XCTAssertEqual(SummaryLanguage.chosenCode(defaults), "es")
        defaults.set("", forKey: SummaryLanguage.settingKey)
        XCTAssertNil(SummaryLanguage.chosenCode(defaults))
        defaults.set("xx", forKey: SummaryLanguage.settingKey)
        XCTAssertNil(SummaryLanguage.chosenCode(defaults), "a value this app does not offer is Automatic")
        defaults.removePersistentDomain(forName: "SummaryLanguageSettingTests")
    }
}
