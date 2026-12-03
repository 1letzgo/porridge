import Foundation

/// The words that make a line a task in one language besides German and English, for `TaskDetection`. Compared
/// without case and accents; lists are one text with commas.
struct TaskWords {
    let language: UserLanguage
    /// "À faire : …", "Tarea: …": said outright, with a colon.
    let markers: Set<String>
    /// "il faut …", "tengo que …": anywhere in the line.
    let phrases: [String]
    /// The infinitive a task starts with ("Appeler Anna"); in Dutch the one it ends with ("Anna bellen").
    let verbs: Set<String>
    let verbIsLast: Bool
    /// Not folded ("è" is, "e" is and). A line with one is a statement, unless a word of `clauses` comes before it
    /// ("Vérifier si la porte est fermée").
    let statements: Set<String>
    let clauses: Set<String>

    private init(_ language: UserLanguage, markers: String, phrases: String, verbs: String, verbIsLast: Bool = false, statements: String, clauses: String) {
        self.language = language
        self.markers = UserLanguage.set(markers)
        self.phrases = UserLanguage.list(phrases).map { " " + $0 + " " }
        self.verbs = UserLanguage.set(verbs)
        self.verbIsLast = verbIsLast
        self.statements = Set(statements.components(separatedBy: ", "))
        self.clauses = UserLanguage.set(clauses)
    }

    static let all: [TaskWords] = [french, spanish, italian, dutch, portuguese, polish]

    static let allMarkers: Set<String> = all.reduce(into: []) { $0.formUnion($1.markers) }

    /// Whether the line, by its words (lowercased, without punctuation), reads like a task in this language.
    func fits(_ words: [String], folded: [String], isListItem: Bool) -> Bool {
        let line = " " + folded.joined(separator: " ") + " "
        if phrases.contains(where: line.contains) { return true }
        if let statement = words.firstIndex(where: statements.contains), !folded[..<statement].contains(where: clauses.contains) { return false }
        if !verbIsLast { return verbs.contains(folded[0]) && folded.count <= 14 }
        let end = folded.dropFirst().firstIndex(where: Self.dutchDeadlines.contains) ?? folded.count
        return verbs.contains(folded[end - 1]) && folded.count <= (isListItem ? 10 : 7)
    }

    private static let dutchDeadlines: Set<String> = ["voor", "tegen", "uiterlijk", "op", "tot"]

    static let french = TaskWords(
        .french,
        markers: "à faire, tâche, tâches, action",
        phrases: "il faut, il faudra, je dois, nous devons, on doit, ne pas oublier, n'oublie pas, n'oubliez pas, ne pas oublier de, penser à, pense à, pensez à",
        verbs: "appeler, rappeler, acheter, envoyer, écrire, payer, régler, réserver, commander, vérifier, demander, préparer, finir, terminer, répondre, contacter, annuler, résilier, renouveler, nettoyer, ranger, imprimer, signer, organiser, planifier, prévoir, inviter, partager, télécharger, installer, tester, confirmer, réparer, remplacer, laver, arroser, récupérer, déposer, apporter, rendre, prendre, faire, lire, chercher, corriger, relire, inscrire",
        statements: "est, sont, était, étaient, sera, a été", clauses: "si, que, qui, quand, où, pourquoi"
    )

    static let spanish = TaskWords(
        .spanish,
        markers: "tarea, tareas, pendiente, pendientes, por hacer",
        phrases: "tengo que, tenemos que, hay que, debo, debemos, no olvidar, no olvides, no te olvides de, acordarme de, recordar que",
        verbs: "llamar, comprar, enviar, mandar, escribir, pagar, reservar, pedir, encargar, revisar, comprobar, preguntar, preparar, terminar, acabar, responder, contestar, contactar, cancelar, renovar, limpiar, ordenar, imprimir, firmar, organizar, planificar, invitar, compartir, subir, descargar, instalar, probar, confirmar, reparar, arreglar, cambiar, lavar, regar, recoger, llevar, devolver, entregar, hacer, leer, buscar, corregir, recordar",
        statements: "es, son, está, están, era, eran, fue, será", clauses: "si, que, quien, cuando, donde, porque"
    )

    static let italian = TaskWords(
        .italian,
        markers: "da fare, compito, compiti, attività",
        phrases: "devo, dobbiamo, bisogna, non dimenticare, non dimenticare di, ricordarsi di, ricordati di, ricordare di, ricordarmi di",
        verbs: "chiamare, telefonare, richiamare, comprare, acquistare, inviare, mandare, spedire, scrivere, pagare, prenotare, ordinare, controllare, verificare, chiedere, preparare, finire, completare, rispondere, contattare, annullare, disdire, rinnovare, pulire, stampare, firmare, organizzare, pianificare, invitare, condividere, caricare, scaricare, installare, provare, confermare, riparare, aggiustare, sostituire, lavare, annaffiare, ritirare, portare, restituire, consegnare, fare, leggere, cercare, correggere, ricordare",
        statements: "è, sono, era, erano, sarà", clauses: "se, che, chi, quando, dove, perché"
    )

    static let dutch = TaskWords(
        .dutch,
        markers: "te doen, taak, actie",
        phrases: "ik moet, we moeten, wij moeten, niet vergeten, vergeet niet, denk aan, denken aan",
        verbs: "bellen, terugbellen, opbellen, kopen, sturen, versturen, opsturen, schrijven, betalen, overmaken, boeken, reserveren, bestellen, ophalen, afhalen, regelen, maken, controleren, nakijken, vragen, navragen, voorbereiden, afmaken, afronden, beantwoorden, antwoorden, mailen, opzeggen, annuleren, verlengen, schoonmaken, opruimen, poetsen, printen, afdrukken, ondertekenen, organiseren, plannen, inplannen, uitnodigen, delen, uploaden, downloaden, installeren, testen, bevestigen, repareren, vervangen, wassen, brengen, wegbrengen, terugbrengen, inleveren, meenemen, doen, lezen, zoeken, bijwerken, aanvragen, aanmelden, afspreken, halen",
        verbIsLast: true,
        statements: "ik, wij, we, jij, je, hij, zij, ze, men, jullie, heeft, hebben, heb, had, hadden, is, zijn, was, waren, werd, werden, wordt, worden, kan, kunnen, wil, willen, gaan, gaat, zal, zullen, die, niet",
        clauses: ""
    )

    static let portuguese = TaskWords(
        .portuguese,
        markers: "tarefa, tarefas, pendente, pendentes, pendência, pendências, a fazer, por fazer",
        phrases: "tenho que, tenho de, temos que, temos de, preciso, precisamos, não esquecer, não esquecer de, não esqueça, não esqueça de, lembrar de",
        verbs: "ligar, telefonar, comprar, enviar, mandar, escrever, pagar, reservar, pedir, encomendar, verificar, conferir, checar, perguntar, preparar, terminar, acabar, responder, contatar, contactar, cancelar, renovar, limpar, arrumar, imprimir, assinar, organizar, planejar, planear, convidar, compartilhar, partilhar, baixar, instalar, testar, confirmar, consertar, reparar, trocar, lavar, regar, buscar, levar, devolver, entregar, fazer, ler, procurar, corrigir, marcar, agendar, lembrar",
        statements: "é, são, está, estão, era, eram, foi, será", clauses: "se, que, quem, quando, onde, porque"
    )

    static let polish = TaskWords(
        .polish,
        markers: "do zrobienia, zadanie, zadania",
        phrases: "muszę, musimy, trzeba, nie zapomnieć, nie zapomnij, pamiętać o, pamiętać żeby, pamiętaj o",
        verbs: "zadzwonić, oddzwonić, kupić, wysłać, napisać, zapłacić, opłacić, przelać, zarezerwować, zamówić, sprawdzić, zapytać, spytać, przygotować, skończyć, dokończyć, odpowiedzieć, odpisać, skontaktować, anulować, odwołać, wypowiedzieć, przedłużyć, posprzątać, wyczyścić, wydrukować, podpisać, zorganizować, zaplanować, zaprosić, udostępnić, wgrać, pobrać, zainstalować, przetestować, potwierdzić, naprawić, wymienić, wyprać, umyć, podlać, odebrać, zanieść, zawieźć, zwrócić, oddać, zrobić, przeczytać, poszukać, znaleźć, poprawić, umówić, złożyć, zgłosić, kup, zadzwoń, wyślij, zapłać",
        statements: "jest, są, był, była, było, były, będzie", clauses: "czy, że, żeby, kto, kiedy, gdzie"
    )

    // MARK: German and English words that are others elsewhere

    /// "Plan de negocio", "Test de français", "Plan lekcji": a noun, not an English imperative.
    private static let nouns: Set<String> = [
        "plan", "test", "message", "text", "contact", "mail", "e-mail", "email", "post", "transfer", "visit", "file", "print", "update", "water", "research",
    ]
    private static let afterNoun: Set<String> = [
        "de", "du", "des", "del", "della", "di", "van", "voor", "z", "ze", "w", "na", "dla", "do", "da", "pour", "para", "per",
    ]

    /// "Todo está bien", "Todo mundo": "all", not a to-do.
    private static let afterAll: Set<String> = [
        "el", "lo", "la", "los", "esto", "eso", "esta", "es", "fue", "era", "muy", "bien", "listo", "o", "a", "os", "mundo", "dia", "isso", "isto",
        "esse", "este", "foi", "bem", "tipo", "ano", "mes", "por", "va", "sobre", "que",
    ]

    /// Whether the line starts with a word that only looks like a task in English, by the words after it and the language.
    static func isFalseStart(_ folded: [String], in line: String) -> Bool {
        guard folded.count >= 2 else { return false }
        if folded[0] == "todo", !line.hasPrefix("TODO"), afterAll.contains(folded[1]) {
            return UserLanguage.confirms([.spanish, .portuguese], in: line, device: [])
        }
        guard nouns.contains(folded[0]), folded.prefix(3).dropFirst().contains(where: afterNoun.contains) else { return false }
        return UserLanguage.confirms(Set(UserLanguage.allCases), in: line, device: [])
    }
}
