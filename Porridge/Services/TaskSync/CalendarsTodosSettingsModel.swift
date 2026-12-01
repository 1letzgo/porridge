import Foundation
import Observation

// What Settings › Calendars & To-dos shows and does, the same on iPhone, iPad and Mac (the views only draw it): the
// account of Apple's Reminders and Calendar with its access, which list goes into which bowl (with the preview before
// a list's first run), the bowl's list for new to-dos, which calendars show, and the sync's status with its pauses.

/// A bowl a list can go into: active, not shared.
struct BowlChoice: Hashable, Sendable {
    var key: String
    var name: String

    /// The bowls a list can go into: not archived and not shared, by name as the Finder sorts.
    @MainActor
    static func available(_ folders: [NoteFolder], isShared: ((UUID) -> Bool)? = nil) -> [BowlChoice] {
        let isShared = isShared ?? { BowlSharing.shared.isShared($0) }
        return folders.filter { !$0.isArchived && !isShared($0.id) }
            .map { BowlChoice(key: Projects.key($0), name: $0.name) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// A calendar as Settings lists it.
struct CalendarRow: Hashable, Sendable {
    var id: String
    var title: String
    var account: String
    var isVisible: Bool
}

/// A list of an account with where it goes.
struct TodoListRow: Hashable, Sendable {
    var list: RemoteList
    /// `CalendarsTodosSettingsModel.notSynced`, `TaskSyncBowl.inbox` or a bowl's key.
    var target: String
}

/// A bowl several lists go into: which one gets its new to-dos.
struct PrimaryListRow: Hashable, Sendable {
    var bowl: String
    var bowlName: String
    var lists: [(id: String, title: String)]
    var selected: String

    static func == (a: Self, b: Self) -> Bool {
        a.bowl == b.bowl && a.bowlName == b.bowlName && a.selected == b.selected && a.lists.map(\.id) == b.lists.map(\.id)
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(bowl)
        hasher.combine(selected)
    }
}

/// A list whose deletions wait for Review.
struct PauseRow: Hashable, Sendable {
    var pause: ListPause
    var listTitle: String

    /// "Paused: 6 to-dos would be deleted in “Work”."
    var text: String {
        let count = pause.toTrash + pause.toDelete
        return count == 1
            ? String(localized: "Paused: 1 to-do would be deleted in “\(listTitle)”.")
            : String(localized: "Paused: \(count) to-dos would be deleted in “\(listTitle)”.")
    }

    /// The to-dos that would go into Recently Deleted (their reminders were deleted).
    var toTrash: [PausedItem] { pause.items.filter { $0.side == .todo } }
    /// The reminders that would be deleted (their to-dos were deleted in Porridge or moved out).
    var toDelete: [PausedItem] { pause.items.filter { $0.side == .task } }
}

/// A list chosen for the first time: what it would bring, waiting for "Sync".
struct PendingListChoice: Hashable, Sendable {
    var list: RemoteList
    var target: String
    var targetName: String
    var preview: ListPreview

    /// "Sync “Work” with “Projects”?"
    var title: String { String(localized: "Sync “\(list.title)” with “\(targetName)”?") }

    /// What happens, in one or two sentences.
    var message: String {
        var parts: [String] = []
        if preview.link > 0 {
            parts.append(preview.link == 1 ? String(localized: "1 to-do is linked to its reminder")
                         : String(localized: "\(preview.link) to-dos are linked to their reminders"))
        }
        if preview.importing > 0 {
            parts.append(preview.importing == 1 ? String(localized: "1 reminder comes in as a to-do")
                         : String(localized: "\(preview.importing) reminders come in as to-dos"))
        }
        if preview.export > 0 {
            parts.append(preview.export == 1 ? String(localized: "1 open to-do goes to the list")
                         : String(localized: "\(preview.export) open to-dos go to the list"))
        }
        let what = parts.isEmpty ? String(localized: "Nothing to bring over yet.") : parts.joined(separator: ", ") + "."
        return what + " " + String(localized: "From then on, changes go both ways.")
    }
}

@MainActor
@Observable
final class CalendarsTodosSettingsModel {
    static let notSynced = "none"
    static let account = SyncAccount.appleID

    let sync: TaskSyncCoordinator
    let visibility: CalendarVisibilityStore
    @ObservationIgnored var calendarSource: () -> [(id: String, title: String, account: String)]
    @ObservationIgnored var calendarStatus: () -> CalendarAccess.Status
    @ObservationIgnored var requestCalendarAccess: () async -> Void

    private(set) var lists: [RemoteList] = []
    private(set) var calendars: [CalendarRow] = []
    private(set) var calendarAccess: CalendarAccess.Status
    private(set) var remindersAccess: ReminderAccess
    /// A list chosen for the first time, waiting for its preview's answer.
    var pending: PendingListChoice?

    init(sync: TaskSyncCoordinator = .shared, visibility: CalendarVisibilityStore = .shared) {
        self.sync = sync
        self.visibility = visibility
        calendarSource = { CalendarAccess.eventCalendars() }
        calendarStatus = { CalendarAccess.status }
        requestCalendarAccess = { await TodayCalendar.shared.requestAccess() }
        #if DEBUG
        if sync.isFake {
            // Test runs: two calendars in memory instead of the real ones.
            calendarSource = { [(id: "cal-work", title: "Work", account: "Test"), (id: "cal-home", title: "Home", account: "Test")] }
            calendarStatus = { .granted }
            requestCalendarAccess = {}
        }
        #endif
        calendarAccess = .notDetermined
        remindersAccess = sync.remindersAccess
    }

    /// Reads the lists (only with access) and the calendars again.
    func reload() async {
        remindersAccess = sync.remindersAccess
        lists = await sync.lists(account: Self.account) ?? []
        calendarAccess = calendarStatus()
        reloadCalendars()
    }

    private func reloadCalendars() {
        calendars = calendarAccess == .granted
            ? calendarSource().map { CalendarRow(id: $0.id, title: $0.title, account: $0.account, isVisible: visibility.isVisible($0.id)) }
            : []
    }

    // MARK: Access

    /// "Allow Access…" for Reminders: the system's question, then the lists.
    func allowReminders() async {
        await sync.requestRemindersAccess()
        await reload()
    }

    /// "Allow Access…" for the calendars.
    func allowCalendars() async {
        await requestCalendarAccess()
        await reload()
    }

    /// The account row's value: "2 Lists", "Not Synced", "No Access".
    var accountSummary: String {
        if remindersAccess == .denied { return String(localized: "No Access") }
        let count = sync.syncedLists(account: Self.account).count
        switch count {
        case 0: return String(localized: "Not Synced")
        case 1: return String(localized: "1 List")
        default: return String(localized: "\(count) Lists")
        }
    }

    // MARK: Lists

    /// The lists with where each goes.
    var listRows: [TodoListRow] {
        lists.map { TodoListRow(list: $0, target: sync.settings.mapping.target(account: Self.account, list: $0.id) ?? Self.notSynced) }
    }

    /// The choices of a list's menu: Inbox, the bowls, Not Synced. A list going into a bowl no longer offered (now
    /// archived or shared) keeps it as a choice, so its menu still names it.
    func targetOptions(bowls: [BowlChoice], current: String? = nil) -> [(value: String, title: String)] {
        var options: [(value: String, title: String)] = [(TaskSyncBowl.inbox, String(localized: "Inbox"))]
        options += bowls.map { ($0.key, $0.name) }
        if let current, current != Self.notSynced, current != TaskSyncBowl.inbox, !bowls.contains(where: { $0.key == current }) {
            // Archived or shared since: still named, not offered to others.
            options.append((current, String(localized: "Unavailable Bowl")))
        }
        options.append((Self.notSynced, String(localized: "Not Synced")))
        return options
    }

    func targetName(_ target: String, bowls: [BowlChoice]) -> String {
        if target == TaskSyncBowl.inbox { return String(localized: "Inbox") }
        return bowls.first { $0.key == target }?.name ?? String(localized: "Bowl")
    }

    /// A list's menu was set. A list that was not synced gets its preview first (`pending`, the alert); one that was
    /// changes at once; Not Synced stops it.
    func choose(_ target: String, for list: RemoteList, bowls: [BowlChoice]) async {
        let current = sync.settings.mapping.target(account: Self.account, list: list.id)
        guard target != (current ?? Self.notSynced) else { return }
        if target == Self.notSynced {
            await sync.setList(account: Self.account, list: list.id, title: list.title, target: nil)
            return
        }
        if current != nil {
            await sync.setList(account: Self.account, list: list.id, title: list.title, target: target)
            return
        }
        let preview = await sync.preview(account: Self.account, list: list.id, target: target) ?? ListPreview(link: 0, importing: 0, export: 0)
        pending = PendingListChoice(list: list, target: target, targetName: targetName(target, bowls: bowls), preview: preview)
    }

    /// "Sync" in the preview: the list goes into its bowl from now on.
    func confirmPending() async {
        guard let pending else { return }
        await confirm(pending)
    }

    /// "Sync" for this choice (an alert may have cleared `pending` already while it closed).
    func confirm(_ choice: PendingListChoice) async {
        pending = nil
        await sync.setList(account: Self.account, list: choice.list.id, title: choice.list.title, target: choice.target)
        remindersAccess = sync.remindersAccess
    }

    func cancelPending() {
        pending = nil
    }

    // MARK: New to-dos

    /// Bowls (or the Inbox) several lists go into, with the one their new to-dos go to.
    func primaryRows(bowls: [BowlChoice]) -> [PrimaryListRow] {
        let mapping = sync.settings.mapping
        let titles = Dictionary(lists.map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
        var byBowl: [String: [ListMapping.Row]] = [:]
        for row in mapping.syncedLists(account: Self.account) {
            if let target = row.target { byBowl[target, default: []].append(row) }
        }
        return byBowl.filter { $0.value.count > 1 }
            .map { bowl, rows in
                PrimaryListRow(
                    bowl: bowl, bowlName: targetName(bowl, bowls: bowls),
                    lists: rows.map { (id: $0.listID, title: titles[$0.listID] ?? $0.listTitle) },
                    selected: mapping.primaryList(forBowl: bowl)?.listID ?? rows[0].listID
                )
            }
            .sorted { $0.bowlName.localizedStandardCompare($1.bowlName) == .orderedAscending }
    }

    func setPrimary(_ list: String, forBowl bowl: String) {
        guard let row = sync.settings.mapping.rows[ListMapping.key(Self.account, list)] else { return }
        sync.settings.setMapping(sync.settings.mapping.setting(account: Self.account, list: list, title: row.listTitle, target: bowl, primary: true))
    }

    // MARK: Calendars

    func setCalendar(_ id: String, visible: Bool) {
        visibility.setVisible(visible, calendarID: id)
        reloadCalendars()
    }

    // MARK: Status

    var status: TaskSyncStatus? { sync.statuses[Self.account] }

    /// The status line under the sync, or a word on why nothing syncs; nil before anything happened.
    var statusLine: String? {
        guard !sync.syncedLists(account: Self.account).isEmpty else { return nil }
        if remindersAccess == .denied { return String(localized: "Porridge has no access to Reminders, so nothing syncs.") }
        return status?.line()
    }

    /// Another device syncs Reminders now.
    var heldNote: String? {
        status?.heldBy.map { String(localized: "\($0) syncs your lists now; this device takes over when it does not for a while.") }
    }

    var pauseRows: [PauseRow] {
        let titles = Dictionary(lists.map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
        return (status?.pauses ?? []).map { pause in
            let stored = sync.settings.mapping.rows[ListMapping.key(Self.account, pause.listID)]?.listTitle
            return PauseRow(pause: pause, listTitle: titles[pause.listID] ?? stored ?? pause.listID)
        }
    }

    /// "Delete" in Review.
    func deletePaused(_ row: PauseRow) {
        sync.confirmPause(account: Self.account, list: row.pause.listID)
    }

    /// "Keep" in Review.
    func keepPaused(_ row: PauseRow) {
        sync.keepPaused(account: Self.account, list: row.pause.listID)
    }

    /// "Sync Now".
    func syncNow() async {
        await sync.runAll()
    }
}
