import Foundation

/// The words of chat questions in one language besides German and English, for `ChatQuery` and `ChatRetrieval`: used
/// beside the German and English ones when the question is in that language. Compared without case and accents;
/// lists are one text with commas. An apostrophe parts words, as in `ChatQuery.words` ("aujourd hui").
struct ChatWords {
    let language: UserLanguage
    let kinds: [(ChatDocument.Kind, Set<String>)]
    let documents: [String: DocumentKind]
    let open: Set<String>
    let done: Set<String>
    let overdue: Set<String>
    let due: Set<String>
    let from: Set<String>
    let more: [String]
    let less: [String]
    /// German and English filter words that are everyday words here ("due" is two in Italian).
    let homographs: Set<String>
    let dayUnits: Set<String>
    let weekUnits: Set<String>
    let monthUnits: Set<String>
    let ahead: Set<String>
    let back: Set<String>
    let times: [(Time, [String])]
    /// Words that say nothing about what is searched for, with the phrasing of a request and the words of time.
    let stopWords: Set<String>
    /// Any of these says the question is in this language (none is in the German and English lists).
    let signs: Set<String>

    /// Two days from now first, then the shorter names it holds ("depois de amanhã" before "amanhã").
    enum Time: CaseIterable { case dayAfter, dayBefore, today, yesterday, tomorrow, nextWeek, lastWeek, thisWeek, nextMonth, lastMonth, thisMonth, recent }

    private init(
        _ language: UserLanguage, todo: String, link: String, meeting: String, image: String, file: String, documents: [DocumentKind: String],
        open: String, done: String, overdue: String, due: String, from: String, more: String, less: String, homographs: String = "",
        dayUnits: String, weekUnits: String, monthUnits: String, ahead: String, back: String, times: [Time: String], stopWords: String
    ) {
        func spaced(_ text: String) -> [String] { UserLanguage.list(text.replacingOccurrences(of: "'", with: " ")) }
        self.language = language
        let kindLists: [(ChatDocument.Kind, String)] = [(.todo, todo), (.link, link), (.meeting, meeting), (.image, image), (.file, file)]
        kinds = kindLists.map { ($0.0, UserLanguage.set($0.1)) }
        self.documents = documents.reduce(into: [:]) { words, entry in
            for word in UserLanguage.list(entry.value) { words[word] = entry.key }
        }
        self.open = UserLanguage.set(open)
        self.done = UserLanguage.set(done)
        self.overdue = UserLanguage.set(overdue)
        self.due = UserLanguage.set(due)
        self.from = UserLanguage.set(from)
        self.more = spaced(more)
        self.less = spaced(less)
        self.homographs = UserLanguage.set(homographs)
        self.dayUnits = UserLanguage.set(dayUnits)
        self.weekUnits = UserLanguage.set(weekUnits)
        self.monthUnits = UserLanguage.set(monthUnits)
        self.ahead = UserLanguage.set(ahead)
        self.back = UserLanguage.set(back)
        self.times = Time.allCases.compactMap { time in times[time].map { (time, spaced($0)) } }
        let units = self.dayUnits.union(self.weekUnits).union(self.monthUnits)
        let timeWords = Set(self.times.flatMap { $0.1 }.flatMap { $0.split(separator: " ").map(String.init) })
        self.stopWords = UserLanguage.set(stopWords).union(timeWords).union(units).union(self.ahead).union(self.back)
        let filters = kinds.reduce(into: Set<String>()) { $0.formUnion($1.1) }
            .union(self.documents.keys).union(self.open).union(self.done).union(self.overdue).union(self.due)
        let own = ChatQuery.kindWords.values.reduce(into: ChatRetrieval.stopWords) { $0.formUnion($1) }
            .union(ChatQuery.openWords).union(ChatQuery.doneWords).union(ChatQuery.overdueWords).union(ChatQuery.dueWords)
            .union(DocumentKind.words.keys)
        signs = self.stopWords.union(filters).subtracting(own).subtracting(self.homographs)
    }

    static let all: [ChatWords] = [french, spanish, italian, dutch, portuguese, polish]

    /// The words of a question as they are compared here.
    static func words(_ question: String) -> [String] { ChatQuery.words(UserLanguage.fold(question)) }

    /// The table for a question: one of its words has to be of that language, and the question surely in it. Nil for
    /// German, English and anything unclear.
    static func table(for question: String) -> ChatWords? {
        let words = Set(words(question))
        let fitting = all.filter { !$0.signs.isDisjoint(with: words) }
        guard !fitting.isEmpty, let language = UserLanguage.sure(of: question, minimum: 0.7) else { return nil }
        return fitting.first { $0.language == language }
    }

    // MARK: The languages

    static let french = ChatWords(
        .french,
        todo: "tâche, tâches", link: "lien, liens, favoris, site, sites", meeting: "réunion, réunions, enregistrement, enregistrements, transcription, transcriptions, appel, appels",
        image: "photo, photos, capture, captures", file: "fichier, fichiers",
        documents: [.invoice: "facture, factures", .receipt: "reçu, reçus, ticket, tickets, quittance, quittances", .contract: "contrat, contrats",
                    .letter: "lettre, lettres, courrier, courriers", .statement: "relevé, relevés", .payslip: "salaire, salaires", .notice: "avis",
                    .certificate: "attestation, attestations, certificat, certificats", .offer: "devis", .insurance: "assurance, assurances"],
        open: "ouvert, ouverts, ouverte, ouvertes, restantes", done: "terminé, terminés, terminée, terminées, faites, accomplies", overdue: "retard", due: "échéance, échéances",
        from: "de, du", more: "plus de, au-dessus de, au moins", less: "moins de, au maximum", homographs: "due, late, open",
        dayUnits: "jour, jours", weekUnits: "semaine, semaines", monthUnits: "mois", ahead: "prochain, prochains, prochaine, prochaines", back: "dernier, derniers, dernière, dernières",
        times: [.dayAfter: "après-demain, après demain", .dayBefore: "avant-hier, avant hier", .today: "aujourd'hui, ce soir", .yesterday: "hier", .tomorrow: "demain",
                .nextWeek: "semaine prochaine", .lastWeek: "semaine dernière, semaine passée", .thisWeek: "cette semaine",
                .nextMonth: "mois prochain", .lastMonth: "mois dernier, mois passé", .thisMonth: "ce mois, ce mois-ci", .recent: "derniers jours, récemment, dernièrement"],
        stopWords: "le, la, les, l, un, une, des, du, de, d, au, aux, à, et, ou, mais, je, j, tu, il, elle, on, nous, vous, ils, elles, me, m, moi, toi, se, s, mon, ma, mes, ton, ta, tes, son, sa, ses, notre, nos, votre, vos, leur, leurs, ce, cet, cette, ces, c, que, qu, qui, quoi, quel, quelle, quels, quelles, où, quand, comment, pourquoi, combien, est, sont, était, étaient, ai, as, a, ont, avons, avez, être, avoir, ne, n, pas, plus, dans, en, sur, sous, pour, par, avec, sans, chez, entre, y, tout, tous, toute, toutes, montre, montrez, montre-moi, donne, donne-moi, liste, trouve, cherche, résume, résumé, dis, dis-moi, explique, propos, sujet, enregistré, enregistrés, noté, notées, notés, peux, peut, veux, s'il, plaît, passé, passée"
    )

    static let spanish = ChatWords(
        .spanish,
        todo: "tarea, tareas", link: "enlace, enlaces, marcadores, artículo, artículos", meeting: "reunión, reuniones, grabación, grabaciones, transcripción, transcripciones, llamada, llamadas",
        image: "imagen, imágenes, foto, fotos, captura, capturas", file: "archivo, archivos, fichero, ficheros, documento, documentos",
        documents: [.invoice: "factura, facturas", .receipt: "recibo, recibos, tique, tiques", .contract: "contrato, contratos", .letter: "cartas",
                    .statement: "extracto, extractos", .payslip: "nómina, nóminas", .notice: "notificación, notificaciones", .certificate: "certificado, certificados",
                    .offer: "presupuesto, presupuestos", .insurance: "póliza, pólizas, seguros"],
        open: "abierta, abiertas, abierto, abiertos, pendiente, pendientes", done: "hecha, hechas, completada, completadas, terminada, terminadas", overdue: "atrasada, atrasadas, vencida, vencidas",
        due: "vencen, vence, vencimiento", from: "de, del", more: "más de, por encima de, al menos", less: "menos de, por debajo de, como máximo", homographs: "todo, todos",
        dayUnits: "día, días", weekUnits: "semana, semanas", monthUnits: "mes, meses", ahead: "próximo, próximos, próxima, próximas", back: "último, últimos, última, últimas",
        times: [.dayAfter: "pasado mañana", .dayBefore: "anteayer, antes de ayer", .today: "hoy, esta noche", .yesterday: "ayer", .tomorrow: "mañana",
                .nextWeek: "próxima semana, semana que viene", .lastWeek: "semana pasada, última semana", .thisWeek: "esta semana",
                .nextMonth: "próximo mes, mes que viene", .lastMonth: "mes pasado, último mes", .thisMonth: "este mes", .recent: "últimos días, recientemente, últimamente"],
        stopWords: "el, la, los, las, lo, un, una, unos, unas, de, del, al, a, y, e, o, u, pero, yo, tú, él, ella, nosotros, ellos, ellas, me, te, se, nos, le, les, mi, mis, tu, tus, su, sus, nuestro, nuestra, nuestros, nuestras, este, esta, estos, estas, ese, esa, eso, esto, que, qué, quién, quiénes, cuál, cuáles, dónde, cuándo, cómo, cuánto, cuántos, cuántas, es, son, fue, era, está, están, he, ha, han, hay, tengo, tiene, tenemos, ser, estar, no, sí, en, con, sin, por, para, sobre, entre, hasta, desde, todo, todos, toda, todas, más, muy, muéstrame, muestra, mostrar, dame, lista, busca, buscar, encuentra, resume, resumen, dime, explica, acerca, tema, guardado, guardados, guardada, guardadas, puedes, quiero, favor"
    )

    static let italian = ChatWords(
        .italian,
        todo: "compito, compiti, attività", link: "collegamento, collegamenti, segnalibri, articolo, articoli", meeting: "riunione, riunioni, registrazione, registrazioni, trascrizione, trascrizioni, chiamata, chiamate, telefonata, telefonate",
        image: "immagine, immagini, foto, schermata, schermate", file: "documento, documenti",
        documents: [.invoice: "fattura, fatture, bolletta, bollette", .receipt: "ricevuta, ricevute, scontrino, scontrini", .contract: "contratto, contratti", .letter: "lettera, lettere",
                    .statement: "estratto, estratti", .payslip: "cedolino, cedolini", .certificate: "certificato, certificati, attestato, attestati",
                    .offer: "preventivo, preventivi", .insurance: "polizza, polizze, assicurazione, assicurazioni"],
        open: "aperto, aperti, aperta, aperte, sospeso", done: "fatto, fatti, fatte, completato, completati, completate, finiti", overdue: "scaduto, scaduti, scaduta, scadute",
        due: "scadenza, scadenze, scade, scadono", from: "da, di, del, della", more: "più di, oltre, almeno", less: "meno di, al massimo", homographs: "due",
        dayUnits: "giorno, giorni", weekUnits: "settimana, settimane", monthUnits: "mese, mesi", ahead: "prossimo, prossimi, prossima, prossime", back: "ultimo, ultimi, ultima, ultime",
        times: [.dayAfter: "dopodomani", .dayBefore: "l'altro ieri, altro ieri", .today: "oggi, stasera", .yesterday: "ieri", .tomorrow: "domani",
                .nextWeek: "prossima settimana, settimana prossima", .lastWeek: "settimana scorsa, scorsa settimana, ultima settimana", .thisWeek: "questa settimana",
                .nextMonth: "prossimo mese, mese prossimo", .lastMonth: "mese scorso, scorso mese, ultimo mese", .thisMonth: "questo mese", .recent: "ultimi giorni, recentemente, ultimamente"],
        stopWords: "il, lo, la, i, gli, le, l, un, uno, una, di, del, dello, della, dei, degli, delle, dell, a, al, allo, alla, ai, agli, alle, da, dal, dalla, in, nel, nella, nei, nelle, su, sul, sulla, con, per, tra, fra, e, ed, o, ma, io, tu, lui, lei, noi, voi, loro, mi, ti, ci, vi, si, mio, mia, miei, mie, tuo, tua, tuoi, tue, suo, sua, nostro, nostra, nostri, nostre, questo, questa, questi, queste, quello, quella, che, chi, cosa, quale, quali, dove, quando, come, perché, quanto, quanti, quante, è, sono, era, erano, ho, hai, ha, abbiamo, hanno, c, essere, avere, non, più, tutto, tutti, tutta, tutte, mostra, mostrami, dammi, elenca, elenco, trova, cerca, riassumi, riassunto, dimmi, spiega, riguardo, tema, argomento, salvato, salvati, salvata, salvate, puoi, voglio, favore, scorso, scorsa"
    )

    static let dutch = ChatWords(
        .dutch,
        todo: "taak, taken", link: "koppeling, koppelingen, bladwijzers, artikelen", meeting: "vergadering, vergaderingen, opname, opnames, opnamen, gesprek, gesprekken",
        image: "afbeelding, afbeeldingen, foto, schermafbeelding, schermafbeeldingen", file: "bestand, bestanden, documenten",
        documents: [.invoice: "factuur, facturen, rekeningen", .receipt: "bonnetje, bonnetjes, bonnen, kassabon, kassabonnen", .contract: "contracten, overeenkomst, overeenkomsten", .letter: "brieven",
                    .statement: "afschrift, afschriften, bankafschrift, bankafschriften", .payslip: "loonstrook, loonstroken, salarisstrook", .notice: "beschikking, beschikkingen",
                    .certificate: "certificaat, certificaten, diploma, diploma's", .offer: "offerte, offertes", .insurance: "verzekering, verzekeringen, polis, polissen"],
        open: "openstaand, openstaande", done: "afgerond, afgeronde, voltooid, voltooide, gedaan", overdue: "achterstallig, achterstallige, verlopen", due: "vervalt, vervaldatum",
        from: "van", more: "meer dan, boven, minstens", less: "minder dan, onder, hoogstens", homographs: "late",
        dayUnits: "dag, dagen", weekUnits: "week, weken", monthUnits: "maand, maanden", ahead: "volgende, komende", back: "afgelopen, laatste, vorige",
        times: [.dayAfter: "overmorgen", .dayBefore: "eergisteren", .today: "vandaag, vanavond", .yesterday: "gisteren", .tomorrow: "morgen",
                .nextWeek: "volgende week, komende week", .lastWeek: "vorige week, afgelopen week", .thisWeek: "deze week",
                .nextMonth: "volgende maand, komende maand", .lastMonth: "vorige maand, afgelopen maand", .thisMonth: "deze maand", .recent: "laatste dagen, afgelopen dagen, onlangs, recent"],
        stopWords: "de, het, een, en, of, maar, ik, jij, je, hij, zij, ze, wij, we, jullie, mij, jou, hem, haar, ons, hun, mijn, jouw, uw, zijn, onze, dit, dat, deze, die, wat, wie, welke, welk, waar, wanneer, hoe, waarom, hoeveel, is, was, waren, ben, bent, heb, hebt, heeft, hebben, had, er, niet, geen, wel, ook, nog, in, op, aan, bij, met, voor, van, naar, om, tot, uit, over, door, zonder, tussen, alle, alles, meer, laat, zien, toon, geef, noem, lijst, vind, zoek, vat, samen, samenvatting, vertel, leg, uitleg, onderwerp, opgeslagen, kan, kun, kunt, wil, alsjeblieft, graag"
    )

    static let portuguese = ChatWords(
        .portuguese,
        todo: "tarefa, tarefas", link: "ligações, favoritos, artigo, artigos", meeting: "reunião, reuniões, gravação, gravações, transcrição, transcrições, chamada, chamadas",
        image: "imagem, imagens, foto, fotos, captura, capturas", file: "arquivo, arquivos, ficheiro, ficheiros, documento, documentos",
        documents: [.invoice: "fatura, faturas, boleto, boletos", .receipt: "recibo, recibos, comprovante, comprovantes", .contract: "contrato, contratos", .letter: "cartas",
                    .statement: "extrato, extratos", .payslip: "contracheque, contracheques, holerite, holerites", .notice: "notificação, notificações",
                    .certificate: "certificado, certificados, certidão, certidões, atestado, atestados", .offer: "orçamento, orçamentos", .insurance: "apólice, apólices, seguros"],
        open: "aberta, abertas, aberto, abertos, pendente, pendentes", done: "feita, feitas, concluída, concluídas, concluído, concluídos, terminadas", overdue: "atrasada, atrasadas, vencida, vencidas",
        due: "vencem, vence, vencimento, prazo, prazos", from: "de, do, da", more: "mais de, acima de, pelo menos", less: "menos de, abaixo de, no máximo", homographs: "todo, todos",
        dayUnits: "dia, dias", weekUnits: "semana, semanas", monthUnits: "mês, meses", ahead: "próximo, próximos, próxima, próximas", back: "último, últimos, última, últimas",
        times: [.dayAfter: "depois de amanhã", .dayBefore: "anteontem", .today: "hoje, esta noite", .yesterday: "ontem", .tomorrow: "amanhã",
                .nextWeek: "próxima semana, semana que vem", .lastWeek: "semana passada, última semana", .thisWeek: "esta semana, essa semana, nesta semana",
                .nextMonth: "próximo mês, mês que vem", .lastMonth: "mês passado, último mês", .thisMonth: "este mês, esse mês, neste mês", .recent: "últimos dias, recentemente, ultimamente"],
        stopWords: "o, a, os, as, um, uma, uns, umas, de, do, da, dos, das, ao, aos, à, às, no, na, nos, nas, em, e, ou, mas, eu, tu, você, vocês, ele, ela, eles, elas, nós, me, te, se, lhe, meu, minha, meus, minhas, seu, sua, seus, suas, nosso, nossa, nossos, nossas, este, esta, estes, estas, esse, essa, esses, essas, isto, isso, que, quem, qual, quais, onde, quando, como, quanto, quantos, quantas, por, porque, é, são, foi, era, está, estão, tenho, tem, temos, há, ser, estar, não, sim, com, sem, para, pra, sobre, entre, até, desde, todo, todos, toda, todas, mais, muito, mostre, mostra, mostrar, dê, dá, liste, lista, encontre, procure, busque, resuma, resumo, diga, diz, explique, respeito, tema, assunto, salvo, salvos, salva, salvas, guardado, guardados, pode, quero, favor"
    )

    static let polish = ChatWords(
        .polish,
        todo: "zadanie, zadania, zadań, zadaniach", link: "linki, linków, zakładki, artykuł, artykuły, artykułów", meeting: "spotkanie, spotkania, spotkań, nagranie, nagrania, nagrań, transkrypcja, transkrypcje, rozmowa, rozmowy",
        image: "obraz, obrazy, obrazów, zdjęcie, zdjęcia, zdjęć, zrzut, zrzuty", file: "plik, pliki, plików, dokumenty, dokumentów",
        documents: [.invoice: "faktury, faktur, faktura, fakturę, rachunki, rachunków", .receipt: "paragony, paragonów, pokwitowanie, pokwitowania", .contract: "umowa, umowy, umów, umowę", .letter: "listy, listów",
                    .statement: "wyciąg, wyciągi, wyciągów", .notice: "decyzje, zawiadomienia", .certificate: "zaświadczenie, zaświadczenia, zaświadczeń, certyfikat, certyfikaty, świadectwo, świadectwa",
                    .offer: "oferta, oferty, ofert, kosztorys, kosztorysy", .insurance: "polisa, polisy, polis, ubezpieczenie, ubezpieczenia"],
        open: "otwarte, otwarty, otwartych, niezrobione, nieukończone", done: "zrobione, ukończone, zakończone, wykonane, ukończonych", overdue: "zaległe, zaległych, przeterminowane, spóźnione", due: "termin, terminy, terminem",
        from: "od, z", more: "ponad, powyżej, więcej niż, co najmniej", less: "poniżej, mniej niż, najwyżej",
        dayUnits: "dzień, dni", weekUnits: "tydzień, tygodnie, tygodni", monthUnits: "miesiąc, miesiące, miesięcy", ahead: "następne, następnych, najbliższe, najbliższych, kolejne, kolejnych", back: "ostatnie, ostatnich, ostatni, minione",
        times: [.dayAfter: "pojutrze", .dayBefore: "przedwczoraj", .today: "dziś, dzisiaj", .yesterday: "wczoraj", .tomorrow: "jutro",
                .nextWeek: "przyszłym tygodniu, następnym tygodniu, przyszły tydzień", .lastWeek: "zeszłym tygodniu, ubiegłym tygodniu, poprzednim tygodniu, zeszłego tygodnia", .thisWeek: "tym tygodniu, ten tydzień, tego tygodnia",
                .nextMonth: "przyszłym miesiącu, następnym miesiącu", .lastMonth: "zeszłym miesiącu, ubiegłym miesiącu, zeszłego miesiąca", .thisMonth: "tym miesiącu, tego miesiąca", .recent: "ostatnich dni, ostatnich dniach, ostatnio, niedawno"],
        stopWords: "i, a, o, u, w, we, z, ze, na, do, od, po, za, przy, przez, dla, bez, pod, nad, przed, między, oraz, lub, albo, ale, ja, ty, on, ona, ono, my, wy, oni, one, mnie, mi, ci, cię, się, go, mu, jej, nas, nam, ich, im, mój, moja, moje, moich, moją, twój, twoja, twoje, nasz, nasza, nasze, naszych, ten, ta, to, te, tych, tym, tego, co, kto, kogo, jaki, jaka, jakie, jakich, który, która, które, których, gdzie, kiedy, jak, dlaczego, ile, czy, jest, są, był, była, było, były, mam, masz, ma, mamy, być, nie, tak, już, jeszcze, też, wszystkie, wszystkich, wszystko, więcej, pokaż, podaj, daj, wymień, lista, listę, znajdź, szukaj, streść, podsumuj, podsumowanie, powiedz, wyjaśnij, temat, temacie, zapisane, zapisanych, zapisałem, zapisałam, możesz, chcę, proszę"
    )
}

// MARK: - The time of a question

extension ChatWords {
    /// "3 derniers jours", "ostatnich 3 dni", "próximas duas semanas": the number, its unit, whether ahead, and the
    /// indices of the words.
    func count(in words: [String]) -> (count: Int, unit: Calendar.Component, isAhead: Bool, used: [Int])? {
        let numbers = TodoDateWords.all.first { $0.language == language }?.numbers ?? [:]
        for (i, word) in words.enumerated() {
            guard let count = Int(word) ?? numbers[word], count > 0, count < 1000 else { continue }
            var used = [i]
            var lead = i > 0 ? words[i - 1] : ""
            if ahead.contains(lead) || back.contains(lead) { used.insert(i - 1, at: 0) }
            var next = i + 1
            // The French order: the word for "last" between number and unit.
            if next < words.count, ahead.contains(words[next]) || back.contains(words[next]) {
                lead = words[next]
                used.append(next)
                next += 1
            }
            // "una semana" without "last" is an article; digits or two and more name a span.
            guard next < words.count, Int(word) != nil || count > 1 || used.count > 1 else { continue }
            let unit: Calendar.Component
            if dayUnits.contains(words[next]) { unit = .day }
            else if weekUnits.contains(words[next]) { unit = .weekOfYear }
            else if monthUnits.contains(words[next]) { unit = .month }
            else { continue }
            return (count, unit, ahead.contains(lead), used + [next])
        }
        return nil
    }

    /// The first time named by a phrase, and the indices of its words.
    func time(in words: [String]) -> (Time, [Int])? {
        for (time, phrases) in times {
            for phrase in phrases {
                if let used = Self.indices(of: phrase, in: words) { return (time, used) }
            }
        }
        return nil
    }

    static func indices(of phrase: String, in words: [String]) -> [Int]? {
        let parts = phrase.split(separator: " ").map(String.init)
        guard !parts.isEmpty, parts.count <= words.count else { return nil }
        for start in 0...(words.count - parts.count) where Array(words[start..<start + parts.count]) == parts {
            return Array(start..<start + parts.count)
        }
        return nil
    }
}
