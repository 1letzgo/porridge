import SwiftData
import SwiftUI

// Settings › Calendars & To-dos (owner, 2026-12-01: "Aber in Settings festgelegen welche todo Liste in welche bowl geht,
// inkl inbox." and "Im gleichen Zuge bitte Kalender Einstellungen und todo in Settings kombinieren."): the accounts
// (Apple's Reminders and Calendar, its page with the lists, where each goes, and the calendars that show), the sync's
// status with Review of paused deletions, and the to-dos' own settings. What it shows and does is
// `CalendarsTodosSettingsModel`, shared with the Mac.

/// The cards of the area.
struct CalendarsTodosCards: View {
    @State private var apple = CalendarsTodosSettingsModel()
    /// The CalDAV accounts' models, by account.
    @State private var others: [String: CalendarsTodosSettingsModel] = [:]
    @State private var reviewing: ReviewItem?
    @State private var adding = false
    @Environment(\.openListPage) private var openListPage
    private let sync = TaskSyncCoordinator.shared

    private var caldavModels: [CalendarsTodosSettingsModel] {
        sync.caldavAccounts.compactMap { others[$0.id] }
    }

    /// The accounts whose lists sync, for the Sync card.
    private var syncing: [CalendarsTodosSettingsModel] {
        ([apple] + caldavModels).filter { !$0.sync.syncedLists(account: $0.account).isEmpty }
    }

    var body: some View {
        SettingsCard(title: "Accounts") {
            SettingsLinkRow(title: "Reminders & Calendar", value: apple.accountSummary) { openListPage(.calendarAccount) }
                .frame(minHeight: 44)
                .accessibilityIdentifier("SettingsRemindersAccount")
            ForEach(caldavModels, id: \.account) { model in
                CardDivider()
                SettingsLinkRow(title: model.accountName, value: model.accountSummary) { openListPage(.taskAccount(model.account)) }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("SettingsAccount-\(model.accountName)")
            }
            CardDivider()
            SettingsLinkRow(title: "Add CalDAV Account…") { adding = true }
                .frame(minHeight: 44)
                .accessibilityIdentifier("AddCalDAVAccount")
            SettingsFootnote("Choose which list goes into which bowl, and which calendars show. CalDAV accounts are servers such as Nextcloud or Fastmail.")
        }
        if !syncing.isEmpty {
            SettingsCard(title: "Sync") {
                ForEach(syncing, id: \.account) { model in
                    if syncing.count > 1 {
                        Text(model.accountName).font(.subheadline.weight(.semibold))
                    }
                    if let line = model.statusLine {
                        SettingsFootnote(line, isError: model.status.map { if case .failed = $0.outcome { true } else { false } } ?? false)
                            .accessibilityIdentifier("TaskSyncStatus")
                    }
                    if let held = model.heldNote { SettingsFootnote(held) }
                    ForEach(model.pauseRows, id: \.pause.listID) { row in
                        CardDivider()
                        SettingsActionRow(title: row.text) {
                            Button("Review") { reviewing = ReviewItem(row: row, model: model) }
                                .accessibilityIdentifier("TaskSyncReview")
                        }
                    }
                    CardDivider()
                }
                SettingsActionRow(title: "Sync Now") {
                    Button("Sync") { Task { await apple.syncNow() } }
                        .disabled(sync.statuses.values.contains { $0.isRunning })
                }
            }
        }
        TodoRemindersCard()
            .task { await reload() }
            .onChange(of: sync.caldavAccounts.map(\.id)) { Task { await reload() } }
            .sheet(item: $reviewing) { item in
                TaskSyncReviewSheet(row: item.row) { delete in
                    if delete { item.model.deletePaused(item.row) } else { item.model.keepPaused(item.row) }
                    reviewing = nil
                }
            }
            .sheet(isPresented: $adding, onDismiss: { Task { await reload() } }) {
                AddCalDAVAccountSheet()
            }
    }

    private func reload() async {
        for account in sync.caldavAccounts where others[account.id] == nil {
            others[account.id] = CalendarsTodosSettingsModel(account: account.id)
        }
        await apple.reload()
        for model in caldavModels { await model.reload() }
    }

    private struct ReviewItem: Identifiable {
        let row: PauseRow
        let model: CalendarsTodosSettingsModel
        var id: String { model.account + "|" + row.pause.listID }
    }
}

/// "Add CalDAV Account…": the server (an address or a domain), the user name and an app password, "Check Connection",
/// then Add. The password goes only into the keychain.
struct AddCalDAVAccountSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var server = ""
    @State private var username = ""
    @State private var password = ""
    @State private var checking = false
    @State private var result: String?
    @State private var resultIsError = false
    /// The fields as they were when the connection was checked and worked.
    @State private var checked: [String]?
    private let sync = TaskSyncCoordinator.shared

    private var fields: [String] { [server, username, password] }
    private var canCheck: Bool { !server.trimmingCharacters(in: .whitespaces).isEmpty && !username.isEmpty && !password.isEmpty && !checking }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xxxl) {
                    SettingsCard(title: "Server") {
                        LabeledField(title: "Server", text: $server, placeholder: "cloud.example.com", identifier: "CalDAVServer")
                            .textContentType(.URL)
                            .keyboardType(.URL)
                        CardDivider()
                        LabeledField(title: "User Name", text: $username, placeholder: "Required", identifier: "CalDAVUser")
                            .textContentType(.username)
                        CardDivider()
                        LabeledField(title: "App Password", text: $password, placeholder: "Required", identifier: "CalDAVPassword", secure: true)
                        SettingsFootnote("Use an app password from your server’s security settings. It is kept only in the keychain. Only HTTPS addresses with a valid certificate work.")
                    }
                    SettingsCard(title: "Name") {
                        LabeledField(title: "Name", text: $name, placeholder: "Optional", identifier: "CalDAVName")
                    }
                    VStack(alignment: .leading, spacing: Space.s) {
                        Button {
                            // The keyboard goes, so the answer under the button is not hidden behind it (a 375 pt
                            // phone, found by the test run on c8e8742).
                            PasswordEntry.endTyping()
                            Task { await check() }
                        } label: {
                            if checking { ProgressView().controlSize(.small) } else { Text("Check Connection") }
                        }
                        .buttonStyle(PillButtonStyle())
                        .disabled(!canCheck)
                        .accessibilityIdentifier("CalDAVCheck")
                        if let result {
                            SettingsFootnote(result, isError: resultIsError)
                                .accessibilityIdentifier("CalDAVResult")
                                .id(Self.resultID)
                        }
                    }
                }
                .padding(Space.xl)
                .frame(maxWidth: 700)
                .frame(maxWidth: .infinity)
            }
            // The answer of Check Connection scrolled into view.
            .onChange(of: result) {
                guard result != nil else { return }
                withAnimation { proxy.scrollTo(Self.resultID, anchor: .bottom) }
            }
            }
            .background(Color.appBackground)
            .navigationTitle("CalDAV Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { close() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { Task { await add() } }
                        .fontWeight(.semibold)
                        .disabled(checked != fields || checking)
                        .accessibilityIdentifier("CalDAVAdd")
                }
            }
            .interactiveDismissDisabled(checking)
            #if DEBUG
            // UI tests against the server in memory cannot type into a secure field reliably: the password comes in
            // as a launch argument there (never outside a `-taskSyncFake` run).
            .onAppear {
                if sync.isFake, let given = UserDefaults.standard.string(forKey: "taskSyncFakeCalDAVPassword") { password = given }
            }
            #endif
        }
    }

    private static let resultID = "CalDAVResult"

    /// Closes the sheet with the password field emptied first (`PasswordEntry`).
    private func close() {
        _ = PasswordEntry.take($password)
        Task { @MainActor in
            // The emptied field reaches the text field before the sheet goes.
            try? await Task.sleep(for: .milliseconds(100))
            dismiss()
        }
    }

    private func check() async {
        checking = true
        defer { checking = false }
        switch await sync.checkCalDAV(server: server, username: username, password: password) {
        case .success:
            checked = fields
            result = String(localized: "Connected.")
            resultIsError = false
        case .failure(let error):
            checked = nil
            result = error.message
            resultIsError = true
        }
    }

    private func add() async {
        checking = true
        defer { checking = false }
        switch await sync.addCalDAVAccount(name: name, server: server, username: username, password: password) {
        case .success:
            close()
        case .failure(let error):
            checked = nil
            result = error.message
            resultIsError = true
        }
    }
}

/// A text field with its title over it at the largest text sizes and beside it otherwise.
private struct LabeledField: View {
    let title: String
    @Binding var text: String
    let placeholder: String
    let identifier: String
    var secure = false

    var body: some View {
        SettingsRowLayout {
            Text(title).font(.body)
        } trailing: {
            Group {
                if secure {
                    SecureField(placeholder, text: $text)
                } else {
                    TextField(placeholder, text: $text)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            .multilineTextAlignment(.trailing)
            .frame(minHeight: 44)
            .accessibilityLabel(Text(title))
            .accessibilityIdentifier(identifier)
        }
    }
}

/// An app password typed into a secure field (Add CalDAV Account…, Enter Password). A secure field that still holds
/// text when its sheet or row goes makes iOS offer "Save Password?" over Settings, even for a password the server
/// refused, and its prompt takes the next tap (test run on c8e8742). Porridge keeps the app password in its own
/// keychain item, and a password saved without a website would fill nothing later: the field is emptied first.
@MainActor
enum PasswordEntry {
    /// The field's text, the field emptied.
    static func take(_ field: Binding<String>) -> String {
        let typed = field.wrappedValue
        field.wrappedValue = ""
        return typed
    }

    /// Puts the keyboard away, so the answer under the button (Connected., the problem) is not behind it (a 375 pt
    /// phone).
    static func endTyping() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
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
                VStack(alignment: .leading, spacing: Space.xxxl) {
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
                    VStack(spacing: Space.m) {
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
                .padding(Space.xl)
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
    @State private var model: CalendarsTodosSettingsModel
    @Environment(\.usesSystemBars) private var usesSystemBars
    @Environment(\.dismiss) private var dismiss
    @Query private var folders: [NoteFolder]
    @State private var removing = false
    @State private var password = ""
    @State private var passwordProblem: String?
    @State private var connection: String?
    @State private var checking = false

    /// Apple's account (`SyncAccount.appleID`) or a CalDAV account's id.
    init(account: String = SyncAccount.appleID) {
        _model = State(initialValue: CalendarsTodosSettingsModel(account: account))
    }

    private var bowls: [BowlChoice] { BowlChoice.available(folders) }

    var body: some View {
        ScrollView {
            VStack(spacing: Space.xxxl) {
                if model.isApple {
                    remindersCard
                    if model.remindersAccess == .granted { listsCard }
                    calendarsCard
                } else {
                    caldavCard
                    if !model.needsPassword {
                        listsCard
                        if !model.calendars.isEmpty { calendarsCard }
                    }
                    removeCard
                }
                #if DEBUG
                if model.sync.isFake, model.isApple { FakeRemindersCard() }
                if model.sync.isFake, !model.isApple { FakeCalDAVCard() }
                #endif
            }
            .padding(.horizontal, Space.pageMargin)
            .padding(.top, Space.xs)
            .padding(.bottom, Space.xxxl)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .background(Color.appBackground)
        .brandNavigationTitle(model.accountName)
        .toolbar(usesSystemBars ? .automatic : .hidden, for: .navigationBar)
        .task { await model.reload() }
        .alert("Remove “\(model.accountName)”?", isPresented: $removing) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) {
                model.removeAccount()
                dismiss()
            }
        } message: {
            Text("Its lists stop syncing. The tasks on the server and the to-dos in Porridge both stay as they are.")
        }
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

    // MARK: CalDAV

    @ViewBuilder
    private var caldavCard: some View {
        SettingsCard(title: "Account") {
            if let line = model.serverLine { ValueRow(title: "Server", value: line) }
            if model.needsPassword {
                CardDivider()
                SettingsFootnote("This device has no password for \(model.accountName). Enter the app password to sync it here.")
                SecureField("App Password", text: $password)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("CalDAVEnterPassword")
                if let passwordProblem {
                    SettingsFootnote(passwordProblem, isError: true)
                        .accessibilityIdentifier("CalDAVPasswordProblem")
                }
                Button("Save Password") {
                    PasswordEntry.endTyping()
                    // Emptied while it is checked (the row goes once it works); given back when it did not.
                    let typed = PasswordEntry.take($password)
                    Task {
                        passwordProblem = await model.savePassword(typed)
                        if passwordProblem != nil { password = typed }
                    }
                }
                .buttonStyle(PillButtonStyle())
                .disabled(password.isEmpty)
            } else {
                CardDivider()
                SettingsActionRow(title: "Connection", subtitle: connection) {
                    Button {
                        Task {
                            checking = true
                            connection = await model.checkConnection()
                            checking = false
                        }
                    } label: {
                        if checking { ProgressView().controlSize(.small) } else { Text("Check") }
                    }
                    .accessibilityIdentifier("CalDAVCheckConnection")
                }
            }
        }
    }

    private var removeCard: some View {
        SettingsCard(title: "Remove") {
            Button(role: .destructive) { removing = true } label: {
                Label("Remove Account", systemImage: "trash")
                    .foregroundStyle(Color.brandDangerText)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .accessibilityIdentifier("CalDAVRemove")
            SettingsFootnote("Its lists stop syncing; the tasks on the server and the to-dos in Porridge both stay.")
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
                SettingsFootnote(model.isApple ? "No lists found in Reminders." : (model.statusLine ?? "No to-do lists found on the server."))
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
        SettingsRowLayout(spacing: Space.s) {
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
                HStack(spacing: Space.s) {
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
            VStack(alignment: .leading, spacing: Space.xs) {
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

#if DEBUG
/// Test runs with a CalDAV server in memory (`-taskSyncFakeCalDAV YES`): what its to-do calendars hold.
private struct FakeCalDAVCard: View {
    @State private var lines: [String] = []

    var body: some View {
        SettingsCard(title: "Test Server") {
            ForEach(lines, id: \.self) { line in
                Text(line).font(.footnote).accessibilityIdentifier("FakeCalDAVTask")
            }
        }
        .onAppear(perform: reload)
    }

    private func reload() {
        guard let server = TaskSyncCoordinator.memoryCalDAV else { return }
        lines = ["tasks", "work"].flatMap { collection in
            server.names(collection).compactMap { name -> String? in
                guard let data = server.data(collection, name), let calendar = ICalendar.parse(data), let todo = CalDAVTodo.todo(in: calendar) else { return nil }
                let fields = CalDAVTodo.fields(todo)
                var line = "\(fields.title)\(fields.isDone ? " [done]" : "") (\(collection))"
                switch fields.due {
                case .day(let day)?: line += " · due \(day)"
                case .dayTime(let day, let h, let m)?: line += String(format: " · due %@ %02d:%02d", day, h, m)
                case nil: break
                }
                if !fields.notes.isEmpty { line += " · " + fields.notes.replacingOccurrences(of: "\n", with: " / ") }
                return line
            }
        }.sorted()
    }
}
#endif

