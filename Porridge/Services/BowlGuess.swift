import Accelerate
import Foundation
import SwiftData

/// A bowl for an Inbox entry nobody suggested one for yet, guessed on the device from where the user put similar
/// entries before. Written into `Note.suggestedProjectIDs` like the other suggestions ("✦ Bowl", "Suggested bowl: …"),
/// only ever a suggestion. It comes last: the sender rule of documents (`Documents.suggestedBowl`) and the model's
/// answer with the summary (`Inbox.promptLine`) come first, and a suggestion already there is never replaced.
///
/// Two rules, the first that gives a bowl wins:
/// 1. A link whose site (`registrableDomain`) is at least `minimumDomainLinks` times in one active bowl and in no other
///    as often: that bowl, also when its page is short or could not be read.
/// 2. The `neighbourCount` filed entries most like it (`SimilarEntries` profiles, cosine at least `minimumScore`) vote:
///    a bowl at least `minimumVotes` of them are in, and more than half of them, is suggested.
///
/// Never for to-dos, to-dos imported from Reminders, images without text read out of them, or entries with nothing but
/// a short title. Only active bowls that may be changed here count. A suggestion the user dropped for an entry
/// (`BowlRejections`) is not made again for it.
enum BowlGuess {
    /// The cosine (of the centered profile vectors) a filed entry needs to have a vote.
    static let minimumScore: Float = 0.35
    /// How many of the most similar filed entries vote.
    static let neighbourCount = 5
    /// How many votes a bowl needs at least.
    static let minimumVotes = 2
    /// Distinct words (of 3 letters and more, `SimilarEntries.profiles`) an entry needs to be guessed by its content.
    static let minimumContentWords = 5
    /// Links of the same site in one bowl before that bowl is suggested for another link of it.
    static let minimumDomainLinks = 2
    /// Only the newest Inbox entries are looked at.
    static let maximumLookedAt = 150

    // MARK: Rule 1: the site of a link

    /// Second-level labels under a country's domain that are not a site of their own ("bbc.co.uk", "abc.net.au").
    private static let secondLevels: Set<String> = ["co", "com", "net", "org", "ac", "gov", "edu", "ne", "or", "go", "gv", "nic"]

    /// The site of a host, without "www." and sub-domains: "blog.example.com" → "example.com", "www.bbc.co.uk" →
    /// "bbc.co.uk". Without a list of public suffixes: two labels, three under a country's second level.
    static func registrableDomain(_ host: String) -> String? {
        var labels = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")).split(separator: ".").map(String.init)
        guard labels.count >= 2, !labels.contains(where: \.isEmpty) else { return nil }
        // An address by number is no site.
        if labels.allSatisfy({ $0.allSatisfy(\.isNumber) }) { return nil }
        if labels.first == "www" { labels.removeFirst() }
        guard labels.count >= 2 else { return nil }
        let count = labels.count >= 3 && labels[labels.count - 1].count == 2 && secondLevels.contains(labels[labels.count - 2]) ? 3 : 2
        return labels.suffix(count).joined(separator: ".")
    }

    static func registrableDomain(ofURL url: String?) -> String? {
        guard let url, let host = URL(string: url)?.host else { return nil }
        return registrableDomain(host)
    }

    /// The bowl links of `domain` were filed into most often: at least `minimumDomainLinks` of them, and more than in
    /// any other bowl (a tie suggests none). `filed` holds the site and the bowl of every filed link.
    static func domainBowl(for domain: String, filed: [(domain: String, bowl: String)]) -> String? {
        var counts: [String: Int] = [:]
        for link in filed where link.domain == domain { counts[link.bowl, default: 0] += 1 }
        let ranked = counts.sorted { $0.value > $1.value }
        guard let best = ranked.first, best.value >= minimumDomainLinks else { return nil }
        if ranked.count > 1, ranked[1].value == best.value { return nil }
        return best.key
    }

    // MARK: Rule 2: the most similar filed entries vote

    /// Whether the passages of an entry say enough to compare it: more than its title, and `minimumContentWords`
    /// distinct words.
    static func hasEnoughContent(_ chunks: [ChatChunk], profile: SimilarEntries.Profile?) -> Bool {
        let content = chunks.filter { SimilarEntries.contentParts.contains($0.part) }
        guard content.contains(where: { $0.part != .title }) else { return false }
        return (profile?.words.count ?? 0) >= minimumContentWords
    }

    /// The bowl the most similar filed entries are in. `bowlOf` gives the bowl of every filed entry that counts (in
    /// an active bowl that may be changed here). Only entries with a vector vote: words alone are too weak a reason.
    static func vote(for id: UUID, profiles: [UUID: SimilarEntries.Profile], bowlOf: [UUID: String]) -> String? {
        guard let target = profiles[id]?.vector else { return nil }
        var neighbours: [(id: UUID, score: Float)] = []
        for (other, bowl) in bowlOf where other != id && !bowl.isEmpty {
            guard let vector = profiles[other]?.vector, vector.count == target.count else { continue }
            let score = vDSP.dot(target, vector)
            if score >= minimumScore { neighbours.append((other, score)) }
        }
        // The same order every time, also for equal scores.
        neighbours.sort { $0.score != $1.score ? $0.score > $1.score : $0.id.uuidString < $1.id.uuidString }
        let voters = neighbours.prefix(neighbourCount)
        var votes: [String: Int] = [:]
        for voter in voters { votes[bowlOf[voter.id]!, default: 0] += 1 }
        let ranked = votes.sorted { $0.value > $1.value }
        guard let best = ranked.first, best.value >= minimumVotes, best.value * 2 > voters.count else { return nil }
        return best.key
    }

    // MARK: Which entries

    /// The entries a bowl may be guessed for: in the Inbox, nothing suggested yet, not a to-do or one imported from
    /// Reminders, not an image without text read out of it.
    @MainActor
    static func isCandidate(_ note: Note) -> Bool {
        guard note.isInInbox, note.suggestedProjectIDs.isEmpty, !note.isEmptyLeftover else { return false }
        if note.isTodo || note.fromReminder != nil { return false }
        if note.isImage, (note.pageText ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           (note.summary ?? "").isEmpty, note.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return false
        }
        return true
    }

    /// The guess for one entry, or nil. `chunks` are its passages in the index.
    @MainActor
    static func guess(
        for note: Note, chunks: [ChatChunk], profiles: [UUID: SimilarEntries.Profile], bowlOf: [UUID: String],
        filedLinks: [(domain: String, bowl: String)], isRejected: (String) -> Bool
    ) -> String? {
        guard isCandidate(note) else { return nil }
        if note.isLink, let domain = registrableDomain(ofURL: note.url),
           let bowl = domainBowl(for: domain, filed: filedLinks), !isRejected(bowl) {
            return bowl
        }
        guard hasEnoughContent(chunks, profile: profiles[note.id]) else { return nil }
        guard let bowl = vote(for: note.id, profiles: profiles, bowlOf: bowlOf), !isRejected(bowl) else { return nil }
        return bowl
    }

    /// Guesses a bowl for the newest Inbox entries without a suggestion and writes it into them. Returns how many got
    /// one. Cheap when nothing changed since the last run (same index, same entries waiting, same rejections).
    @MainActor
    @discardableResult
    static func run(
        _ notes: [Note], bowls: [NoteFolder], in context: ModelContext?, index: NoteIndex = .shared,
        rejections: BowlRejections? = nil
    ) -> Int {
        let rejections = rejections ?? .shared
        let waiting = Array(notes.filter(isCandidate).sorted { $0.createdAt > $1.createdAt }.prefix(maximumLookedAt))
        guard !waiting.isEmpty else { return 0 }
        // What the guess depends on besides the index: which entries wait, where the others are, which bowls are open.
        var hasher = Hasher()
        for note in notes where !note.isDeleted { hasher.combine(note.projectIDs.first) }
        for bowl in bowls { hasher.combine(bowl.id); hasher.combine(bowl.isArchived) }
        let signature = "\(index.version)|\(rejections.count)|\(hasher.finalize())|" + waiting.map(\.id.uuidString).joined()
        if signature == lastSignature { return 0 }
        lastSignature = signature
        let changed = apply(to: waiting, all: notes, bowls: bowls, chunksByNote: index.chunksByNote,
                            profiles: SimilarEntries.currentProfiles(index: index), rejections: rejections,
                            isReadOnly: { BowlSharing.shared.isReadOnly($0) })
        if changed > 0 { try? context?.save() }
        return changed
    }

    @MainActor private static var lastSignature = ""

    /// The work of `run`, on what is handed in (tests give their own profiles and passages).
    @MainActor
    @discardableResult
    static func apply(
        to waiting: [Note], all notes: [Note], bowls: [NoteFolder], chunksByNote: [UUID: [ChatChunk]],
        profiles: [UUID: SimilarEntries.Profile], rejections: BowlRejections, isReadOnly: (UUID) -> Bool = { _ in false }
    ) -> Int {
        let open = Set(bowls.filter { !$0.isArchived && !isReadOnly($0.id) }.map(Projects.key))
        guard !open.isEmpty else { return 0 }
        var bowlOf: [UUID: String] = [:]
        var filedLinks: [(domain: String, bowl: String)] = []
        for note in notes where !note.isDeleted {
            guard let bowl = note.projectIDs.first(where: open.contains) else { continue }
            bowlOf[note.id] = bowl
            if let domain = registrableDomain(ofURL: note.url) { filedLinks.append((domain, bowl)) }
        }
        guard !bowlOf.isEmpty else { return 0 }
        var changed = 0
        for note in waiting {
            let id = note.id
            guard let bowl = guess(for: note, chunks: chunksByNote[id] ?? [], profiles: profiles, bowlOf: bowlOf,
                                   filedLinks: filedLinks, isRejected: { rejections.contains(note: id, bowl: $0) }) else { continue }
            // Only a suggestion, not a change by the user: `updatedAt` stays.
            note.suggestedProjectIDs = [bowl]
            changed += 1
        }
        return changed
    }
}

// MARK: - Suggestions the user dropped

/// The bowl suggestions dropped ("Drop Suggestion"): entry and bowl, so the same suggestion does not come back for the
/// same entry, from `BowlGuess`, the model or the sender rule. Kept in this device's settings and in iCloud key-value
/// storage (key `bowlSuggestionsDropped`), merged with what other devices wrote, so another device does not suggest
/// it again either; at most `limit` pairs, the oldest go first. Test runs keep it in memory only.
@MainActor
final class BowlRejections {
    static let shared: BowlRejections = {
        let isTest = DataLocation.testFolder != nil || UserDefaults.standard.bool(forKey: "emptyStore")
            || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        return isTest ? BowlRejections() : BowlRejections(defaults: .standard, cloud: .default)
    }()

    static let storageKey = "bowlSuggestionsDropped"
    /// About 75 bytes each: some 75 KB of the 1 MB of key-value storage at most.
    static let limit = 1000

    private(set) var pairs: [String] = []
    private var lookup: Set<String> = []
    private let defaults: UserDefaults?
    private let cloud: NSUbiquitousKeyValueStore?
    private var observer: NSObjectProtocol?

    init(defaults: UserDefaults? = nil, cloud: NSUbiquitousKeyValueStore? = nil) {
        self.defaults = defaults
        self.cloud = cloud
        set(Self.decode(defaults?.array(forKey: Self.storageKey)))
        if let cloud {
            observer = NotificationCenter.default.addObserver(
                forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: cloud, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.followCloud() }
            }
            followCloud()
        }
    }

    var count: Int { pairs.count }

    static func key(note: UUID, bowl: String) -> String { note.uuidString + " " + bowl }

    func contains(note: UUID, bowl: String) -> Bool { lookup.contains(Self.key(note: note, bowl: bowl)) }

    /// The entry's suggested bowls are not to be suggested for it again.
    func remember(_ note: Note) {
        add(note.suggestedProjectIDs.map { Self.key(note: note.id, bowl: $0) })
    }

    func add(_ new: [String]) {
        var seen = lookup
        var all = pairs
        for pair in new where !pair.isEmpty && !seen.contains(pair) {
            seen.insert(pair)
            all.append(pair)
        }
        if all.count > Self.limit { all = Array(all.suffix(Self.limit)) }
        guard all != pairs else { return }
        set(all)
        defaults?.set(pairs, forKey: Self.storageKey)
        cloud?.set(pairs, forKey: Self.storageKey)
    }

    private func set(_ list: [String]) {
        pairs = list
        lookup = Set(list)
    }

    private static func decode(_ value: [Any]?) -> [String] {
        (value ?? []).compactMap { $0 as? String }
    }

    private func followCloud() {
        add(Self.decode(cloud?.array(forKey: Self.storageKey)))
    }
}
