import SwiftData
import SwiftUI

// Settings › Calendars & To-dos (owner, 2026-12-01: "Aber in Settings festgelegen welche todo Liste in welche bowl geht,
// inkl inbox." and "Im gleichen Zuge bitte Kalender Einstellungen und todo in Settings kombinieren."): the accounts
// (Apple's Reminders and Calendar, its page with the lists, where each goes, and the calendars that show), the sync's
// status with Review of paused deletions, and the to-dos' own settings. What it shows and does is
// `CalendarsTodosSettingsModel`, shared with the Mac.

/// The cards of the area.
struct CalendarsTodosCards: View {
    @State private var model = CalendarsTodosSettingsModel()
    @State private var reviewing: PauseRow?
    @Environment(\.openListPage) private var openListPage

    var body: some View {
        SettingsCard(title: "Accounts") {
            SettingsLinkRow(title: "Reminders & Calendar", value: model.accountSummary) { openListPage(.calendarAccount) }
                .frame(minHeight: 44)
                .accessibilityIdentifier("SettingsRemindersAccount")
            SettingsFootnote("Choose which list goes into which bowl, and which calendars show.")
        }
        if !model.sync.syncedLists(account: CalendarsTodosSettingsModel.account).isEmpty {
            SettingsCard(title: "Sync") {
                if let line = model.statusLine {
                    SettingsFootnote(line, isError: model.remindersAccess == .denied)
                        .accessibilityIdentifier("TaskSyncStatus")
                }
                if let held = model.heldNote { SettingsFootnote(held) }
                ForEach(model.pauseRows, id: \.pause.listID) { row in
                    CardDivider()
                    SettingsActionRow(title: row.text) {
                        Button("Review") { reviewing = row }
                            .accessibilityIdentifier("TaskSyncReview")
                    }
                }
                CardDivider()
                SettingsActionRow(title: "Sync Now") {
                    Button("Sync") { Task { await model.syncNow() } }
                        .disabled(model.status?.isRunning == true)
                }
            }
        }
        TodoRemindersCard()
            .task { await model.reload() }
            .sheet(item: Binding(get: { reviewing.map(ReviewItem.init) }, set: { if $0 == nil { reviewing = nil } })) { item in
                TaskSyncReviewSheet(row: item.row) { delete in
                    if delete { model.deletePaused(item.row) } else { model.keepPaused(item.row) }
                    reviewing = nil
                }
            }
    }

    private struct ReviewItem: Identifiable {
        let row: PauseRow
        var id: String { row.pause.listID }
    }
}

/// Review of a paused list: what would be deleted on which side, then Keep or Delete.
struct TaskSyncReviewSheet: View {
    let row: PauseRow
    let answer: (_ delete: Bool) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    SettingsFootnote("Several items of “\(row.listTitle)” were deleted at once, so the sync stopped before deleting their counterparts. Keep brings them back; Delete deletes them on the other side too.")
                    if !row.toTrash.isEmpty {
                        SettingsCard(title: "Deleted in Reminders") {
                            SettingsFootnote("These to-dos would go to Recently Deleted.")
                            ForEach(Array(row.toTrash.enumerated()), id: \.offset) { _, item in
                                CardDivider()
                                Text(item.title.isEmpty ? String(localized: "Untitled") : item.title)
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            }
                        }
                    }
                    if !row.toDelete.isEmpty {
                        SettingsCard(title: "Deleted in Porridge") {
                            SettingsFootnote("These reminders would be deleted.")
                            ForEach(Array(row.toDelete.enumerated()), id: \.offset) { _, item in
                                CardDivider()
                                Text(item.title.isEmpty ? String(localized: "Untitled") : item.title)
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            }
                        }
                    }
                    VStack(spacing: 12) {
                        Button {
                            answer(false)
                            dismiss()
                        } label: {
                            Text("Keep All").frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.brandNavy)
                        .accessibilityIdentifier("TaskSyncKeep")
                        Button(role: .destructive) {
                            answer(true)
                            dismiss()
                        } label: {
                            Text("Delete").frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("TaskSyncDelete")
                    }
                }
                .padding(20)
                .frame(maxWidth: 700)
                .frame(maxWidth: .infinity)
            }
            .background(Color.appBackground)
            .navigationTitle("Review")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

/// The page of Apple's account: access, the lists with where each goes, the bowls' list for new to-dos, the
/// calendars that show.
struct CalendarAccountView: View {
    @State private var model = CalendarsTodosSettingsModel()
    @Environment(\.usesSystemBars) private var usesSystemBars
    @Query private var folders: [NoteFolder]

    private var bowls: [BowlChoice] { BowlChoice.available(folders) }

    var body: some View {
        ScrollView {
            VStack(spacing: 32) {
                remindersCard
                if model.remindersAccess == .granted { listsCard }
                calendarsCard
                #if DEBUG
                if model.sync.isFake { FakeRemindersCard() }
                #endif
            }
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 32)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .background(Color.appBackground)
        .brandNavigationTitle("Reminders & Calendar")
        .toolbar(usesSystemBars ? .automatic : .hidden, for: .navigationBar)
        .task { await model.reload() }
        .alert(
            model.pending?.title ?? "",
            isPresented: Binding(get: { model.pending != nil }, set: { if !$0 { model.cancelPending() } }),
            presenting: model.pending
        ) { pending in
            Button("Cancel", role: .cancel) { model.cancelPending() }
            Button("Sync") { Task { await model.confirm(pending) } }
        } message: { pending in
            Text(pending.message)
        }
    }

    // MARK: Reminders

    @ViewBuilder
    private var remindersCard: some View {
        SettingsCard(title: "Reminders") {
            switch model.remindersAccess {
            case .granted:
                SettingsFootnote("To-dos of a bowl stay in step with the list you choose for it, both ways. Lists left on Not Synced stay as they are.")
            case .notDetermined:
                SettingsActionRow(title: "Access to Reminders", subtitle: "Needed to sync to-dos with your lists") {
                    Button("Allow Access…") { Task { await model.allowReminders() } }
                        .accessibilityIdentifier("AllowRemindersAccess")
                }
            case .denied:
                SettingsFootnote("Porridge has no access to Reminders. Allow it in the Settings app to sync to-dos.", isError: true)
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .buttonStyle(PillButtonStyle())
            }
        }
    }

    @ViewBuilder
    private var listsCard: some View {
        SettingsCard(title: "To-do Lists") {
            if model.listRows.isEmpty {
                SettingsFootnote("No lists found in Reminders.")
            }
            ForEach(Array(model.listRows.enumerated()), id: \.element.list.id) { index, row in
                if index > 0 { CardDivider() }
                ListTargetRow(row: row, options: model.targetOptions(bowls: bowls, current: row.target)) { target in
                    Task { await model.choose(target, for: row.list, bowls: bowls) }
                }
            }
            ForEach(model.primaryRows(bowls: bowls), id: \.bowl) { row in
                CardDivider()
                LabeledMenuRow(
                    title: String(localized: "New To-dos in “\(row.bowlName)” Go To"),
                    selection: Binding(get: { row.selected }, set: { model.setPrimary($0, forBowl: row.bowl) }),
                    options: row.lists.map { (value: $0.id, title: $0.title) }
                )
            }
        }
    }

    // MARK: Calendars

    @ViewBuilder
    private var calendarsCard: some View {
        SettingsCard(title: "Calendars") {
            switch model.calendarAccess {
            case .granted:
                if model.calendars.isEmpty { SettingsFootnote("No calendars found.") }
                ForEach(Array(model.calendars.enumerated()), id: \.element.id) { index, calendar in
                    if index > 0 { CardDivider() }
                    SettingsToggle(calendar.title, subtitle: calendar.account.isEmpty ? nil : calendar.account, isOn: Binding(
                        get: { calendar.isVisible },
                        set: { model.setCalendar(calendar.id, visible: $0) }
                    ))
                    .frame(minHeight: 44)
                    .accessibilityLabel(Text("Show \(calendar.title)"))
                }
                SettingsFootnote("Appointments of calendars turned off are not shown in Today, bowls, widgets and meeting alerts.")
            case .notDetermined:
                SettingsActionRow(title: "Access to Calendars", subtitle: "Needed to show appointments in Today") {
                    Button("Allow Access…") { Task { await model.allowCalendars() } }
                }
            case .denied:
                SettingsFootnote("Porridge has no access to your calendars. Allow it in the Settings app.", isError: true)
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .buttonStyle(PillButtonStyle())
            }
        }
    }
}

/// A list and where it goes: its name (and account) over the menu at the largest text sizes, beside it otherwise.
private struct ListTargetRow: View {
    let row: TodoListRow
    let options: [(value: String, title: String)]
    let choose: (String) -> Void

    var body: some View {
        SettingsRowLayout(spacing: 8) {
            SettingsRowTitle(title: row.list.title, subtitle: row.list.sourceTitle)
        } trailing: {
            Menu {
                ForEach(options, id: \.value) { option in
                    Button {
                        choose(option.value)
                    } label: {
                        if option.value == row.target {
                            Label(option.title, systemImage: "checkmark")
                        } else {
                            Text(option.title)
                        }
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Text(options.first { $0.value == row.target }?.title ?? "")
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption.weight(.bold))
                }
                .foregroundStyle(Color.accentColor)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(Text(row.list.title))
            .accessibilityValue(Text(options.first { $0.value == row.target }?.title ?? ""))
            .accessibilityIdentifier("ListTarget-\(row.list.title)")
        }
    }
}

/// A menu row whose title may be long: the title over the menu when it would not fit beside it.
private struct LabeledMenuRow: View {
    let title: String
    @Binding var selection: String
    let options: [(value: String, title: String)]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            MenuRow(title: title, selection: $selection, options: options)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.body)
                MenuRow(title: "", selection: $selection, options: options)
            }
        }
        .frame(minHeight: 44)
    }
}

#if DEBUG
/// Test runs against Reminders in memory (`-taskSyncFake YES`): what the stand-in Reminders holds, and a way to delete a
/// whole list's reminders at once (a pause). Never in a real run.
private struct FakeRemindersCard: View {
    @State private var lines: [String] = []

    var body: some View {
        SettingsCard(title: "Test Reminders") {
            ForEach(lines, id: \.self) { line in
                Text(line).font(.footnote).accessibilityIdentifier("FakeReminder")
            }
            Button("Delete Work Reminders") {
                TaskSyncCoordinator.memoryBackend?.deleteAll(inList: "R-work")
                reload()
            }
            .buttonStyle(PillButtonStyle())
            .accessibilityIdentifier("FakeDeleteWork")
        }
        .onAppear(perform: reload)
    }

    private func reload() {
        lines = TaskSyncCoordinator.memoryBackend?.summary ?? []
    }
}
#endif

