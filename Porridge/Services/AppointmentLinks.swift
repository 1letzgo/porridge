import Foundation
import Observation
import SwiftData

/// An appointment as an entry remembers it: enough to show it without the calendar (another device, no access, a
/// day long gone) and to find it again in the calendar.
struct AppointmentRef: Codable, Hashable {
    /// The occurrence: series and start (`key(seriesID:start:)`).
    var key: String
    /// The series (`CalendarAppointment.seriesID`): every occurrence of a repeating appointment shares it.
    var seriesID: String
    var title: String
    var start: Date
    var end: Date
    var isAllDay: Bool

    init(_ appointment: CalendarAppointment) {
        key = appointment.key
        seriesID = appointment.seriesID
        title = appointment.title
        start = appointment.start
        end = appointment.end
        isAllDay = appointment.isAllDay
    }

    static func key(seriesID: String, start: Date) -> String {
        "\(seriesID)|\(Int(start.timeIntervalSince1970.rounded()))"
    }

    /// The same occurrence: the same key, or the same series on the same day (the appointment was moved within it).
    func matches(_ appointment: CalendarAppointment, calendar: Calendar = .current) -> Bool {
        key == appointment.key || (seriesID == appointment.seriesID && calendar.isDate(start, inSameDayAs: appointment.start))
    }

    /// "Today, 10:00", "Mon 24 Nov, 10:00" or, all day, only the day.
    var when: String { AppointmentRef.when(start: start, isAllDay: isAllDay) }

    static func when(start: Date, isAllDay: Bool, calendar: Calendar = .current) -> String {
        let day: String
        if calendar.isDateInToday(start) {
            day = String(localized: "Today")
        } else if calendar.isDateInYesterday(start) {
            day = String(localized: "Yesterday")
        } else if calendar.isDateInTomorrow(start) {
            day = String(localized: "Tomorrow")
        } else {
            day = start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        }
        return isAllDay ? day : "\(day), \(start.formatted(date: .omitted, time: .shortened))"
    }
}

/// Which entries belong to which appointment, and which bowl an appointment (a whole series) belongs to. Synced
/// through iCloud key-value storage, not CloudKit records: each link keeps when it changed, and the two sides are
/// merged link by link. A removed link stays as a tombstone for a while, so that it is not brought back by a device
/// that did not see the removal, and so that a meeting is not linked again automatically.
struct AppointmentLedger: Codable, Equatable {
    struct NoteLink: Codable, Equatable {
        /// nil: the link was removed.
        var ref: AppointmentRef?
        var changedAt: Date
    }

    struct BowlLink: Codable, Equatable {
        /// `Projects.key` of the bowl; nil: taken out of its bowl.
        var bowl: String?
        var changedAt: Date
    }

    /// By note id.
    var notes: [String: NoteLink] = [:]
    /// By series (`AppointmentRef.seriesID`).
    var bowls: [String: BowlLink] = [:]

    /// Link by link, the later change wins.
    static func merged(_ a: AppointmentLedger?, _ b: AppointmentLedger?) -> AppointmentLedger {
        guard let a else { return b ?? AppointmentLedger() }
        guard let b else { return a }
        var result = a
        for (id, link) in b.notes where (result.notes[id]?.changedAt ?? .distantPast) < link.changedAt {
            result.notes[id] = link
        }
        for (id, link) in b.bowls where (result.bowls[id]?.changedAt ?? .distantPast) < link.changedAt {
            result.bowls[id] = link
        }
        return result
    }

    /// Without tombstones older than `keepTombstones`.
    func pruned(now: Date = Date()) -> AppointmentLedger {
        var result = self
        let cutoff = now.addingTimeInterval(-AppointmentLedger.keepTombstones)
        result.notes = notes.filter { $0.value.ref != nil || $0.value.changedAt > cutoff }
        result.bowls = bowls.filter { $0.value.bowl != nil || $0.value.changedAt > cutoff }
        return result
    }

    static let keepTombstones: TimeInterval = 90 * 86400

    /// The bowl is gone (deleted, or a shared bowl left): the series filed into it are taken out of it (a tombstone
    /// each), so their appointments show in Today again (and can be filed anew) instead of nowhere.
    func forgettingBowl(_ bowl: String, now: Date = Date()) -> AppointmentLedger {
        var result = self
        for (series, link) in bowls where link.bowl == bowl {
            result.bowls[series] = BowlLink(bowl: nil, changedAt: now)
        }
        return result
    }

    /// The entries are gone (copies of a shared bowl that were deleted): their links are removed (a tombstone each).
    func forgettingNotes(_ ids: Set<String>, now: Date = Date()) -> AppointmentLedger {
        var result = self
        for id in ids where notes[id]?.ref != nil {
            result.notes[id] = NoteLink(ref: nil, changedAt: now)
        }
        return result
    }

    /// `to` (an entry of my own made from a copy) is linked as `from` is, unless it has a link already.
    func copyingLink(from: String, to: String, now: Date = Date()) -> AppointmentLedger {
        guard let ref = notes[from]?.ref, notes[to] == nil else { return self }
        var result = self
        result.notes[to] = NoteLink(ref: ref, changedAt: now)
        return result
    }
}

/// The appointments a bowl shows: those of the series filed into it (by hand, from an appointment's Bowl menu), one row
/// per series, never each occurrence: its next occurrence that is not over, else its last one. Upcoming ones first
/// (soonest first), then past ones (latest first). Appointments never show in the Inbox: they are no entries; what is
/// linked to an appointment of a bowl goes into that bowl (`AppointmentLinks.setBowl`, `link`).
enum BowlAppointments {
    static func rows(_ appointments: [CalendarAppointment], bowl: String, bowls: [String: AppointmentLedger.BowlLink], now: Date = Date()) -> [CalendarAppointment] {
        var bySeries: [String: [CalendarAppointment]] = [:]
        for appointment in appointments where bowls[appointment.seriesID]?.bowl == bowl {
            bySeries[appointment.seriesID, default: []].append(appointment)
        }
        let picked = bySeries.values.compactMap { occurrences -> CalendarAppointment? in
            let sorted = occurrences.sorted { $0.start < $1.start }
            return sorted.first { $0.end > now } ?? sorted.last
        }
        let upcoming = picked.filter { $0.end > now }.sorted { ($0.start, $0.title) < ($1.start, $1.title) }
        let past = picked.filter { $0.end <= now }.sorted { ($0.start, $0.title) > ($1.start, $1.title) }
        return upcoming + past
    }

    /// How many appointments each bowl shows (each series once, as `rows`), by the bowl's key, in one pass.
    static func counts(_ appointments: [CalendarAppointment], bowls: [String: AppointmentLedger.BowlLink]) -> [String: Int] {
        var series: [String: Set<String>] = [:]
        for appointment in appointments {
            if let bowl = bowls[appointment.seriesID]?.bowl { series[bowl, default: []].insert(appointment.seriesID) }
        }
        return series.mapValues(\.count)
    }

    /// "1 appointment", "3 appointments"; nil for none.
    static func phrase(_ count: Int) -> String? {
        count == 0 ? nil : String(localized: "\(count) appointments")
    }
}

/// A bowl's list with its appointments as rows among the entries (owner revision 8): each appointment of the bowl
/// (`BowlAppointments.rows`, one per series) stands where the date of its occurrence shown puts it among the entries
/// (pinned entries first, then newest first: an upcoming appointment comes before every entry, a past one among those
/// changed around its day). Under it, moved in a little as in Today (`AppointmentLinks.underAppointment`), the
/// entries of this bowl linked to any occurrence of its series; those are not listed again at their own place. An
/// entry linked to an appointment that is not one of the bowl's rows (filed elsewhere, or outside the calendar
/// window) stands at its own place; entries linked to it in other bowls or the Inbox are not shown here.
enum BowlListing {
    enum Row: Identifiable {
        case note(Note)
        /// The appointment and the entries under it, in their order.
        case appointment(CalendarAppointment, linked: [Note])

        var id: String {
            switch self {
            case .note(let note): "note-" + note.id.uuidString
            case .appointment(let appointment, _): "appointment-" + appointment.seriesID
            }
        }
    }

    /// `entries`: the bowl's entries in its order (`Projects.ordered`); `appointments`: the bowl's appointments;
    /// `seriesOf`: the series an entry is linked to (`AppointmentLinks.appointment(for:)`).
    static func rows(_ entries: [Note], appointments: [CalendarAppointment], seriesOf: (Note) -> String?) -> [Row] {
        guard !appointments.isEmpty else { return entries.map { .note($0) } }
        let series = Set(appointments.map(\.seriesID))
        var linked: [String: [Note]] = [:]
        var rest: [Note] = []
        for note in entries {
            if let id = seriesOf(note), series.contains(id) { linked[id, default: []].append(note) } else { rest.append(note) }
        }
        let pinned = rest.prefix { $0.isPinned }
        var others = rest.dropFirst(pinned.count)
        var rows = pinned.map { Row.note($0) }
        for appointment in appointments.sorted(by: { ($0.start, $0.title) > ($1.start, $1.title) }) {
            while let next = others.first, next.updatedAt >= appointment.start {
                rows.append(.note(next))
                others = others.dropFirst()
            }
            rows.append(.appointment(appointment, linked: AppointmentLinks.underAppointment(linked[appointment.seriesID] ?? [])))
        }
        rows += others.map { .note($0) }
        return rows
    }
}

/// Entries linked to calendar appointments (a meeting recorded for one is linked by itself), and appointments
/// filed into bowls: what is linked to an appointment of a bowl goes into that bowl while it is in the inbox.
@MainActor
@Observable
final class AppointmentLinks {
    static let shared: AppointmentLinks = {
        #if DEBUG
        // UI tests on the store in memory (`-emptyStore YES`): the links (and the appointments' bowls) are kept apart
        // and emptied at each launch like the store, so those of a seed (`-seedAppointmentKinds`) do not outlive it
        // and land on the next run's entries of the same identity. Debug builds only; the real ledger is not touched.
        if UserDefaults.standard.bool(forKey: "emptyStore"), let defaults = UserDefaults(suiteName: testSuite) {
            defaults.removePersistentDomain(forName: testSuite)
            return AppointmentLinks(defaults: defaults, cloud: nil)
        }
        #endif
        return AppointmentLinks()
    }()
    #if DEBUG
    static let testSuite = "de.letzgo.porridge.emptyStore.appointmentLinks"
    #endif
    static let storageKey = "appointmentLinks"

    private(set) var ledger = AppointmentLedger()

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let cloud: (any KeyValueSync)?
    @ObservationIgnored private var observer: NSObjectProtocol?

    init(defaults: UserDefaults = .standard, cloud: (any KeyValueSync)? = CloudKeyValue.store) {
        self.defaults = defaults
        self.cloud = cloud
        ledger = Self.decode(defaults.data(forKey: Self.storageKey)) ?? AppointmentLedger()
        if let cloud {
            observer = cloud.observeExternalChanges { [weak self] in
                MainActor.assumeIsolated { self?.followCloud() }
            }
            cloud.synchronize()
            followCloud()
        }
    }

    // MARK: Entries

    /// The appointment the entry is linked to.
    func appointment(for noteID: UUID) -> AppointmentRef? {
        ledger.notes[noteID.uuidString]?.ref
    }

    /// The entries linked to the appointment, among these notes (deleted ones left out), newest first.
    func notes(for appointment: CalendarAppointment, among notes: [Note]) -> [Note] {
        let ids = Set(ledger.notes.compactMap { id, link in link.ref?.matches(appointment) == true ? id : nil })
        return Self.underAppointment(notes.filter { ids.contains($0.id.uuidString) && !$0.isDeleted })
    }

    /// `notes(for:among:)` for many appointments: the links and the notes are gone through once, not once for each
    /// appointment (Today's plan asks for every appointment of the day at each drawing).
    func linker(among notes: [Note]) -> (CalendarAppointment) -> [Note] {
        var byID: [String: [Note]] = [:]
        for note in notes where !note.isDeleted { byID[note.id.uuidString, default: []].append(note) }
        let links = ledger.notes.compactMap { id, link -> (AppointmentRef, [Note])? in
            guard let ref = link.ref, let linked = byID[id] else { return nil }
            return (ref, linked)
        }
        return { appointment in
            Self.underAppointment(links.filter { $0.0.matches(appointment) }.flatMap(\.1))
        }
    }

    /// The order of the entries under an appointment, in Today and in its bowl (`BowlListing`): newest first.
    nonisolated static func underAppointment(_ linked: [Note]) -> [Note] {
        linked.sorted { $0.createdAt > $1.createdAt }
    }

    /// The bowl's list with its appointments among the entries (`BowlListing`): `entries` in the bowl's order,
    /// `appointments` the bowl's (`appointments(inBowl:among:)`).
    func bowlRows(_ entries: [Note], appointments: [CalendarAppointment]) -> [BowlListing.Row] {
        BowlListing.rows(entries, appointments: appointments) { [ledger] note in ledger.notes[note.id.uuidString]?.ref?.seriesID }
    }

    /// The other entries linked to the same appointment as this one, newest first.
    func others(linkedWith note: Note, among notes: [Note]) -> [Note] {
        guard let ref = appointment(for: note.id) else { return [] }
        let ids = Set(ledger.notes.compactMap { id, link in link.ref?.key == ref.key ? id : nil })
        return notes.filter { $0.id != note.id && ids.contains($0.id.uuidString) && !$0.isDeleted }
            .sorted { $0.createdAt > $1.createdAt }
    }

    /// Links the entry to the appointment (nil: unlinks it). An entry in the inbox goes into the appointment's bowl.
    func link(_ note: Note, to appointment: CalendarAppointment?, in context: ModelContext?, now: Date = Date()) {
        let ref = appointment.map(AppointmentRef.init)
        guard ledger.notes[note.id.uuidString]?.ref != ref else { return }
        ledger.notes[note.id.uuidString] = .init(ref: ref, changedAt: now)
        save()
        if let appointment, let context { fileIntoBowl([note], of: appointment, in: context) }
    }

    /// A new entry for the appointment, not stored yet (the caller opens it as its draft): linked to it and in its
    /// bowl, else in `fallbackBowl` (the bowl open; nil: the Inbox). "New Note" is named after the appointment; "New
    /// To-do" (owner, 2026-12-01: "In Details von Terminen auch \"add todo\"") is an open to-do without a title yet,
    /// due on the appointment's day, without a reminder. A bowl shared with me to view only (or whose right is not
    /// known yet, `isReadOnly`) takes nothing in: then the fallback, else the Inbox.
    func newEntry(for appointment: CalendarAppointment, todo: Bool, fallbackBowl: String?, calendar: Calendar = .current,
                  isReadOnly custom: ((String) -> Bool)? = nil) -> Note {
        let isReadOnly = custom ?? { BowlSharing.shared.isReadOnly(UUID(uuidString: $0)) }
        let note = Note()
        note.source = .note
        if todo {
            note.todoState = .open
            note.todoDueDay = Todos.dueKey(appointment.start, calendar: calendar)
        } else {
            note.title = appointment.title
        }
        if let bowl = [bowl(for: appointment), fallbackBowl].compactMap({ $0 }).first(where: { !isReadOnly($0) }) {
            note.projectIDs = [bowl]
        }
        link(note, to: appointment, in: nil)
        return note
    }

    /// Links a meeting recorded for the appointment, unless it was linked (or unlinked by hand) before.
    func linkMeeting(_ note: Note, to appointment: CalendarAppointment, in context: ModelContext?) {
        guard ledger.notes[note.id.uuidString] == nil else { return }
        link(note, to: appointment, in: context)
    }

    /// Links the meetings recorded for an appointment on this device (`MeetingLinks.stored`) and the recent ones
    /// that match one by title and time, while they are not linked yet (nor unlinked by hand).
    func linkRecentMeetings(_ notes: [Note], in context: ModelContext, now: Date = Date()) {
        let recorded = MeetingLinks.stored()
        let since = now.addingTimeInterval(-14 * 86400)
        let granted = CalendarAccess.status == .granted
        for note in notes where note.isRecording && !note.isDeleted && ledger.notes[note.id.uuidString] == nil {
            if let appointment = recorded[note.id.uuidString] {
                linkMeeting(note, to: appointment, in: context)
            } else if granted, note.createdAt > since, let appointment = MeetingLinks.appointment(for: note) {
                linkMeeting(note, to: appointment, in: context)
            }
        }
    }

    // MARK: Bowls

    /// The bowl (`Projects.key`) the appointment's series is filed into.
    func bowl(for appointment: CalendarAppointment) -> String? {
        ledger.bowls[appointment.seriesID]?.bowl
    }

    /// How many appointments each bowl shows (`BowlAppointments.counts`), by the bowl's key: for the lists of bowls,
    /// which so ask the calendar once (`TodayCalendar.windowAppointments`, kept until the calendar changes) and count
    /// again only when the calendar or a filing changed.
    func appointmentCounts() -> [String: Int] {
        let calendar = TodayCalendar.shared
        guard CalendarAccess.canRead else { return [:] }
        let window = calendar.windowAppointments()
        let token = calendar.windowToken
        if let cached = countsCache, cached.token == token, cached.bowls == ledger.bowls { return cached.counts }
        let counts = BowlAppointments.counts(window, bowls: ledger.bowls)
        countsCache = (token, ledger.bowls, counts)
        return counts
    }

    @ObservationIgnored private var countsCache: (token: Int, bowls: [String: AppointmentLedger.BowlLink], counts: [String: Int])?

    /// The bowl's appointments among these (`BowlAppointments`).
    func appointments(inBowl bowl: String, among appointments: [CalendarAppointment], now: Date = Date()) -> [CalendarAppointment] {
        BowlAppointments.rows(appointments, bowl: bowl, bowls: ledger.bowls, now: now)
    }

    func bowl(forSeries seriesID: String) -> String? {
        ledger.bowls[seriesID]?.bowl
    }

    /// Files the appointment (every occurrence of its series) into a bowl, or out of it (nil); what is linked to it
    /// and waits in the inbox goes into the bowl.
    func setBowl(_ bowl: String?, for appointment: CalendarAppointment, notes: [Note], in context: ModelContext, now: Date = Date()) {
        guard ledger.bowls[appointment.seriesID]?.bowl != bowl else { return }
        ledger.bowls[appointment.seriesID] = .init(bowl: bowl, changedAt: now)
        save()
        let linked = notes.filter { note in ledger.notes[note.id.uuidString]?.ref?.seriesID == appointment.seriesID }
        fileIntoBowl(linked, of: appointment, in: context)
    }

    private func fileIntoBowl(_ notes: [Note], of appointment: CalendarAppointment, in context: ModelContext) {
        guard let bowl = bowl(for: appointment), !BowlSharing.shared.isReadOnly(UUID(uuidString: bowl)) else { return }
        let folders = (try? context.fetch(FetchDescriptor<NoteFolder>())) ?? []
        guard folders.contains(where: { Projects.key($0) == bowl && !$0.isArchived }) else { return }
        for note in notes where note.isInInbox && !BowlSharing.shared.isReadOnly(note) {
            Inbox.file(note, into: bowl, in: context)
        }
    }

    // MARK: Gone

    /// A bowl was deleted or left: what was filed into it is no longer (`AppointmentLedger.forgettingBowl`).
    func bowlWasDeleted(_ bowl: String, now: Date = Date()) {
        let changed = ledger.forgettingBowl(bowl, now: now)
        guard changed != ledger else { return }
        ledger = changed
        save()
    }

    /// Entries were deleted for good (copies of a shared bowl): their links go.
    func notesWereDeleted(_ ids: Set<String>, now: Date = Date()) {
        let changed = ledger.forgettingNotes(ids, now: now)
        guard changed != ledger else { return }
        ledger = changed
        save()
    }

    /// An entry of my own was made from a copy (`SharedBowlEnding.fork`): it keeps the copy's appointment.
    func copyLink(from: UUID, to: UUID, now: Date = Date()) {
        let changed = ledger.copyingLink(from: from.uuidString, to: to.uuidString, now: now)
        guard changed != ledger else { return }
        ledger = changed
        save()
    }

    /// Takes a changed ledger (`AppointmentEditing`: an appointment edited or deleted), kept and synced.
    func replaceLedger(_ changed: AppointmentLedger) {
        guard changed != ledger else { return }
        ledger = changed
        save()
    }

    // MARK: Storage

    private static func decode(_ data: Data?) -> AppointmentLedger? {
        data.flatMap { try? JSONDecoder().decode(AppointmentLedger.self, from: $0) }
    }

    private func save() {
        ledger = ledger.pruned()
        guard let data = try? JSONEncoder().encode(ledger) else { return }
        defaults.set(data, forKey: Self.storageKey)
        cloud?.set(data, forKey: Self.storageKey)
    }

    /// Takes on what other devices changed.
    private func followCloud() {
        let merged = AppointmentLedger.merged(ledger, Self.decode(cloud?.data(forKey: Self.storageKey)))
        guard merged != ledger else { return }
        ledger = merged
        save()
    }
}

/// Linking from the appointment's side (owner, 2026-12-02: "alle arten von bowl objekte auch terminen zuordnen können
/// genauso wie wir das mit notes und todos können"): "Link Entry" on its page offers the entries of every kind (a
/// note, a to-do, a meeting, a link, an image, a PDF or another file), the most recently changed first, found by their
/// title as typed (`FuzzyMatch`); the one chosen is linked by `AppointmentLinks.link` as from the entry's own Details.
/// What may not change is not offered: entries in Recently Deleted or deleted for good, and those in a bowl shared with
/// me to view only (their Details lock the appointment too). An entry linked to this appointment already is shown
/// ticked and cannot be chosen again; one linked to another appointment can, and moves here (its row says where it is).
enum AppointmentEntryChoice {
    enum State: Equatable {
        case available
        /// Linked to this appointment (this occurrence): ticked, not chosen again.
        case linkedHere
        /// Linked to another appointment: choosing it moves it here.
        case linkedElsewhere(AppointmentRef)
    }

    struct Candidate: Identifiable {
        let note: Note
        let state: State
        var id: UUID { note.id }
        var canChoose: Bool { state != .linkedHere }
    }

    /// How many rows the choice shows at most (the search finds the others).
    static let limit = 60

    /// The entries to offer for `query` (empty: the most recently changed), at most `limit`. `linkOf`: the appointment
    /// an entry is linked to; `isReadOnly`: in a bowl shared with me to view only. `preferring`: entries that come
    /// first among equals (the suggestions, `suggestions`): before the others of the same search rank.
    @MainActor
    static func candidates(for appointment: CalendarAppointment, query: String, among notes: [Note],
                           linkOf: (Note) -> AppointmentRef?, isReadOnly: (Note) -> Bool, preferring: Set<UUID> = [],
                           limit: Int = limit) -> [Candidate] {
        let living = notes.filter { !$0.isDeleted && !$0.isGoneForGood && !isReadOnly($0) }
            .sorted { a, b in
                let (pa, pb) = (preferring.contains(a.id), preferring.contains(b.id))
                return pa != pb ? pa : a.updatedAt > b.updatedAt
            }
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let ranked = query.isEmpty ? living : FuzzyMatch.rank(living, query: query) { $0.displayTitle }
        return ranked.prefix(limit).map { note in
            let state: State
            if let ref = linkOf(note) {
                state = ref.matches(appointment) ? .linkedHere : .linkedElsewhere(ref)
            } else {
                state = .available
            }
            return Candidate(note: note, state: state)
        }
    }

    /// What a row says under its title: "Linked" (to this appointment), the other appointment ("Standup · Today, 9:00"),
    /// or nothing.
    static func detail(_ state: State) -> String? {
        switch state {
        case .available: nil
        case .linkedHere: String(localized: "Linked")
        case .linkedElsewhere(let ref): "\(ref.title) · \(ref.when)"
        }
    }

    /// The entry may get an appointment, another one or none from a menu of its row (as its Details row allows): not in
    /// Recently Deleted, not deleted for good, stored, and not in a bowl shared with me to view only.
    static func canChangeAppointment(of note: Note, isReadOnly: Bool) -> Bool {
        !note.isDeleted && !note.isGoneForGood && note.modelContext != nil && !isReadOnly
    }

    /// The menu item that opens the appointments to choose from: "Link Appointment" while the entry has none, else
    /// "Change Appointment" (as Details' row and its menu, and Entry › Appointment › Link Appointment on the Mac, say);
    /// the appointment actions carry no "…" (owner, 2026-12-02).
    static func chooseTitle(isLinked: Bool) -> String {
        isLinked ? String(localized: "Change Appointment") : String(localized: "Link Appointment")
    }
}

/// "Suggested" over the list of "Link Entry" (owner, 2026-12-02: "Können wir bei 'link entry' Vorschläge machen, welche
/// Dateien passen könnten? Bisher zeigen wir die neusten Einträge."): the entries that fit the appointment, by a plain
/// count on the device (no model, nothing leaves it), worked out once when the sheet opens. Only an order of the
/// sheet: nothing is linked but what is tapped (`AppointmentLinks.linkChosen`).
///
/// Each entry earns points (`Weight`), and only one with at least `minimumScore` is suggested, at most `maximumCount`,
/// the best first and among equals the latest change first:
/// - the words of the appointment's title (3 letters and more, without the words every text has, `ignoredWords`; case
///   and accents aside, "ä" and "ae" alike) in the entry's title (strong) or in its text, page, document text or
///   summary (weaker); the words of its place the same, a little weaker. A word that a fifth of all entries have
///   says nothing and does not count.
/// - its people (`CalendarAppointment.attendees`, first or last name) in the entry's title or text, as a speaker of a
///   meeting or as the sender of a document;
/// - the entry is in the bowl the appointment's series is filed into;
/// - it is linked to another occurrence of the series (the notes of the last time);
/// - it was made or changed on the appointment's day or a few days around it: this only lifts, it is never enough.
/// An entry linked to another appointment (the last occurrence among them) is suggested only when its words or people
/// fit as well, since choosing it moves it here. Never suggested: what `candidates` does not offer (Recently Deleted,
/// a bowl to view only) and what is linked here already (it stands ticked in the list).
extension AppointmentEntryChoice {
    /// Why an entry is suggested, said under its title.
    enum Reason: Equatable {
        /// Linked to another occurrence of the series (the title of the series; earlier: the last time).
        case sameSeries(title: String, earlier: Bool)
        case titleMatches
        /// A person invited, or a word of the appointment found in the entry's text (as written in the appointment).
        case mentions(String)
        case inBowl(String)

        var text: String {
            switch self {
            case .sameSeries(let title, let earlier):
                earlier ? String(localized: "From last \(title)") : String(localized: "From \(title)")
            case .titleMatches: String(localized: "Title matches")
            case .mentions(let word): String(localized: "Mentions \(word)")
            case .inBowl(let name): String(localized: "In Bowl \(name)")
            }
        }
    }

    struct Suggestion: Identifiable {
        let candidate: Candidate
        let reason: Reason
        let score: Double
        var id: UUID { candidate.id }
        var note: Note { candidate.note }
    }

    /// The points of each signal.
    enum Weight {
        /// A word of the appointment's title in the entry's title: the first, each further one (up to `words`).
        static let titleWord = 3.0
        static let furtherTitleWord = 1.0
        /// A word of its place in the entry's title.
        static let placeWord = 2.0
        /// A word of the title or place only in the entry's text.
        static let textWord = 1.0
        /// At most from words.
        static let words = 6.0
        /// A person invited, named in the entry (each, up to `people`).
        static let person = 3.0
        static let people = 6.0
        static let sameBowl = 2.0
        static let sameSeries = 3.0
        /// Made or changed on the appointment's day, one day off, two or three days off.
        static let sameDay = 1.5
        static let nextDay = 1.0
        static let nearDay = 0.5
    }

    /// The least an entry needs: a word in its title, a person, or the bowl with the time or a word of its text.
    static let minimumScore = 3.0
    static let maximumCount = 6
    /// How much of an entry's text, page, document and summary is looked at (each), so a large library stays quick.
    static let textPrefix = 1500
    /// A word in more than this share of all entries (and in more than `commonMinimum`) is too common to count.
    static let commonShare = 0.2
    static let commonMinimum = 10

    /// Words that say nothing about what an appointment is about: those every text has (`ChatRetrieval.stopWords`,
    /// `SimilarEntries.ignoredWords`) and those of every appointment.
    nonisolated static let ignoredWords: Set<String> = {
        let own: Set<String> = [
            "meeting", "meetings", "call", "calls", "appointment", "event", "termin", "termine", "besprechung", "treffen",
            "weekly", "daily", "monthly", "wochentlich", "taglich", "jour", "fixe", "untitled", "online", "room", "raum",
            "teams", "zoom", "google", "meet", "webex", "with", "und", "the", "and",
        ]
        // The device's other languages: a title is too short to tell its own.
        let others: [UserLanguage: String] = [
            .french: "réunion, rendez-vous, rdv, appel, point", .spanish: "reunión, cita, llamada", .italian: "riunione, appuntamento, chiamata, incontro",
            .dutch: "vergadering, afspraak, overleg", .portuguese: "reunião, compromisso, chamada, consulta", .polish: "spotkanie, wizyta, rozmowa, termin",
        ]
        let device = ChatWords.all.filter { UserLanguage.device.contains($0.language) }
            .reduce(into: Set<String>()) { $0.formUnion($1.stopWords.union(UserLanguage.set(others[$1.language] ?? ""))) }
        // What an appointment without a title is called in the app's language (`CalendarAccess.appointment`).
        let untitled = words(String(localized: "Untitled")).map(String.init)
        return Set(ChatRetrieval.stopWords.union(SimilarEntries.ignoredWords).union(own).union(untitled).union(device).map(canonical))
    }()

    /// A text as words are compared: case, accents and width aside, "ß" as "ss" and "ae", "oe", "ue" as "a", "o", "u"
    /// (so "Müller", "Mueller" and "Muller" are one).
    nonisolated static func canonical(_ text: String) -> String {
        var folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        guard folded.contains(where: { $0 == "ß" || $0 == "e" }) else { return folded }
        folded = folded.replacingOccurrences(of: "ß", with: "ss")
        for (pair, letter) in [("ae", "a"), ("oe", "o"), ("ue", "u")] where folded.contains(pair) {
            folded = folded.replacingOccurrences(of: pair, with: letter)
        }
        return folded
    }

    /// The words of a text (`canonical`), letters and digits.
    nonisolated static func words(_ text: String) -> [Substring] {
        canonical(text).split { !$0.isLetter && !$0.isNumber }
    }

    /// The words of the appointment worth looking for, each as written (for the row: "Mentions Budget"): 3 letters
    /// and more, not only digits, not ignored.
    nonisolated static func keywords(_ text: String) -> [(word: String, shown: String)] {
        var seen = Set<String>()
        var result: [(String, String)] = []
        for raw in text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }) {
            for word in words(String(raw)) where word.count >= 3 && !word.allSatisfy(\.isNumber) {
                let key = String(word)
                guard !ignoredWords.contains(key), seen.insert(key).inserted else { continue }
                result.append((key, String(raw)))
            }
        }
        return result
    }

    /// The spellings a word of the appointment is looked for in (each without case and accents): as written, and with
    /// "ä", "ö", "ü", "ß" as "ae", "oe", "ue", "ss", or "ae", "oe", "ue" as "a", "o", "u" (which also finds "ä").
    nonisolated static func forms(_ word: String) -> [String] {
        let lower = word.lowercased()
        var result = [lower]
        let spelledOut = lower.replacingOccurrences(of: "ä", with: "ae").replacingOccurrences(of: "ö", with: "oe")
            .replacingOccurrences(of: "ü", with: "ue").replacingOccurrences(of: "ß", with: "ss")
        let short = lower.replacingOccurrences(of: "ae", with: "a").replacingOccurrences(of: "oe", with: "o")
            .replacingOccurrences(of: "ue", with: "u")
        for form in [spelledOut, short] where !result.contains(form) { result.append(form) }
        return result
    }

    /// One of the spellings stands in the text as a word of its own (not inside another word), case and accents aside.
    /// Searched in the text as it is (Foundation's search), not word by word: quick also over many entries.
    nonisolated static func contains(_ forms: [String], in text: NSString) -> Bool {
        let length = text.length
        guard length > 0 else { return false }
        func isWordCharacter(_ index: Int) -> Bool {
            guard index >= 0, index < length, let scalar = Unicode.Scalar(text.character(at: index)) else { return false }
            return CharacterSet.alphanumerics.contains(scalar)
        }
        for form in forms {
            var searched = NSRange(location: 0, length: length)
            while true {
                let found = text.range(of: form, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], range: searched)
                guard found.location != NSNotFound else { break }
                if !isWordCharacter(found.location - 1), !isWordCharacter(found.location + found.length) { return true }
                let next = found.location + 1
                searched = NSRange(location: next, length: length - next)
            }
        }
        return false
    }

    /// The entries to suggest for the appointment (see the type), best first. `seriesBowl`: the bowl its series is
    /// filed into, with its name; `calendar`: for its day.
    @MainActor
    static func suggestions(for appointment: CalendarAppointment, among notes: [Note], linkOf: (Note) -> AppointmentRef?,
                            isReadOnly: (Note) -> Bool, seriesBowl: (key: String, name: String)?,
                            calendar: Calendar = .current, limit: Int = maximumCount) -> [Suggestion] {
        let titleWords = keywords(appointment.title)
        let placeWords = keywords(appointment.location ?? "").filter { word in !titleWords.contains { $0.word == word.word } }
        // A person by each name of three letters and more ("Sam Fischer": "sam", "fischer"), said by the first one.
        let people: [(names: Set<String>, shown: String, parts: [(word: String, shown: String)])] = appointment.attendees.compactMap { name in
            let parts = keywords(name)
            guard let first = parts.first else { return nil }
            return (Set(parts.map(\.word)), first.shown, parts)
        }
        // Each word once, with the spellings to look for (`forms`).
        var needles: [(key: String, forms: [String])] = []
        for word in titleWords + placeWords + people.flatMap(\.parts) where !needles.contains(where: { $0.key == word.word }) {
            needles.append((word.word, forms(word.shown)))
        }

        struct Found {
            let note: Note
            let state: State
            var inTitle: Set<String> = []
            var inText: Set<String> = []
            var sameSeries = false
            var dayDistance: Int?
        }
        let day = calendar.startOfDay(for: appointment.start)
        func distance(_ date: Date) -> Int {
            abs(calendar.dateComponents([.day], from: day, to: calendar.startOfDay(for: date)).day ?? .max)
        }
        var found: [Found] = []
        var counts: [String: Int] = [:]
        for note in notes where !note.isDeleted && !note.isGoneForGood && !isReadOnly(note) {
            let ref = linkOf(note)
            if let ref, ref.matches(appointment, calendar: calendar) { continue }
            var entry = Found(note: note, state: ref.map { .linkedElsewhere($0) } ?? .available)
            entry.sameSeries = ref?.seriesID == appointment.seriesID
            if !needles.isEmpty {
                let title = note.displayTitle as NSString
                var texts = [note.text, note.summary ?? "", note.pageText ?? ""].filter { !$0.isEmpty }.map { String($0.prefix(textPrefix)) }
                if note.speakersData != nil { texts += note.speakers.map(\.name) }
                if note.attachmentsData != nil { texts += note.attachments.compactMap { $0.document?.correspondent } }
                let bodies = texts.map { $0 as NSString }
                for needle in needles {
                    if contains(needle.forms, in: title) {
                        entry.inTitle.insert(needle.key)
                    } else if bodies.contains(where: { contains(needle.forms, in: $0) }) {
                        entry.inText.insert(needle.key)
                    }
                }
                for word in entry.inTitle.union(entry.inText) { counts[word, default: 0] += 1 }
            }
            let near = min(distance(note.createdAt), distance(note.updatedAt))
            entry.dayDistance = near <= 3 ? near : nil
            found.append(entry)
        }
        // Words that a good part of the library has say nothing about this appointment.
        let common = Set(counts.filter { Double($0.value) > max(Double(commonMinimum), commonShare * Double(found.count)) }.keys)

        var result: [Suggestion] = []
        for entry in found {
            var reasons: [(Reason, Double)] = []
            var wordScore = 0.0
            let titleHits = titleWords.filter { !common.contains($0.word) && entry.inTitle.contains($0.word) }
            if !titleHits.isEmpty {
                let points = Weight.titleWord + Weight.furtherTitleWord * Double(titleHits.count - 1)
                wordScore += points
                reasons.append((.titleMatches, points))
            }
            let placeHits = placeWords.filter { !common.contains($0.word) && entry.inTitle.contains($0.word) }
            if let first = placeHits.first {
                wordScore += Weight.placeWord * Double(placeHits.count)
                reasons.append((.mentions(first.shown), Weight.placeWord * Double(placeHits.count)))
            }
            let textHits = (titleWords + placeWords).filter { !common.contains($0.word) && entry.inText.contains($0.word) }
            if let first = textHits.first {
                wordScore += Weight.textWord * Double(textHits.count)
                reasons.append((.mentions(first.shown), Weight.textWord * Double(textHits.count)))
            }
            wordScore = min(wordScore, Weight.words)
            let named = people.filter { !$0.names.isDisjoint(with: entry.inTitle.union(entry.inText)) }
            let peopleScore = min(Weight.person * Double(named.count), Weight.people)
            if let first = named.first { reasons.append((.mentions(first.shown), peopleScore)) }
            // Linked elsewhere (the last time among it): only with words or people, since choosing it moves it here.
            if case .linkedElsewhere = entry.state, wordScore + peopleScore == 0 { continue }
            var score = wordScore + peopleScore
            if entry.sameSeries, case .linkedElsewhere(let ref) = entry.state {
                score += Weight.sameSeries
                reasons.append((.sameSeries(title: ref.title, earlier: ref.start < appointment.start), Weight.sameSeries + 0.5))
            }
            if let bowl = seriesBowl, entry.note.projectIDs.contains(bowl.key) {
                score += Weight.sameBowl
                reasons.append((.inBowl(bowl.name), Weight.sameBowl))
            }
            if let near = entry.dayDistance {
                score += near == 0 ? Weight.sameDay : near == 1 ? Weight.nextDay : Weight.nearDay
            }
            // The reason that brought the most; among equals the first (the series, the title, a person, the bowl).
            var best: (Reason, Double)?
            for reason in reasons where reason.1 > (best?.1 ?? 0) { best = reason }
            guard score >= minimumScore, let reason = best?.0 else { continue }
            result.append(Suggestion(candidate: Candidate(note: entry.note, state: entry.state), reason: reason, score: score))
        }
        result.sort { $0.score != $1.score ? $0.score > $1.score : $0.note.updatedAt > $1.note.updatedAt }
        return Array(result.prefix(limit))
    }

    /// The rest of the list under the suggestions ("Recent"): the candidates without those suggested.
    static func recent(_ candidates: [Candidate], without suggestions: [Suggestion]) -> [Candidate] {
        let suggested = Set(suggestions.map(\.id))
        return candidates.filter { !suggested.contains($0.id) }
    }

    /// What a suggested row says under its title: the reason, and, unless the reason says it (the last time), where
    /// it is linked now.
    static func detail(_ suggestion: Suggestion) -> String {
        if case .sameSeries = suggestion.reason { return suggestion.reason.text }
        return [suggestion.reason.text, detail(suggestion.candidate.state)].compactMap { $0 }.joined(separator: " · ")
    }
}

extension AppointmentLinks {
    /// `AppointmentEntryChoice.candidates` with the links of this device and the bowls shared with me.
    /// While searching, the suggestions (`suggested`) come first among equally good matches.
    func candidates(for appointment: CalendarAppointment, query: String, among notes: [Note],
                    suggested: [AppointmentEntryChoice.Suggestion] = []) -> [AppointmentEntryChoice.Candidate] {
        let ledger = ledger
        let searching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return AppointmentEntryChoice.candidates(for: appointment, query: query, among: notes,
                                                 linkOf: { ledger.notes[$0.id.uuidString]?.ref },
                                                 isReadOnly: { BowlSharing.shared.isReadOnly($0) },
                                                 preferring: searching ? Set(suggested.map(\.id)) : [])
    }

    /// `AppointmentEntryChoice.suggestions` with the links of this device, the bowls shared with me and the bowl the
    /// appointment's series is filed into (its name from `context`). Once when "Link Entry" opens.
    func suggestions(for appointment: CalendarAppointment, among notes: [Note], in context: ModelContext?) -> [AppointmentEntryChoice.Suggestion] {
        let ledger = ledger
        var seriesBowl: (key: String, name: String)?
        if let key = bowl(for: appointment), let context,
           let folder = ((try? context.fetch(FetchDescriptor<NoteFolder>())) ?? []).first(where: { Projects.key($0) == key }) {
            seriesBowl = (key, folder.name)
        }
        return AppointmentEntryChoice.suggestions(for: appointment, among: notes,
                                                  linkOf: { ledger.notes[$0.id.uuidString]?.ref },
                                                  isReadOnly: { BowlSharing.shared.isReadOnly($0) }, seriesBowl: seriesBowl)
    }

    /// Links the entry chosen on the appointment's page ("Link Entry"), as its Details would; nothing for one that
    /// may not change (`AppointmentEntryChoice.canChangeAppointment`).
    func linkChosen(_ note: Note, to appointment: CalendarAppointment, in context: ModelContext?) {
        guard AppointmentEntryChoice.canChangeAppointment(of: note, isReadOnly: BowlSharing.shared.isReadOnly(note)) else { return }
        link(note, to: appointment, in: note.modelContext ?? context)
    }
}
