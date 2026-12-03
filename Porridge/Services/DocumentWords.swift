import Foundation

/// The words of papers in one language besides German and English, for `DocumentExtractor`: used beside the German and
/// English ones when the document is surely in that language. Compared without case and accents, as whole words;
/// lists are one text with commas.
struct DocumentWords {
    let language: UserLanguage
    /// Words that name a kind, with their weight, as `DocumentExtractor.kindWords`.
    let kinds: [(DocumentKind, [(String, Int)])]
    /// Before the date of the document itself, and before other dates (due, birth, period).
    let dateLabels: [String]
    let otherDateLabels: [String]
    /// Labels of a total, with weight; net amounts and taxes count against a line.
    let amounts: [(String, Int)]
    /// The last word of a company's name, dots aside ("S.r.l." is "srl"), and words of an office or a bank.
    let legalForms: Set<String>
    let organizations: [String]

    private init(
        _ language: UserLanguage, kinds: [(DocumentKind, Int, String)], dateLabels: String, otherDateLabels: String,
        amounts: [(Int, String)], legalForms: String, organizations: String
    ) {
        self.language = language
        self.kinds = DocumentKind.allCases.compactMap { kind in
            let words = kinds.filter { $0.0 == kind }.flatMap { entry in UserLanguage.list(entry.2).map { ($0, entry.1) } }
            return words.isEmpty ? nil : (kind, words)
        }
        self.dateLabels = UserLanguage.list(dateLabels)
        self.otherDateLabels = UserLanguage.list(otherDateLabels)
        self.amounts = amounts.flatMap { entry in UserLanguage.list(entry.1).map { ($0, entry.0) } }
        self.legalForms = UserLanguage.set(legalForms)
        self.organizations = UserLanguage.list(organizations)
    }

    static let all: [DocumentWords] = [french, spanish, italian, dutch, portuguese, polish]

    /// The table of the language the text is surely in, when one of its words is there too (a receipt of names and
    /// numbers looks like any language); nil for German, English and anything unclear.
    static func table(for text: String) -> DocumentWords? {
        guard let language = UserLanguage.sure(of: text), let table = all.first(where: { $0.language == language }) else { return nil }
        let plain = plain(text)
        let words = table.kinds.flatMap { $0.1.map(\.0) } + table.amounts.map(\.0)
        return words.contains { has($0, in: plain) } ? table : nil
    }

    /// Folded words with single spaces, and one around: what `contains(" word ")` finds whole words in.
    static func plain(_ text: String) -> String {
        " " + UserLanguage.fold(text).split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " "
    }

    static func has(_ phrase: String, in plain: String) -> Bool {
        plain.contains(" " + phrase.split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " ")
    }

    static let french = DocumentWords(
        .french,
        kinds: [
            (.invoice, 4, "numéro de facture, facture n, date de facture, montant de la facture, mise en demeure, relance"), (.invoice, 3, "facture"),
            (.receipt, 5, "ticket de caisse, reçu, quittance"), (.receipt, 3, "merci de votre visite, rendu monnaie"), (.receipt, 2, "carte bancaire"),
            (.contract, 5, "contrat"), (.contract, 2, "entre les soussignés, signature"),
            (.statement, 7, "relevé de compte, relevé bancaire"), (.statement, 4, "ancien solde, nouveau solde"),
            (.payslip, 8, "bulletin de paie, bulletin de salaire, fiche de paie"), (.payslip, 3, "salaire brut, net imposable"),
            (.notice, 7, "avis d'imposition, avis d'impôt, notification de décision"), (.notice, 3, "direction générale des finances publiques, préfecture"),
            (.certificate, 5, "attestation, certificat, diplôme"), (.offer, 6, "devis"), (.offer, 4, "offre de prix"),
            (.insurance, 6, "police d'assurance, contrat d'assurance, attestation d'assurance"), (.insurance, 2, "assurance"),
            (.letter, 2, "madame monsieur, cordialement, salutations distinguées"),
        ],
        dateLabels: "date de facture, date de facturation, date d'émission, date, émis le, fait à",
        otherDateLabels: "échéance, à payer avant, payable, naissance, né le, née le, période, livraison, valable, jusqu'au",
        amounts: [(8, "net à payer"), (5, "total ttc, montant ttc, total à payer, montant à payer, montant dû, reste à payer"), (2, "ttc"), (1, "montant"),
                  (-6, "total ht, total hors taxes, sous-total, montant ht, total tva"), (-3, "tva, ht, remise")],
        legalForms: "sa, sas, sasu, sarl, eurl, sci, snc, scop", organizations: "banque, assurance, assurances, mutuelle, mairie, préfecture, trésor public, université, caisse d'épargne, caisse primaire"
    )

    static let spanish = DocumentWords(
        .spanish,
        kinds: [
            (.invoice, 4, "número de factura, factura n, fecha de factura, recordatorio de pago"), (.invoice, 3, "factura"),
            (.receipt, 5, "recibo, ticket de compra, factura simplificada"), (.receipt, 4, "gracias por su compra, gracias por su visita"), (.receipt, 2, "cambio"),
            (.contract, 5, "contrato"), (.contract, 2, "reunidos, firma, cláusulas"),
            (.statement, 7, "extracto bancario, extracto de cuenta, estado de cuenta"), (.statement, 4, "saldo anterior, saldo final"),
            (.payslip, 8, "nómina, recibo de salarios, recibo de nómina"), (.payslip, 3, "líquido a percibir, total devengado"),
            (.notice, 5, "resolución, notificación, liquidación provisional"), (.notice, 3, "agencia tributaria, ayuntamiento, expediente"),
            (.certificate, 5, "certificado, diploma, título oficial"), (.offer, 6, "presupuesto, cotización"), (.offer, 4, "oferta"),
            (.insurance, 6, "póliza de seguro, póliza, número de póliza"), (.insurance, 2, "seguro, seguros"),
            (.letter, 2, "estimado, estimada, estimados, atentamente, un cordial saludo"),
        ],
        dateLabels: "fecha de factura, fecha de emisión, fecha de expedición, fecha",
        otherDateLabels: "vencimiento, vence, nacimiento, período, entrega, válido hasta, válida hasta, hasta",
        amounts: [(5, "total a pagar, importe total, total factura, total con iva, total iva incluido, importe a pagar"), (1, "importe"), (10, "iva incluido, iva incluida"),
                  (-6, "base imponible, total iva, total sin iva"), (-3, "iva, irpf, descuento, cambio, entregado")],
        legalForms: "sa, sl, slu, sau, sll, scp", organizations: "banco, seguros, ayuntamiento, agencia tributaria, universidad, seguridad social, caixa"
    )

    static let italian = DocumentWords(
        .italian,
        kinds: [
            (.invoice, 4, "numero fattura, fattura n, data fattura, sollecito di pagamento"), (.invoice, 3, "fattura, bolletta"),
            (.receipt, 5, "ricevuta, scontrino, documento commerciale"), (.receipt, 3, "resto, grazie e arrivederci"),
            (.contract, 5, "contratto"), (.contract, 2, "le parti, firma"),
            (.statement, 7, "estratto conto"), (.statement, 4, "saldo iniziale, saldo finale"),
            (.payslip, 8, "busta paga, cedolino"), (.payslip, 3, "netto in busta, retribuzione"),
            (.notice, 5, "avviso di accertamento, provvedimento, cartella di pagamento"), (.notice, 3, "agenzia delle entrate, protocollo"),
            (.certificate, 5, "certificato, attestato, diploma"), (.offer, 6, "preventivo"), (.offer, 4, "offerta"),
            (.insurance, 6, "polizza, numero polizza, polizza assicurativa"), (.insurance, 2, "assicurazione"),
            (.letter, 2, "gentile, egregio, spettabile, cordiali saluti, distinti saluti"),
        ],
        dateLabels: "data fattura, data di emissione, data emissione, data",
        otherDateLabels: "scadenza, entro il, nascita, nato il, nata il, periodo, consegna, valido fino, valida fino",
        amounts: [(5, "totale da pagare, totale fattura, totale documento, importo totale, netto a pagare, totale complessivo, totale ivato"), (1, "importo"),
                  (-6, "totale imponibile, imponibile, subtotale, totale iva"), (-3, "iva, sconto, resto, contanti"), (3, "netto a pagare"), (10, "iva inclusa, iva compresa")],
        legalForms: "srl, srls, spa, snc, sas, sapa, scarl", organizations: "banca, assicurazioni, assicurazione, comune di, agenzia delle entrate, università, poste italiane, inps"
    )

    static let dutch = DocumentWords(
        .dutch,
        kinds: [
            (.invoice, 4, "factuurnummer, factuurdatum, factuurbedrag, betalingsherinnering, aanmaning"), (.invoice, 3, "factuur"),
            (.receipt, 5, "kassabon, bonnetje, kwitantie, betaalbewijs"), (.receipt, 4, "bedankt voor uw aankoop, bedankt voor uw bezoek"), (.receipt, 2, "wisselgeld"),
            (.contract, 5, "overeenkomst, huurcontract, arbeidsovereenkomst, contractnummer"), (.contract, 2, "handtekening, partijen"),
            (.statement, 7, "rekeningafschrift, bankafschrift"), (.statement, 4, "vorig saldo, nieuw saldo, beginsaldo, eindsaldo"),
            (.payslip, 8, "loonstrook, salarisstrook, loonspecificatie, salarisspecificatie"), (.payslip, 3, "brutoloon, nettoloon"),
            (.notice, 5, "beschikking, besluit, aanslag, voorlopige aanslag"), (.notice, 3, "belastingdienst, gemeente, kenmerk"),
            (.certificate, 5, "certificaat, getuigschrift, diploma, verklaring"), (.offer, 6, "offerte, offertenummer, prijsopgave"),
            (.insurance, 6, "polis, polisblad, polisnummer, verzekeringspolis"), (.insurance, 2, "verzekering, premie"),
            (.letter, 2, "geachte, beste, met vriendelijke groet, hoogachtend"),
        ],
        dateLabels: "factuurdatum, datum, dagtekening",
        otherDateLabels: "vervaldatum, vervaldag, uiterlijk, betalen voor, geboortedatum, geboren, periode, leverdatum, geldig tot",
        amounts: [(5, "te betalen, totaal te betalen, totaalbedrag, factuurbedrag, totaal incl btw, totaal inclusief btw, totaal incl, totaal inclusief"),
                  (4, "incl btw, inclusief btw"), (3, "totaal"), (1, "bedrag"),
                  (-6, "totaal excl, totaal exclusief, totaal btw"), (-3, "subtotaal, btw, korting, wisselgeld, excl btw, exclusief btw")],
        legalForms: "bv, nv, vof, cv", organizations: "belastingdienst, gemeente, verzekeringen, verzekering, universiteit, zorgverzekeraar, uwv"
    )

    static let portuguese = DocumentWords(
        .portuguese,
        kinds: [
            (.invoice, 4, "nota fiscal, número da fatura, data da fatura, aviso de cobrança, boleto"), (.invoice, 3, "fatura, factura"),
            (.receipt, 5, "recibo, cupom fiscal, talão, comprovante de pagamento"), (.receipt, 4, "obrigado pela preferência, obrigado pela sua compra"), (.receipt, 2, "troco"),
            (.contract, 5, "contrato"), (.contract, 2, "contratante, contratada, cláusula, assinatura"),
            (.statement, 7, "extrato bancário, extrato de conta, extrato da conta, extrato"), (.statement, 4, "saldo anterior, saldo final"),
            (.payslip, 8, "contracheque, holerite, recibo de vencimento, recibo de pagamento de salário"), (.payslip, 3, "salário base, líquido a receber"),
            (.notice, 5, "notificação, intimação, despacho"), (.notice, 3, "receita federal, autoridade tributária, prefeitura, câmara municipal"),
            (.certificate, 5, "certificado, certidão, atestado, diploma"), (.offer, 6, "orçamento, cotação"), (.offer, 4, "proposta comercial"),
            (.insurance, 6, "apólice, apólice de seguro, número da apólice"), (.insurance, 2, "seguro, seguros"),
            (.letter, 2, "prezado, prezada, prezados, atenciosamente, com os melhores cumprimentos, caro senhor"),
        ],
        dateLabels: "data de emissão, data da emissão, data da fatura, emissão, data",
        otherDateLabels: "vencimento, vence, nascimento, período, entrega, validade, válido até, pagar até",
        amounts: [(5, "total a pagar, valor a pagar, valor total, total geral, total da nota, total com iva, valor cobrado"), (1, "valor"), (10, "iva incluído, iva incluida"),
                  (-6, "total sem iva, total iva, valor do icms, valor do iss"), (-3, "iva, icms, desconto, troco, base de cálculo")],
        legalForms: "sa, ltda, lda, eireli, epp", organizations: "banco, seguros, prefeitura, câmara municipal, receita federal, autoridade tributária, universidade, caixa econômica"
    )

    static let polish = DocumentWords(
        .polish,
        kinds: [
            (.invoice, 4, "faktura vat, numer faktury, faktura nr, wezwanie do zapłaty, przypomnienie o płatności"), (.invoice, 3, "faktura, rachunek"),
            (.receipt, 6, "paragon fiskalny, paragon"), (.receipt, 4, "pokwitowanie, dziękujemy za zakupy"), (.receipt, 2, "reszta"),
            (.contract, 5, "umowa"), (.contract, 2, "strony, podpis, zleceniobiorca, zleceniodawca"),
            (.statement, 7, "wyciąg bankowy, wyciąg z rachunku, wyciąg z konta"), (.statement, 4, "saldo początkowe, saldo końcowe"),
            (.payslip, 8, "pasek wynagrodzeń, odcinek płacowy, lista płac"), (.payslip, 3, "wynagrodzenie brutto, do wypłaty"),
            (.notice, 6, "decyzja, postanowienie, zawiadomienie"), (.notice, 3, "urząd skarbowy, urząd miasta, pouczenie"),
            (.certificate, 5, "zaświadczenie, certyfikat, świadectwo, dyplom"), (.offer, 6, "kosztorys, oferta cenowa"), (.offer, 4, "oferta"),
            (.insurance, 6, "polisa, numer polisy, polisa ubezpieczeniowa"), (.insurance, 2, "ubezpieczenie, składka"),
            (.letter, 2, "szanowny panie, szanowna pani, szanowni państwo, z poważaniem"),
        ],
        dateLabels: "data wystawienia, wystawiono dnia, wystawiono, data",
        otherDateLabels: "termin płatności, zapłaty do, data sprzedaży, data urodzenia, urodzony, urodzona, okres, dostawy, ważny do, ważna do, ważne do",
        amounts: [(6, "do zapłaty, razem do zapłaty, kwota do zapłaty, suma pln, wartość brutto, razem brutto"), (3, "razem, suma, ogółem"), (1, "kwota"),
                  (-6, "razem netto, wartość netto, suma ptu"), (-3, "ptu, podatek, rabat, reszta, gotówka")],
        legalForms: "oo, sa, spj, spk", organizations: "urząd, ubezpieczeń, ubezpieczenia, uniwersytet, spółdzielnia, starostwo, zus, pzu"
    )
}
