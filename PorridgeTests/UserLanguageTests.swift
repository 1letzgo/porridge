import XCTest
@testable import Porridge

/// The user's own words in French, Spanish, Italian, Dutch, Portuguese and Polish: days in a to-do's title, task
/// lines, chat questions and documents, each with sentences that must not count. The device's languages are German
/// and English in all of them (`languages: []`), so the text alone decides.
@MainActor
final class UserLanguageTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        calendar.firstWeekday = 2
        return calendar
    }()

    /// Wednesday 25 November 2026, 10:00 in Berlin.
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: 10))! }

    private func parse(_ title: String) -> TodoDateParser.Result? {
        TodoDateParser.parse(title, now: now, calendar: calendar, locale: Locale(identifier: "en_US"), languages: [])
    }

    /// Title, what is left of it, the day, and the time if one is named.
    private func assertDays(_ cases: [(String, String, String, String?)], file: StaticString = #filePath, line: UInt = #line) {
        for (title, rest, day, time) in cases {
            let found = parse(title)
            XCTAssertEqual(found?.title, rest, "“\(title)”", file: file, line: line)
            XCTAssertEqual(found?.dueDay, day, "“\(title)”", file: file, line: line)
            XCTAssertEqual(found?.remind, time.map { day + "T" + $0 }, "“\(title)”", file: file, line: line)
        }
    }

    private func assertNoDay(_ titles: [String], file: StaticString = #filePath, line: UInt = #line) {
        for title in titles { XCTAssertNil(parse(title), "“\(title)” is no due day", file: file, line: line) }
    }

    // MARK: Days in a title

    func testFrenchDays() {
        assertDays([
            ("Appeler maman demain", "Appeler maman", "2026-11-26", nil),
            ("Appeler maman aujourd’hui", "Appeler maman", "2026-11-25", nil),
            ("Laver les vitres après-demain", "Laver les vitres", "2026-11-27", nil),
            ("Dentiste mardi prochain à 15h30", "Dentiste", "2026-12-01", "15:30"),
            ("Envoyer le rapport d'ici vendredi", "Envoyer le rapport", "2026-11-27", nil),
            ("Arroser les plantes dans 3 jours", "Arroser les plantes", "2026-11-28", nil),
            ("Envoyer le rapport la semaine prochaine", "Envoyer le rapport", "2026-11-30", nil),
            ("Payer le loyer le 1er décembre", "Payer le loyer", "2026-12-01", nil),
            ("Payer le loyer avant le 3/12", "Payer le loyer", "2026-12-03", nil),
            ("Dentiste lundi 7 decembre a 9h", "Dentiste", "2026-12-07", "09:00"),
            ("Demain appeler maman", "Appeler maman", "2026-11-26", nil),
        ])
        assertNoDay(["Lire Le monde de demain", "Regarder Veronica Mars", "Cours de yoga tous les lundi", "Ouvert de 10h à 15h", "Demain est un autre jour", "Jeûner 16 h", "Demain à 15h"])
    }

    func testSpanishDays() {
        assertDays([
            ("Llamar a mamá mañana", "Llamar a mamá", "2026-11-26", nil),
            ("Llamar a mama manana", "Llamar a mama", "2026-11-26", nil),
            ("Comprar pan hoy", "Comprar pan", "2026-11-25", nil),
            ("Limpiar las ventanas pasado mañana", "Limpiar las ventanas", "2026-11-27", nil),
            ("Dentista el lunes a las 9", "Dentista", "2026-11-30", "09:00"),
            ("Dentista mañana a las 4 de la tarde", "Dentista", "2026-11-26", "16:00"),
            ("Regar las plantas en 3 días", "Regar las plantas", "2026-11-28", nil),
            ("Enviar el informe la próxima semana", "Enviar el informe", "2026-11-30", nil),
            ("Pagar el alquiler el 3 de diciembre", "Pagar el alquiler", "2026-12-03", nil),
            ("Pagar el alquiler antes del 3/12/2026", "Pagar el alquiler", "2026-12-03", nil),
            ("Mañana llamar a mamá", "Llamar a mamá", "2026-11-26", nil),
        ])
        assertNoDay(["Escribir la rutina de la mañana", "Clase de yoga los lunes", "Escuchar a Plácido Domingo", "Mañana es fiesta", "Salir a correr cada mañana"])
    }

    func testItalianDays() {
        assertDays([
            ("Chiamare la mamma domani", "Chiamare la mamma", "2026-11-26", nil),
            ("Dentista domani alle 15:00", "Dentista", "2026-11-26", "15:00"),
            ("Dentista venerdi alle 9", "Dentista", "2026-11-27", "09:00"),
            ("Comprare il pane oggi", "Comprare il pane", "2026-11-25", nil),
            ("Pulire le finestre dopodomani", "Pulire le finestre", "2026-11-27", nil),
            ("Innaffiare le piante tra 3 giorni", "Innaffiare le piante", "2026-11-28", nil),
            ("Inviare la relazione la prossima settimana", "Inviare la relazione", "2026-11-30", nil),
            ("Pagare l'affitto entro il 3 dicembre", "Pagare l'affitto", "2026-12-03", nil),
            ("Comprare i fiori per l'8 marzo", "Comprare i fiori", "2027-03-08", nil),
        ])
        assertNoDay(["Leggere il giornale di domani", "Corso di nuoto ogni lunedì", "Vincere la partita 3 set", "Domani è festa", "Pulire la casa in 3 giorni"])
    }

    func testDutchDays() {
        assertDays([
            ("Moeder bellen vandaag", "Moeder bellen", "2026-11-25", nil),
            ("Moeder bellen morgen", "Moeder bellen", "2026-11-26", nil),
            ("Ramen wassen overmorgen", "Ramen wassen", "2026-11-27", nil),
            ("Tandarts op vrijdag om 15.30 uur", "Tandarts", "2026-11-27", "15:30"),
            ("Boodschappen doen voor zaterdag", "Boodschappen doen", "2026-11-28", nil),
            ("Planten water geven over 3 dagen", "Planten water geven", "2026-11-28", nil),
            ("Rapport versturen volgende week", "Rapport versturen", "2026-11-30", nil),
            ("Huur betalen op 3-12", "Huur betalen", "2026-12-03", nil),
            ("Huur betalen uiterlijk 3 maart", "Huur betalen", "2027-03-03", nil),
        ])
        assertNoDay(["De krant van vrijdag lezen", "Zwemles elke maandag", "Afspraak do", "Huis schoonmaken in 3 dagen"])
    }

    func testPortugueseDays() {
        assertDays([
            ("Ligar para a mãe amanhã", "Ligar para a mãe", "2026-11-26", nil),
            ("Comprar pão hoje", "Comprar pão", "2026-11-25", nil),
            ("Lavar as janelas depois de amanhã", "Lavar as janelas", "2026-11-27", nil),
            ("Reunião na segunda às 15h", "Reunião", "2026-11-30", "15:00"),
            ("Enviar o relatório até sexta-feira", "Enviar o relatório", "2026-11-27", nil),
            ("Dentista na quinta que vem às 9", "Dentista", "2026-11-26", "09:00"),
            ("Regar as plantas em 3 dias", "Regar as plantas", "2026-11-28", nil),
            ("Enviar o relatório na próxima semana", "Enviar o relatório", "2026-11-30", nil),
            ("Pagar o boleto até dia 10", "Pagar o boleto", "2026-12-10", nil),
            ("Pagar o aluguel dia 3 de dezembro", "Pagar o aluguel", "2026-12-03", nil),
            ("Pagar o aluguel até 03/12", "Pagar o aluguel", "2026-12-03", nil),
        ])
        assertNoDay(["Tentar uma segunda", "Engatar a segunda", "Escrever o diário do dia 10", "Aula de ioga todo sábado", "Amanhã é feriado"])
    }

    func testPolishDays() {
        assertDays([
            ("Zadzwonić do mamy jutro", "Zadzwonić do mamy", "2026-11-26", nil),
            ("Kupić chleb dziś", "Kupić chleb", "2026-11-25", nil),
            ("Umyć okna pojutrze", "Umyć okna", "2026-11-27", nil),
            ("Dentysta w piątek o 15:30", "Dentysta", "2026-11-27", "15:30"),
            ("Dentysta w piatek o 15", "Dentysta", "2026-11-27", "15:00"),
            ("Wysłać raport do poniedziałku", "Wysłać raport", "2026-11-30", nil),
            ("Podlać kwiaty za 3 dni", "Podlać kwiaty", "2026-11-28", nil),
            ("Sprawdzić wyniki za tydzień", "Sprawdzić wyniki", "2026-12-02", nil),
            ("Wysłać raport w przyszłym tygodniu", "Wysłać raport", "2026-11-30", nil),
            ("Zapłacić czynsz do 3 grudnia", "Zapłacić czynsz", "2026-12-03", nil),
            ("Zapłacić czynsz do 3.12", "Zapłacić czynsz", "2026-12-03", nil),
        ])
        assertNoDay(["Basen w każdy poniedziałek", "Przeczytać książkę o 3", "Jutro jest święto", "Przygotować wydatki środy"])
    }

    func testWordsOfAnotherLanguageStayInGermanAndEnglish() {
        assertNoDay([
            "Buy a Domingo album", "Watch Veronica Mars", "Fix the segunda", "Read about Mars", "Meeting room 3 set", "Das Lied von Domani",
            "Paul und Marta im Sabato", "Order the Demain poster", "Platz für 3 Dia",
        ])
        // The longest phrase and the German and English rules as before.
        XCTAssertEqual(parse("Mama anrufen morgen um 15 Uhr")?.title, "Mama anrufen")
        XCTAssertEqual(parse("Pay rent 3/12")?.dueDay, "2027-03-12", "a number alone follows the locale")
    }

    // MARK: Task lines

    private func assertTasks(_ lines: [String], not statements: [String], file: StaticString = #filePath, line: UInt = #line) {
        for text in lines { XCTAssertNotNil(TaskDetection.taskText(of: text, languages: []), "“\(text)” is a task", file: file, line: line) }
        for text in statements { XCTAssertNil(TaskDetection.taskText(of: text, languages: []), "“\(text)” is no task", file: file, line: line) }
    }

    func testTaskLines() {
        XCTAssertEqual(TaskDetection.taskText(of: "- À faire : envoyer l'offre.", languages: []), "envoyer l'offre")
        assertTasks(["- Appeler Anne", "Acheter du lait", "Il faut réserver le vol", "Vérifier si la porte est fermée"],
                    not: ["Nous avons parlé du budget hier", "Plan de la maison", "Test de français", "Acheter une maison est cher", "Faut-il réserver ?"])
        assertTasks(["Comprar leche", "Tengo que llamar al banco", "Pendiente: enviar la oferta"],
                    not: ["Todo está bien", "Ayer lo hice todo bien en el trabajo", "Plan de negocio", "Hablamos del presupuesto"])
        assertTasks(["Comprare il latte", "Devo chiamare la banca", "Da fare: inviare l'offerta"],
                    not: ["Abbiamo parlato del budget", "Test di italiano", "Comprare una casa è difficile"])
        assertTasks(["- Melk kopen", "Tandarts bellen voor vrijdag", "We moeten de vlucht boeken"],
                    not: ["Wij hebben de melk gekocht", "Plan van aanpak", "Het was een mooie dag"])
        assertTasks(["Comprar leite", "Preciso ligar para o banco", "Tarefa: enviar a proposta"],
                    not: ["Todo mundo gostou da festa", "Falamos sobre o orçamento", "Plano de negócios"])
        assertTasks(["Kupić mleko", "Muszę zadzwonić do banku", "Do zrobienia: wysłać ofertę"],
                    not: ["Rozmawialiśmy o budżecie", "Plan lekcji na poniedziałek", "Kupić dom jest trudno"])
    }

    func testALinkAloneIsNeverATaskInAnyLanguage() {
        for text in ["Acheter https://example.com/a", "À faire : https://example.com/a", "Tarea: https://example.com", "https://example.com/comprar"] {
            XCTAssertNil(TaskDetection.taskText(of: text, languages: [.french, .spanish]), text)
        }
        let link = Note()
        link.url = "https://example.com"
        link.text = "- Acheter du lait"
        XCTAssertFalse(TaskDetection.applies(to: link))
    }

    func testEnglishAndGermanLinesStayTasks() {
        assertTasks(["Plan trip to Barcelona", "Message Di about dinner", "TODO send the offer", "Todo call mom", "Email Marco", "Order pizza margherita", "Test vorbereiten"],
                    not: ["Taken: 12 photos", "The meeting was fine"])
    }

    /// A long note in one language is read in well under the pause before it (1.2 s).
    func testALongNoteIsReadQuickly() {
        let text = (0..<400).map { "Zeile \($0) über das Wetter und den Garten im Sommer" }.joined(separator: "\n")
        _ = TaskDetection.detect(in: text)
        let start = Date()
        _ = TaskDetection.detect(in: text)
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.3)
    }

    // MARK: Chat questions

    private func query(_ question: String) -> ChatQuery { ChatQuery.parse(question, now: now, calendar: calendar) }

    private func days(_ query: ChatQuery) -> [String]? {
        query.range.map { [Todos.dueKey($0.start, calendar: calendar), Todos.dueKey($0.end, calendar: calendar)] }
    }

    func testChatQuestions() {
        let french = query("Montre-moi mes factures du mois dernier")
        XCTAssertEqual(french.documentKinds, [.invoice])
        XCTAssertEqual(days(french), ["2026-10-01", "2026-11-01"])
        XCTAssertEqual(french.words, [])
        XCTAssertEqual(days(query("Les réunions des 3 derniers jours")), ["2026-11-22", "2026-11-26"])

        let spanish = query("¿Qué tareas pendientes tengo para mañana?")
        XCTAssertEqual(spanish.kinds, [.todo])
        XCTAssertEqual(spanish.todo, .open)
        XCTAssertEqual(days(spanish), ["2026-11-26", "2026-11-27"])
        XCTAssertEqual(query("Muéstrame todos los documentos sobre el seguro").kinds, [.file], "“todos” is all")

        let italian = query("Cosa abbiamo detto nelle mie due riunioni della settimana scorsa?")
        XCTAssertEqual(italian.kinds, [.meeting], "“due” is two")
        XCTAssertEqual(days(italian), ["2026-11-16", "2026-11-23"])

        let dutch = query("Welke facturen van meer dan 100 euro heb ik?")
        XCTAssertEqual(dutch.documentKinds, [.invoice])
        XCTAssertEqual(dutch.minAmount, 100)
        XCTAssertEqual(days(query("Welke taken heb ik vandaag?")), ["2026-11-25", "2026-11-26"])

        let portuguese = query("Quais recibos acima de 50 reais eu guardei?")
        XCTAssertEqual(portuguese.documentKinds, [.receipt])
        XCTAssertEqual(portuguese.minAmount, 50)
        XCTAssertEqual(query("Quais são as minhas tarefas abertas?").todo, .open)

        let polish = query("Pokaż otwarte zadania na jutro")
        XCTAssertEqual(polish.kinds, [.todo])
        XCTAssertEqual(polish.todo, .open)
        XCTAssertEqual(days(polish), ["2026-11-26", "2026-11-27"])
        XCTAssertEqual(query("Co było na spotkaniach w zeszłym tygodniu?").range.map { Todos.dueKey($0.start, calendar: calendar) }, "2026-11-16")
    }

    func testChatSearchWordsWithoutTheEverydayOnes() {
        XCTAssertEqual(ChatRetrieval.queryWords("Qu'est-ce que j'ai noté sur le jardin ?").filter { $0 == "jardin" }, ["jardin"])
        XCTAssertEqual(ChatRetrieval.queryWords("¿Qué he guardado sobre el jardín?"), ["jardín"])
        XCTAssertEqual(ChatRetrieval.queryWords("Cosa ho salvato sul giardino?"), ["giardino"])
        XCTAssertEqual(ChatRetrieval.queryWords("Wat heb ik opgeslagen over de tuin?"), ["tuin"])
        XCTAssertEqual(ChatRetrieval.queryWords("O que eu tenho salvo sobre o jardim?"), ["jardim"])
        XCTAssertEqual(ChatRetrieval.queryWords("Co mam zapisane o ogrodzie?"), ["ogrodzie"])
        XCTAssertEqual(ChatRetrieval.since(in: "Qu'est-ce que j'ai fait hier ?", now: now, calendar: calendar),
                       calendar.date(from: DateComponents(year: 2026, month: 11, day: 24)))
    }

    func testEnglishQuestionsKeepTheirWords() {
        XCTAssertNil(ChatWords.table(for: "Photos taken in May"))
        XCTAssertNil(ChatWords.table(for: "todos due today"))
        XCTAssertNil(ChatWords.table(for: "Welche Rechnungen kamen im Mai?"))
        XCTAssertEqual(query("todos due today").kinds, [.todo])
        XCTAssertEqual(query("Photos taken in May").kinds, [.image])
        XCTAssertNil(DocumentKind.named("avis"))
        XCTAssertNil(DocumentKind.named("todo"))
        XCTAssertEqual(DocumentKind.named("Factures"), .invoice)
        XCTAssertEqual(DocumentKind.named("umowy"), .contract)
    }

    // MARK: Documents

    private func extract(_ text: String) -> DocumentInfo { DocumentExtractor.extract(from: text, now: now) }

    func testInvoices() {
        let french = extract("""
        Dupont Plomberie SARL
        12 rue de la Paix, 75002 Paris
        Facture n° 2026-118
        Date de facture : 02/03/2026
        Échéance : 01/04/2026
        Total HT 1 000,00 €
        TVA 20 % 200,00 €
        Net à payer 1 200,00 €
        """)
        XCTAssertEqual(french, DocumentInfo(kind: .invoice, day: "2026-03-02", correspondent: "Dupont Plomberie SARL", amount: "1200.00 EUR"))

        let spanish = extract("""
        Fontanería García S.L.
        Factura n.º 118
        Fecha de factura: 2 de marzo de 2026
        Vencimiento: 1 de abril de 2026
        Base imponible 1.000,00 €
        IVA 21 % 210,00 €
        Total (IVA incluido) 1.210,00 €
        """)
        XCTAssertEqual(spanish, DocumentInfo(kind: .invoice, day: "2026-03-02", correspondent: "Fontanería García S.L.", amount: "1210.00 EUR"))

        let italian = extract("""
        Idraulica Rossi S.r.l.
        Fattura n. 118
        Data fattura: 02/03/2026
        Scadenza: 01/04/2026
        Imponibile 1.000,00 €
        IVA 22% 220,00 €
        Totale da pagare 1.220,00 €
        """)
        XCTAssertEqual(italian, DocumentInfo(kind: .invoice, day: "2026-03-02", correspondent: "Idraulica Rossi S.r.l.", amount: "1220.00 EUR"))

        let dutch = extract("""
        Loodgieter Jansen B.V.
        Factuurnummer 118
        Factuurdatum: 02-03-2026
        Vervaldatum: 01-04-2026
        Subtotaal € 1.000,00
        btw 21% € 210,00
        Totaal te betalen € 1.210,00
        """)
        XCTAssertEqual(dutch, DocumentInfo(kind: .invoice, day: "2026-03-02", correspondent: "Loodgieter Jansen B.V.", amount: "1210.00 EUR"))

        let portuguese = extract("""
        Encanamentos Silva Ltda
        Nota fiscal número 118
        Data de emissão: 02/03/2026
        Vencimento: 01/04/2026
        Desconto R$ 10,00
        Valor total a pagar R$ 1.234,56
        """)
        XCTAssertEqual(portuguese, DocumentInfo(kind: .invoice, day: "2026-03-02", correspondent: "Encanamentos Silva Ltda", amount: "1234.56 BRL"))

        let polish = extract("""
        Hydraulika Kowalski Sp. z o.o.
        Faktura VAT nr 118
        Data wystawienia: 2 marca 2026
        Termin płatności: 01.04.2026
        Razem netto 1 000,00 zł
        VAT 23% 230,00 zł
        Do zapłaty 1 230,00 zł
        """)
        XCTAssertEqual(polish, DocumentInfo(kind: .invoice, day: "2026-03-02", correspondent: "Hydraulika Kowalski Sp. z o.o.", amount: "1230.00 PLN"))
    }

    func testOtherKinds() {
        XCTAssertEqual(extract("Contrat de location entre les soussignés, le bailleur et le locataire").kind, .contract)
        XCTAssertEqual(extract("Agencia Tributaria. Resolución sobre su solicitud, notificación de la liquidación provisional").kind, .notice)
        XCTAssertEqual(extract("Preventivo per la ristrutturazione del bagno, come da Sua richiesta").kind, .offer)
        XCTAssertEqual(extract("Belastingdienst. Beschikking voorlopige aanslag over het jaar 2026").kind, .notice)
        XCTAssertEqual(extract("Contrato de prestação de serviços entre a contratante e a contratada").kind, .contract)
        XCTAssertEqual(extract("Umowa najmu lokalu mieszkalnego zawarta między stronami w Warszawie").kind, .contract)
    }

    func testGermanAndEnglishDocumentsAreReadAsBefore() {
        XCTAssertNil(DocumentWords.table(for: "Rechnung Nr. 12\nMuster GmbH\nGesamtbetrag 119,00 EUR"))
        XCTAssertNil(DocumentWords.table(for: "Invoice 12\nDate 03/04/2026\nTotal due $10.00"))
        XCTAssertEqual(DocumentExtractor.dates(in: "03/04/2026"), ["2026-03-04"], "the American way without a table")
        XCTAssertEqual(DocumentExtractor.dates(in: "3 April 2026"), ["2026-04-03"], "each date once")
        XCTAssertEqual(DocumentExtractor.currency(in: "Total $10.00"), "USD")
        XCTAssertNil(extract("Eine Notiz über das Wetter im März und einen Ausflug").kind)
        XCTAssertNil(extract("Nous avons marché au bord de la mer toute la journée").kind)
    }

    // MARK: Scans

    func testTheCamerasOwnTitleSaysNothing() {
        // Apple's titles in the languages of the app, and those for one document.
        for title in ["", "Scanned Document", "Scanned Documents", "Gescanntes Dokument 2", "Gescannte Dokumente", "Documents scannés", "Documents numérisés",
                      "Documentos escaneados", "Documentos Escaneados", "Documenti scansionati", "Documentscans", "Documentos digitalizados", "Zeskanowane dokumenty"] {
            XCTAssertTrue(ScannedPDF.fileName(title: title).hasPrefix("Scan "), title)
        }
        XCTAssertEqual(ScannedPDF.fileName(title: "Documento de identidad"), "Documento de identidad.pdf")
    }
}
