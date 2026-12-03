import Foundation

/// The words of a due day in one language besides German and English, for `TodoDateParser`. All compared without
/// case and accents (`UserLanguage.fold`); lists are one text with commas. Short weekdays ("mar.", "do", "sex") are
/// left out on purpose: they are words of other languages.
struct TodoDateWords {
    /// What a bare number after a word for "at" means: "alle 9" is a time, "o 9" ("about 9") only beside a day,
    /// "à 9" never.
    enum BareHour { case alone, withDay, never }

    let language: UserLanguage
    /// Days from today; these alone may start a title.
    let plainDays: [String: Int]
    /// The same with a word of their own before them ("do jutra"), not plain.
    let otherDays: [String: Int]
    let choices: [String: Todos.DueChoice]
    /// The weekday (1 = Sunday). A weak one counts only after a filler or with a modifier: "segunda" alone is
    /// "second", "Domingo" a name.
    let weekdays: [String: (day: Int, weak: Bool)]
    let before: Set<String>
    let after: Set<String>
    /// Words before the phrase that go with it, the longest first; `dateFillers` and `dayFillers` are among them.
    let fillers: [[String]]
    /// Only before a date: "le 3 mars" is a day, "le lundi" every Monday.
    let dateFillers: Set<String>
    /// A number alone after these is a day of the month: "até dia 10".
    let dayFillers: Set<String>
    let timeMarkers: [[String]]
    let bareHour: BareHour
    /// "15h", "15h30", "15.30 uur".
    let hour: NSRegularExpression
    /// "de la tarde" after the hour, and whether it is after noon.
    let dayParts: [(text: String, afternoon: Bool)]
    let inDays: NSRegularExpression
    let days: Set<String>
    let weeks: Set<String>
    let numbers: [String: Int]
    let months: [String: Int]
    /// What may stand between the numbers of a date after a filler besides "/" ("do 3.12", "op 3-12").
    let dateMark: String
    /// A title never ends in one of these once the phrase is gone: "Le monde de | demain", "Yoga los | lunes".
    let dangling: Set<String>
    /// A day at the start followed by one of these begins a sentence: "Mañana es fiesta".
    let notAfter: Set<String>
    /// The words that make a title worth reading in this language.
    let triggers: Set<String>

    /// `weekdays` from Sunday, forms with "/", a weak one with "*"; `numbers` from one, forms with "/"; `months` from
    /// January, forms with "/".
    private init(
        _ language: UserLanguage, plainDays: [String: Int], otherDays: [String: Int] = [:], nextWeek: String, weekend: String,
        weekdays: [String], before: String, after: String, fillers: String, dateFillers: String = "", dayFillers: String = "",
        timeMarkers: String, bareHour: BareHour, hourMark: String, morning: String, afternoon: String, inWords: String,
        days: String, weeks: String, monthUnits: String, numbers: String, months: [String], dateMark: String = "/",
        dangling: String, notAfter: String
    ) {
        func keys(_ words: [String: Int]) -> [String: Int] {
            Dictionary(words.map { (UserLanguage.fold($0.key), $0.value) }, uniquingKeysWith: { first, _ in first })
        }
        func forms(_ lists: [String]) -> [String: Int] {
            var result: [String: Int] = [:]
            for (index, list) in lists.enumerated() {
                for form in list.split(separator: "/") { result[UserLanguage.fold(form.trimmingCharacters(in: .whitespaces))] = index + 1 }
            }
            return result
        }
        func phrases(_ text: String) -> [[String]] {
            UserLanguage.list(text).map { $0.split(separator: " ").map(String.init) }.sorted { $0.count > $1.count }
        }
        func pattern(_ words: Set<String>) -> String {
            words.sorted { $0.count > $1.count }.map(NSRegularExpression.escapedPattern).joined(separator: "|")
        }
        self.language = language
        self.plainDays = keys(plainDays)
        self.otherDays = keys(otherDays)
        var choices: [String: Todos.DueChoice] = [:]
        for phrase in UserLanguage.list(nextWeek) { choices[phrase] = .nextWeek }
        for phrase in UserLanguage.list(weekend) { choices[phrase] = .thisWeekend }
        self.choices = choices
        let named = forms(weekdays)
        self.weekdays = Dictionary(uniqueKeysWithValues: named.map { key, day in
            key.hasSuffix("*") ? (String(key.dropLast()), (day, true)) : (key, (day, false))
        })
        self.before = UserLanguage.set(before)
        self.after = UserLanguage.set(after)
        self.fillers = phrases([fillers, dateFillers, dayFillers].joined(separator: ","))
        self.dateFillers = UserLanguage.set(dateFillers)
        self.dayFillers = UserLanguage.set(dayFillers)
        self.timeMarkers = phrases(timeMarkers)
        self.bareHour = bareHour
        hour = TodoDateParser.re(#"(\d{1,2})(?:[.:](\d{2}))?\s*(?:"# + hourMark + #")\s*(\d{2})?"#)
        dayParts = UserLanguage.list(morning).map { ($0, false) } + UserLanguage.list(afternoon).map { ($0, true) }
        self.days = UserLanguage.set(days)
        self.weeks = UserLanguage.set(weeks)
        let units = self.days.union(self.weeks).union(UserLanguage.set(monthUnits))
        inDays = TodoDateParser.re("(?:" + pattern(UserLanguage.set(inWords)) + #")\s+(?:(\d{1,3}|\p{L}+)\s+)?("# + pattern(units) + ")")
        self.numbers = forms(numbers.components(separatedBy: ","))
        self.months = forms(months)
        self.dateMark = dateMark
        self.dangling = UserLanguage.set(dangling)
        self.notAfter = UserLanguage.set(notAfter)
        let phrased = Array(self.plainDays.keys) + Array(self.otherDays.keys) + Array(choices.keys)
        triggers = Set(phrased.flatMap { $0.split(separator: " ").map(String.init) }).subtracting(self.dangling)
            .union(self.weekdays.keys).union(self.months.keys).union(units)
    }

    static let all: [TodoDateWords] = [french, spanish, italian, dutch, portuguese, polish]

    /// The tables a title (its folded words) may be read with. For most titles none, and nothing more is done.
    static func fitting(_ words: [String]) -> [TodoDateWords] {
        // "à 15h", "entro il 3/12", "até dia 10": a number with a word before it.
        let hasNumber = words.contains { $0.contains(where: \.isNumber) }
        return all.filter { table in
            words.contains(where: table.triggers.contains)
                || (hasNumber && (table.timeMarkers + table.fillers).contains { words.contains($0[0]) })
        }
    }

    // MARK: The languages

    static let french = TodoDateWords(
        .french,
        plainDays: ["aujourd'hui": 0, "ce soir": 0, "ce matin": 0, "cet après-midi": 0, "cette nuit": 0, "demain": 1, "demain matin": 1,
                    "demain midi": 1, "demain après-midi": 1, "demain soir": 1, "après-demain": 2, "après demain": 2],
        nextWeek: "semaine prochaine, la semaine prochaine",
        weekend: "ce week-end, ce weekend, pour le week-end, pour le weekend, avant le week-end, avant le weekend",
        weekdays: ["dimanche", "lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi"],
        before: "ce", after: "prochain",
        fillers: "jusqu'à, jusqu'au, d'ici, d'ici à, d'ici au, d'ici le, avant, avant le, pour, pour le, au plus tard, au plus tard le",
        dateFillers: "le",
        timeMarkers: "à, vers, dès, avant, jusqu'à", bareHour: .never, hourMark: "heures|heure|h",
        morning: "du matin", afternoon: "du soir, de l'après-midi",
        inWords: "dans, d'ici", days: "jour, jours", weeks: "semaine, semaines", monthUnits: "mois",
        numbers: "un/une, deux, trois, quatre, cinq, six, sept, huit, neuf, dix",
        months: ["janvier/janv", "février/févr", "mars", "avril/avr", "mai", "juin", "juillet/juil", "août", "septembre/sept", "octobre/oct",
                 "novembre/nov", "décembre/déc"],
        dangling: "de, d', du, des, le, la, les, un, une, à, au, aux, et, ou, en, dans, chaque, tous, toutes, par, sur, pour, avec, comme, depuis, dès, entre, ce, cette, mon, ma, notre, jusqu'à, avant, après",
        notAfter: "est, sera, c'est, de, du, des, et"
    )

    static let spanish = TodoDateWords(
        .spanish,
        plainDays: ["hoy": 0, "esta mañana": 0, "esta tarde": 0, "esta noche": 0, "hoy por la mañana": 0, "hoy por la tarde": 0,
                    "hoy por la noche": 0, "mañana": 1, "mañana por la mañana": 1, "mañana por la tarde": 1, "mañana por la noche": 1,
                    "mañana temprano": 1, "pasado mañana": 2],
        nextWeek: "próxima semana, la próxima semana, semana próxima, la semana próxima, semana que viene, la semana que viene",
        weekend: "este fin de semana, el fin de semana, para el fin de semana, antes del fin de semana",
        weekdays: ["domingo*", "lunes", "martes", "miércoles", "jueves", "viernes", "sábado"],
        before: "este, próximo", after: "próximo, que viene",
        fillers: "el, hasta, hasta el, para, para el, antes del, a más tardar, a más tardar el",
        dayFillers: "el día, hasta el día, para el día, antes del día",
        timeMarkers: "a las, a la, sobre las, hacia las, desde las, hasta las, antes de las", bareHour: .alone, hourMark: "horas|hrs|hs|h",
        morning: "de la mañana, de la madrugada", afternoon: "de la tarde, de la noche",
        inWords: "en, dentro de", days: "día, días", weeks: "semana, semanas", monthUnits: "mes, meses",
        numbers: "un/una, dos, tres, cuatro, cinco, seis, siete, ocho, nueve, diez",
        months: ["enero/ene", "febrero/feb", "marzo/mar", "abril/abr", "mayo", "junio/jun", "julio/jul", "agosto/ago",
                 "septiembre/setiembre/sept/sep", "octubre/oct", "noviembre/nov", "diciembre/dic"],
        dangling: "de, del, el, la, los, las, un, una, a, al, y, e, o, en, por, para, con, cada, todos, todas, esta, este, entre, desde, hasta, mi, su, como, sin, sobre",
        notAfter: "es, será, de, del, y, o"
    )

    static let italian = TodoDateWords(
        .italian,
        plainDays: ["oggi": 0, "oggi pomeriggio": 0, "stasera": 0, "stamattina": 0, "questa sera": 0, "questa mattina": 0,
                    "questo pomeriggio": 0, "stanotte": 0, "domani": 1, "domani mattina": 1, "domattina": 1, "domani pomeriggio": 1,
                    "domani sera": 1, "dopodomani": 2],
        nextWeek: "prossima settimana, la prossima settimana, settimana prossima, la settimana prossima",
        weekend: "questo weekend, questo fine settimana, nel weekend, nel fine settimana, entro il weekend, entro il fine settimana, per il weekend",
        weekdays: ["domenica", "lunedì", "martedì", "mercoledì", "giovedì", "venerdì", "sabato"],
        before: "questo, questa, prossimo, prossima", after: "prossimo, prossima",
        fillers: "entro, entro il, entro la, entro l', per, fino a, prima di, al più tardi",
        dateFillers: "il, l', per il, per l', fino al, prima del, prima dell'",
        timeMarkers: "alle, alle ore, ore, verso le, dalle, entro le, fino alle", bareHour: .alone, hourMark: "h",
        morning: "di mattina, del mattino", afternoon: "di sera, della sera, del pomeriggio, di pomeriggio",
        inWords: "tra, fra, entro", days: "giorno, giorni", weeks: "settimana, settimane", monthUnits: "mese, mesi",
        numbers: "un/uno/una, due, tre, quattro, cinque, sei, sette, otto, nove, dieci",
        months: ["gennaio/gen/genn", "febbraio/feb/febbr", "marzo/mar", "aprile/apr", "maggio/magg", "giugno/giu", "luglio/lug", "agosto/ago",
                 "settembre/sett", "ottobre/ott", "novembre/nov", "dicembre/dic"],
        dangling: "di, del, dello, della, dei, degli, delle, il, lo, la, i, gli, le, un, uno, una, a, al, alla, e, o, in, nel, nella, per, con, ogni, tutti, tutte, da, dal, dalla, dalle, alle, tra, fra, su, come, questo, questa, entro",
        notAfter: "è, sarà, di, del, della, o"
    )

    static let dutch = TodoDateWords(
        .dutch,
        plainDays: ["vandaag": 0, "vanavond": 0, "vanmiddag": 0, "vanochtend": 0, "vanmorgen": 0, "vannacht": 0, "morgen": 1,
                    "morgenochtend": 1, "morgenmiddag": 1, "morgenavond": 1, "morgen vroeg": 1, "overmorgen": 2],
        nextWeek: "volgende week, komende week, in de volgende week",
        weekend: "dit weekend, in het weekend, komend weekend, voor het weekend, het komende weekend",
        weekdays: ["zondag", "maandag", "dinsdag", "woensdag", "donderdag", "vrijdag", "zaterdag"],
        before: "volgende, komende, aanstaande, deze", after: "aanstaande",
        fillers: "op, voor, tegen, tot, uiterlijk, uiterlijk op",
        timeMarkers: "om, rond, vanaf, tot, voor", bareHour: .alone, hourMark: "uur|u",
        morning: "'s ochtends, 's morgens", afternoon: "'s middags, 's avonds",
        inWords: "over", days: "dag, dagen", weeks: "week, weken", monthUnits: "maand, maanden",
        numbers: "een, twee, drie, vier, vijf, zes, zeven, acht, negen, tien",
        months: ["januari/jan", "februari/feb", "maart/mrt", "april/apr", "mei", "juni/jun", "juli/jul", "augustus/aug", "september/sept/sep",
                 "oktober/okt", "november/nov", "december/dec"],
        dateMark: "-",
        dangling: "de, het, een, van, in, op, aan, bij, met, voor, tot, tegen, en, of, elke, iedere, alle, deze, die, dit, dat, om, rond, vanaf, over, mijn, als, naar, sinds",
        notAfter: "is, wordt, van, en, of"
    )

    static let portuguese = TodoDateWords(
        .portuguese,
        plainDays: ["hoje": 0, "hoje à noite": 0, "hoje à tarde": 0, "hoje de manhã": 0, "esta noite": 0, "esta tarde": 0, "esta manhã": 0,
                    "amanhã": 1, "amanhã de manhã": 1, "amanhã cedo": 1, "amanhã à tarde": 1, "amanhã à noite": 1, "depois de amanhã": 2],
        nextWeek: "próxima semana, a próxima semana, na próxima semana, semana que vem, a semana que vem, na semana que vem",
        weekend: "este fim de semana, neste fim de semana, no fim de semana, nesse fim de semana, no final de semana, neste final de semana, este final de semana",
        weekdays: ["domingo*", "segunda-feira/segunda*", "terça-feira/terça*", "quarta-feira/quarta*", "quinta-feira/quinta*",
                   "sexta-feira/sexta*", "sábado"],
        before: "esta, este, nesta, neste, próxima, próximo", after: "que vem",
        fillers: "na, no, até, até a, até o, até ao, para, para a, para o, pra, pro, antes de, em",
        dateFillers: "dia", dayFillers: "no dia, até dia, até o dia, até ao dia, para o dia, para dia, pro dia",
        timeMarkers: "às, por volta das, pelas, a partir das, até às, antes das", bareHour: .withDay, hourMark: "horas|hora|hs|h",
        morning: "da manhã, da madrugada", afternoon: "da tarde, da noite",
        inWords: "em, dentro de, daqui a", days: "dia, dias", weeks: "semana, semanas", monthUnits: "mês, meses",
        numbers: "um/uma, dois/duas, três, quatro, cinco, seis, sete, oito, nove, dez",
        months: ["janeiro/jan", "fevereiro/fev", "março/mar", "abril/abr", "maio", "junho/jun", "julho/jul", "agosto/ago", "setembro", "outubro",
                 "novembro/nov", "dezembro/dez"],
        dangling: "de, do, da, dos, das, o, a, os, as, um, uma, e, ou, em, no, na, nos, nas, por, para, pra, com, cada, todo, toda, todos, todas, entre, desde, até, meu, minha, ao, aos, como, sem, que",
        notAfter: "é, será, em, de, do, da, ou"
    )

    static let polish = TodoDateWords(
        .polish,
        plainDays: ["dziś": 0, "dzisiaj": 0, "dziś wieczorem": 0, "dzisiaj wieczorem": 0, "dziś po południu": 0, "dzisiaj po południu": 0,
                    "jutro": 1, "jutro rano": 1, "jutro po południu": 1, "jutro wieczorem": 1, "pojutrze": 2],
        otherDays: ["do jutra": 1, "do pojutrza": 2, "do dziś": 0, "do dzisiaj": 0],
        nextWeek: "w przyszłym tygodniu, w następnym tygodniu, przyszły tydzień, na przyszły tydzień, do przyszłego tygodnia",
        weekend: "w weekend, w ten weekend, na weekend, do weekendu, przed weekendem, w najbliższy weekend",
        weekdays: ["niedziela/niedzielę/niedzieli*", "poniedziałek/poniedziałku*", "wtorek/wtorku*", "środa/środę/środy*", "czwartek/czwartku*",
                   "piątek/piątku*", "sobota/sobotę/soboty*"],
        before: "ten, tę, tą, najbliższy, najbliższą, przyszły, przyszłą, następny, następną, najbliższego, przyszłego", after: "",
        fillers: "w, we, do, na, najpóźniej, najpóźniej w, najpóźniej do",
        dayFillers: "do dnia, dnia",
        timeMarkers: "o, o godz., o godzinie, około, godz., od, do", bareHour: .withDay, hourMark: "h",
        morning: "rano", afternoon: "po południu, wieczorem",
        inWords: "za", days: "dzień, dni", weeks: "tydzień, tygodnie, tygodni", monthUnits: "miesiąc, miesiące, miesięcy",
        numbers: "jeden, dwa, trzy, cztery, pięć, sześć, siedem, osiem, dziewięć, dziesięć",
        months: ["stycznia/sty", "lutego", "marca", "kwietnia/kwi", "maja", "czerwca/cze", "lipca", "sierpnia", "września/wrz", "października/paź",
                 "listopada", "grudnia/gru"],
        dateMark: ".",
        dangling: "w, we, z, ze, na, do, od, o, u, i, a, oraz, lub, albo, co, każdy, każdą, każda, każdego, dla, po, przed, za, przy, przez, ten, ta, to, jak, godz., około",
        notAfter: "jest, będzie, i, lub"
    )
}

// MARK: - Reading a phrase

extension TodoDateParser {
    /// Reads a phrase with one language's words.
    struct LanguageReader {
        let words: TodoDateWords
        let context: Context

        struct Found {
            var day: String
            var time: (hour: Int, minute: Int)?
            /// A plain day word begins it, or a filler: it may start a title.
            var mayStart = false
            var isOnlyTime = false
        }

        private typealias Day = (key: String, mayStart: Bool)

        /// The words (as typed) as a day, a day and a time in either order, or a time with a word for "at"; nil for
        /// anything else. Numbers alone ("3/12", "15:00") are read by the German and English rules only.
        func phrase(_ raw: [String]) -> Found? {
            var list = raw
            list[0] = String(list[0].drop(while: { "([\"'„“«".contains($0) }))
            list[list.count - 1] = TodoDateParser.trimEnd(list[list.count - 1])
            list = list.map(UserLanguage.fold).flatMap(Self.withoutElision).filter { !$0.isEmpty }
            guard list.contains(where: { $0.contains(where: \.isLetter) }) else { return nil }
            if let day = day(list) { return Found(day: day.key, mayStart: day.mayStart) }
            for split in 1..<max(list.count, 1) {
                let a = Array(list[..<split]), b = Array(list[split...])
                if let d = day(a), let t = time(b, withDay: true) { return Found(day: d.key, time: t, mayStart: d.mayStart) }
                if let t = time(a, withDay: true), let d = day(b) { return Found(day: d.key, time: t, mayStart: d.mayStart) }
            }
            guard let t = time(list, withDay: false) else { return nil }
            return Found(day: context.day(ofTime: t), time: t, mayStart: true, isOnlyTime: true)
        }

        /// "l'8" (marzo): the article stands by itself.
        private static func withoutElision(_ word: String) -> [String] {
            guard let mark = word.firstIndex(of: "'") else { return [word] }
            let rest = word[word.index(after: mark)...]
            return rest.first?.isNumber == true ? [String(word[...mark]), String(rest)] : [word]
        }

        private func day(_ list: [String]) -> Day? {
            if let days = words.plainDays[list.joined(separator: " ")] { return (context.key(adding: days), true) }
            if let found = day(list, after: nil) { return (found, false) }
            for filler in words.fillers where list.count > filler.count && Array(list.prefix(filler.count)) == filler {
                let rest = Array(list[filler.count...])
                if let days = words.plainDays[rest.joined(separator: " ")] { return (context.key(adding: days), true) }
                if let found = day(rest, after: filler.joined(separator: " ")) { return (found, true) }
            }
            return nil
        }

        private func day(_ list: [String], after filler: String?) -> String? {
            let text = list.joined(separator: " ")
            if filler.map(words.dateFillers.contains) != true {
                if let days = words.otherDays[text] { return context.key(adding: days) }
                if let choice = words.choices[text] { return Todos.dueKey(for: choice, now: context.now, calendar: context.calendar) }
                if let weekday = weekday(list, hasFiller: filler != nil) { return context.next(weekday: weekday) }
                if filler == nil, let day = inDays(text) { return day }
            }
            if let filler, words.dayFillers.contains(filler), let number = Int(text) { return context.next(dayOfMonth: number) }
            return date(list, hasFiller: filler != nil)
        }

        private func weekday(_ list: [String], hasFiller: Bool) -> Int? {
            if list.count == 1, let found = words.weekdays[list[0]] { return found.weak && !hasFiller ? nil : found.day }
            if list.count == 2, words.before.contains(list[0]) { return words.weekdays[list[1]]?.day }
            if list.count >= 2, words.after.contains(list.dropFirst().joined(separator: " ")) { return words.weekdays[list[0]]?.day }
            return nil
        }

        /// "dans 3 jours", "tra una settimana", and in Polish without a number "za tydzień".
        private func inDays(_ text: String) -> String? {
            guard let m = TodoDateParser.match(words.inDays, text) else { return nil }
            let count = m[1].isEmpty ? (words.language == .polish ? 1 : 0) : Int(m[1]) ?? words.numbers[m[1]] ?? 0
            guard count > 0 else { return nil }
            return context.key(adding: count, words.days.contains(m[2]) ? .day : words.weeks.contains(m[2]) ? .weekOfYear : .month)
        }

        /// "3 mars", "1er mars 2027", "3 de março", "3/12" (the day first), also after the weekday ("lundi 3 mars").
        private func date(_ list: [String], hasFiller: Bool) -> String? {
            if list.count > 1, words.weekdays[list[0]] != nil { return date(Array(list.dropFirst()), hasFiller: true) }
            let text = list.joined(separator: " ")
            if let m = TodoDateParser.match(TodoDateParser.dayOfMonth, text), let month = words.months[m[2]] {
                return context.resolve(year: context.year(m[3]), month: month, day: Int(m[1]))
            }
            var patterns = [TodoDateParser.slashed]
            if hasFiller, words.dateMark == "-" { patterns.append(TodoDateParser.dashed) }
            if hasFiller, words.dateMark == "." { patterns.append(TodoDateParser.pointed) }
            for pattern in patterns {
                guard let m = TodoDateParser.match(pattern, text) else { continue }
                return context.resolve(year: context.year(m[3]), month: Int(m[2]), day: Int(m[1]))
            }
            // "2026-12-03", "3.12.": as in every language.
            return list.count == 1 && hasFiller && text.contains(where: \.isNumber) ? context.day(list) : nil
        }

        /// "à 15h", "15h30", "alle 9", "a las 9 de la mañana", "om 15.30 uur". Without a day only after a word for "at".
        private func time(_ raw: [String], withDay: Bool) -> (hour: Int, minute: Int)? {
            var list = raw
            var marked = false
            if let marker = words.timeMarkers.first(where: { list.count > $0.count && Array(list.prefix($0.count)) == $0 }) {
                list.removeFirst(marker.count)
                marked = true
            }
            guard marked || withDay else { return nil }
            var text = list.joined(separator: " ")
            var afternoon: Bool?
            if let part = words.dayParts.first(where: { text.hasSuffix(" " + $0.text) }) {
                text.removeLast(part.text.count + 1)
                afternoon = part.afternoon
            }
            var hour = 0
            var minute = 0
            if let m = TodoDateParser.match(TodoDateParser.hourMinute, text), marked || m[2] == ":" {
                hour = Int(m[1]) ?? 24
                minute = Int(m[3]) ?? 60
            } else if let m = TodoDateParser.match(words.hour, text) {
                hour = Int(m[1]) ?? 24
                minute = Int(m[2]) ?? Int(m[3]) ?? 0
            } else if let h = Int(text), (1...23).contains(h),
                      afternoon != nil || (marked && (words.bareHour == .alone || (words.bareHour == .withDay && withDay))) {
                // As in German and English: a bare hour from 1 to 7 is the afternoon.
                hour = afternoon == nil && h < 8 ? h + 12 : h
            } else {
                return nil
            }
            if let afternoon {
                // "12 de la noche" may be noon or midnight.
                guard hour != 12 else { return nil }
                if afternoon, hour < 12 { hour += 12 }
            }
            return hour < 24 && minute < 60 ? (hour, minute) : nil
        }
    }
}
