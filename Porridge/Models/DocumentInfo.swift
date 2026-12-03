import Foundation

/// What kind of paper a document is. Stored by its raw value, so new kinds can come without a change of the store.
enum DocumentKind: String, CaseIterable, Codable, Identifiable {
    case invoice
    case receipt
    case contract
    case letter
    case statement
    case payslip
    case notice
    case certificate
    case offer
    case insurance
    case other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .invoice: String(localized: "Invoice")
        case .receipt: String(localized: "Receipt")
        case .contract: String(localized: "Contract")
        case .letter: String(localized: "Letter")
        case .statement: String(localized: "Statement")
        case .payslip: String(localized: "Payslip")
        case .notice: String(localized: "Official Notice")
        case .certificate: String(localized: "Certificate")
        case .offer: String(localized: "document.quote", defaultValue: "Quote", comment: "Kind of document: an offer with prices; not a quotation")
        case .insurance: String(localized: "Insurance")
        case .other: String(localized: "document.other", defaultValue: "Other", comment: "Kind of document: none of the others")
        }
    }

    /// The same in English whatever the app's language: for what a model reads, and for what it answers.
    var fixedTitle: String {
        switch self {
        case .invoice: "Invoice"
        case .receipt: "Receipt"
        case .contract: "Contract"
        case .letter: "Letter"
        case .statement: "Statement"
        case .payslip: "Payslip"
        case .notice: "Official Notice"
        case .certificate: "Certificate"
        case .offer: "Quote"
        case .insurance: "Insurance"
        case .other: "Other"
        }
    }

    var symbol: String {
        switch self {
        case .invoice: "doc.text"
        case .receipt: "receipt"
        case .contract: "signature"
        case .letter: "envelope"
        case .statement: "list.bullet.rectangle"
        case .payslip: "banknote"
        case .notice: "building.columns"
        case .certificate: "checkmark.seal"
        case .offer: "tag"
        case .insurance: "umbrella"
        case .other: "doc"
        }
    }

    /// German and English words for each kind, singular and plural, besides the raw value: what a model writes
    /// for a kind, what a search or a chat question names it by.
    static let words: [String: DocumentKind] = {
        let lists: [(DocumentKind, [String])] = [
            (.invoice, ["rechnung", "rechnungen", "invoices", "bill", "bills", "faktura", "fakturen", "mahnung", "mahnungen",
                        "zahlungserinnerung", "zahlungserinnerungen", "payment reminder", "payment reminders"]),
            (.receipt, ["quittung", "quittungen", "kassenbon", "kassenbons", "kassenbeleg", "kassenbelege", "beleg", "belege", "bon", "bons", "receipts"]),
            (.contract, ["vertrag", "verträge", "vertraege", "vereinbarung", "vereinbarungen", "contracts", "agreement", "agreements"]),
            (.letter, ["brief", "briefe", "schreiben", "anschreiben", "letters"]),
            (.statement, ["kontoauszug", "kontoauszüge", "kontoauszuege", "auszug", "auszüge", "statements"]),
            (.payslip, ["gehaltsabrechnung", "gehaltsabrechnungen", "lohnabrechnung", "lohnabrechnungen", "entgeltabrechnung",
                        "entgeltabrechnungen", "lohnzettel", "payslips", "pay slip", "pay slips"]),
            (.notice, ["bescheid", "bescheide", "steuerbescheid", "steuerbescheide", "official notice", "notices"]),
            (.certificate, ["bescheinigung", "bescheinigungen", "zeugnis", "zeugnisse", "zertifikat", "zertifikate", "urkunde", "urkunden", "certificates"]),
            (.offer, ["angebot", "angebote", "kostenvoranschlag", "kostenvoranschläge", "quote", "quotes", "quotation", "quotations", "offers"]),
            (.insurance, ["versicherung", "versicherungen", "versicherungsschein", "versicherungsscheine", "police", "policen", "policy", "policies", "insurances"]),
            (.other, ["sonstiges", "andere", "anderes"]),
        ]
        var words: [String: DocumentKind] = [:]
        for (kind, list) in lists { for word in list { words[word] = kind } }
        return words
    }()

    /// The kind a word names ("Rechnungen", "contract", "Quittung", "facturas"); nil for one that is not known.
    static func named(_ word: String) -> DocumentKind? {
        let key = word.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return DocumentKind(rawValue: key) ?? words[key] ?? otherWords[UserLanguage.fold(key)]
    }

    /// The words of the other languages that mean no more than a kind of document in any of them (`ChatWords`).
    private static let otherWords: [String: DocumentKind] = {
        // "Avis" is a company, the others are English words or say too little alone.
        let ambiguous: Set<String> = ["avis", "ticket", "tickets", "salaire", "salaires", "decyzje", "attestation", "attestations", "listy", "estratto", "estratti"]
        var words: [String: DocumentKind] = [:]
        for table in ChatWords.all {
            for (word, kind) in table.documents where !ambiguous.contains(word) { words[word] = kind }
        }
        return words
    }()

    /// Kinds whose amount is worth showing: what was paid, is to be paid, or was offered.
    var hasAmount: Bool {
        switch self {
        case .invoice, .receipt, .statement, .payslip, .notice, .offer, .insurance: true
        case .contract, .letter, .certificate, .other: false
        }
    }
}

/// What a document is about, read out of it (on the device, and by the summary's model) or set by hand: its kind,
/// its date, who sent it and the amount. It is kept with the file it describes, inside the note's list of
/// attachments (`Attachment.document`), so it syncs with that list and needs no field of its own in the store.
struct DocumentInfo: Codable, Hashable {
    /// `DocumentKind` raw value.
    var kindRaw: String?
    /// The date on the document, "yyyy-MM-dd" (a calendar day, no time zone).
    var day: String?
    /// The company, office or person the document comes from.
    var correspondent: String?
    /// The total, "1234.56 EUR": a plain decimal with a point, then the currency code if one is known.
    var amount: String?
    /// Changed by hand: what is read automatically no longer replaces it.
    var isEdited: Bool?
    // No longer used: the app keeps no payment status or payment deadline (owner decision). The keys stay so that
    // documents stored and synced with them still decode; nothing reads, shows or writes them any more.
    var dueDay: String?
    var isPaid: Bool?
    var paidDay: String?

    init(kind: DocumentKind? = nil, day: String? = nil, correspondent: String? = nil, amount: String? = nil, isEdited: Bool? = nil) {
        kindRaw = kind?.rawValue
        self.day = day
        self.correspondent = correspondent
        self.amount = amount
        self.isEdited = isEdited
    }

    var kind: DocumentKind? {
        get { kindRaw.flatMap(DocumentKind.init(rawValue:)) }
        set { kindRaw = newValue?.rawValue }
    }

    var edited: Bool { isEdited == true }

    /// Nothing known about the document.
    var isEmpty: Bool { kind == nil && day == nil && correspondent == nil && amount == nil }

    /// Says the paper is a document worth listing: a kind other than "other", or a sender.
    var isMeaningful: Bool { (kind != nil && kind != .other) || correspondent != nil }

    /// The date on the document as a day at noon in the current calendar; nil when there is none.
    var date: Date? { DocumentInfo.date(fromDay: day) }

    /// The fields of `other` that are known fill or replace these; `other` wins where it knows something. "Other"
    /// never replaces a kind that says more.
    func merged(with other: DocumentInfo) -> DocumentInfo {
        var result = self
        if let kind = other.kind, kind != .other || result.kind == nil { result.kind = kind }
        if let day = other.day { result.day = day }
        if let correspondent = other.correspondent { result.correspondent = correspondent }
        if let amount = other.amount { result.amount = amount }
        // The unused payment keys of either side stay as they were stored; nothing sets them.
        result.dueDay = result.dueDay ?? other.dueDay
        result.isPaid = result.isPaid ?? other.isPaid
        result.paidDay = result.paidDay ?? other.paidDay
        return result
    }

    // MARK: Days

    /// Day keys are Gregorian whatever calendar the device uses (Japanese, Buddhist …), in the device's time zone.
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }()

    static func dayKey(_ date: Date, calendar: Calendar = DocumentInfo.calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func dayKey(year: Int, month: Int, day: Int) -> String? {
        guard (1900...2200).contains(year), (1...12).contains(month), (1...31).contains(day) else { return nil }
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        let calendar = Calendar(identifier: .gregorian)
        // 31 February is no day.
        guard let date = calendar.date(from: components), calendar.component(.day, from: date) == day else { return nil }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    static func date(fromDay day: String?, calendar: Calendar = DocumentInfo.calendar) -> Date? {
        guard let day else { return nil }
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, dayKey(year: parts[0], month: parts[1], day: parts[2]) != nil else { return nil }
        var components = DateComponents()
        components.year = parts[0]
        components.month = parts[1]
        components.day = parts[2]
        components.hour = 12
        return calendar.date(from: components)
    }

    // MARK: Amounts

    /// The value and currency of a stored amount ("119.00 EUR").
    static func parts(ofAmount amount: String?) -> (value: Decimal, currency: String?)? {
        guard let amount else { return nil }
        let pieces = amount.split(separator: " ")
        guard let first = pieces.first, let value = Decimal(string: String(first), locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        return (value, pieces.count > 1 ? String(pieces[1]) : nil)
    }

    /// The amount as the user reads it, "119,00 €" in German.
    var amountText: String? { amountText(locale: .current) }

    private func amountText(locale: Locale) -> String? {
        guard let (value, currency) = DocumentInfo.parts(ofAmount: amount) else { return amount }
        if let currency {
            return value.formatted(.currency(code: currency).locale(locale))
        }
        return value.formatted(.number.precision(.fractionLength(2)).locale(locale))
    }

    /// The date as the user reads it, "3 Mar 2026".
    var dayText: String? { date?.formatted(date: .abbreviated, time: .omitted) }

    /// One line about the document: "Invoice · Telekom · 119,00 € · 2 Mar 2026".
    var line: String {
        var parts: [String] = []
        if let kind, kind != .other || correspondent == nil { parts.append(kind.title) }
        if let correspondent { parts.append(correspondent) }
        if let amountText, kind?.hasAmount ?? true { parts.append(amountText) }
        if let dayText { parts.append(dayText) }
        return parts.joined(separator: " · ")
    }

    /// A short name for a chip: "Invoice · Telekom", the sender alone without a kind, "Document" without either.
    var shortLabel: String {
        let parts = [kind?.title, correspondent].compactMap { $0 }
        return parts.isEmpty ? String(localized: "Document") : parts.joined(separator: " · ")
    }

    /// The document in a sentence, for the chat's passages: "Invoice from Telekom, dated 2 Mar 2026, amount 119,00 €";
    /// English in every language (`Locale.forModels`).
    var sentence: String {
        var text = (kind ?? .other).fixedTitle
        if let correspondent { text += " from " + correspondent }
        if let date { text += ", dated " + date.modelText(date: .abbreviated, time: .omitted) }
        if let amount = amountText(locale: .forModels) { text += ", amount " + amount }
        return text
    }

    /// The words a search finds the document by.
    var searchText: String {
        [kind?.title, kind?.rawValue, correspondent, day, amount, amountText].compactMap { $0 }.joined(separator: " ")
    }
}
