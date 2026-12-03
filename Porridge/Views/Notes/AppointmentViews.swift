import SwiftData
import SwiftUI

/// An appointment of the day (or, in its bowl, the next occurrence of its series): time, title, its bowl and how
/// many entries are linked; a tap opens it (`AppointmentPage`), its menu files it into a bowl, records a meeting
/// for it, starts a note or a to-do for it or links an entry there already (Link Entry).
struct AppointmentRow: View {
    let appointment: CalendarAppointment
    let bowlName: String?
    let linked: Int
    let projects: [NoteFolder]
    var onBowl: (NoteFolder?) -> Void
    var onRecord: () -> Void
    var onNewNote: () -> Void
    var onNewTodo: () -> Void
    var onOpen: () -> Void = {}
    /// The day before the time ("Mon 24 Nov, 18:00–22:00"): in a bowl, where appointments of many days show.
    var showsDay = false
    /// Over (grey title); nil: by the clock now.
    var isOver: Bool?
    /// Running until then (Today's timeline): the line says "Now · until 13:30" instead of the time.
    var runningUntil: Date?
    /// Today's appointment running or next (`TodayPlan.recordKey`, the Mac's Record button): a mic in the row, left of
    /// the ⋯ button, records a meeting for it (owner, 2026-11-30). Not with the largest text sizes: the menu has it.
    var showsRecord = false
    /// The entries "Link Entry" in its menu offers (`AppointmentEntryPicker`, as on its page); nil: not offered.
    var linkCandidates: [Note]?
    /// The entries shown under it: "Prepare Briefing" is in its menu while one of them can be briefed from
    /// (`AppointmentBriefing`); it opens the appointment's page and starts there (`AppointmentBriefingRequest`).
    var linkedEntries: [Note] = []
    @State private var choosingEntry = false
    /// "Edit Appointment" (`AppointmentEditSheet`).
    @State private var editing = false
    @Environment(\.dynamicTypeSize) private var typeSize
    /// iPad: the appointment open in the entry column; its row wears the open row's mark (`OpenRowMark`).
    @Environment(\.highlightedAppointment) private var highlightedAppointment
    /// The bowl's folder and a few letters of its name ("📁 Jon…"), the least it is shown with.
    @ScaledMetric(relativeTo: .subheadline) private var minBowlWidth: CGFloat = 56
    /// The menu button's side at the row's trailing edge; an entry under the appointment has its to-do box in the
    /// middle of the same width (`LinkedEntryLayout`).
    static let menuSize: CGFloat = 44

    var body: some View {
        let isOver = self.isOver ?? (appointment.end < TodayClock.now)
        let recordButton = showsRecord && !typeSize.isAccessibilitySize
        let isOpen = highlightedAppointment == appointment.key
        // The icon stays by the first line of the title, one or two lines, as in the entries' rows and level with the
        // time of Today's timeline (owner, 2026-11-30: "Das Icon sollte top der Zeile sein nicht mittig"); only the
        // menu button stays in the middle of the row.
        HStack(alignment: .top, spacing: ThingsRowIcon.spacing) {
            ThingsRowIcon(systemImage: "calendar", tint: .brandNavy)
                .padding(.top, Space.xxs)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(appointment.title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(isOver ? .secondary : .primary)
                    .lineLimit(2)
                // The largest text sizes: the time stays whole on its line ("18:00–22:00", never broken at "–"), the
                // bowl and the links go under it instead of being squeezed beside it.
                Group {
                    if typeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: Space.xxs) {
                            timeText(fixed: false)
                            bowlLabel(.whole)
                            linksLabel
                        }
                    } else {
                        // The time is never cut; the bowl's name takes the room left and is cut at its end, but keeps a few
                        // letters; where that does not fit the links' count goes first, then the bowl (its symbol with it),
                        // never "📁 …" (2026-11-30, after a look at proposal A). The choices are the Mac's too
                        // (`AppointmentLine`).
                        ViewThatFits(in: .horizontal) {
                            ForEach(AppointmentLine.choices, id: \.self) { choice in
                                HStack(spacing: Space.s) {
                                    timeText(fixed: !choice.timeMayShrink)
                                    bowlLabel(choice.bowl)
                                    if choice.links { linksLabel }
                                }
                            }
                        }
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            // Room for the buttons: the gap before them, the row's spacing and 44 pt each (the mic's and the menu's).
            Spacer(minLength: Space.s + Space.m + Self.menuSize * (recordButton ? 2 : 1))
        }
        .frame(minHeight: 44, alignment: .top)
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .contextMenu { menuItems }
        .accessibilityAction(named: Text(String(localized: "action.open", defaultValue: "Open", comment: "Verb: open the entry, file, bowl or smart filter; not the state of a to-do")), onOpen)
        .accessibilityIdentifier("AppointmentRow")
        .accessibilityAddTraits(isOpen ? .isSelected : [])
        // The buttons lie over the row, outside its tap and long press, each an element of its own.
        .overlay(alignment: .trailing) {
            HStack(spacing: 0) {
                if recordButton {
                    // Its own 44 pt left of the ⋯ column, so the to-dos' boxes and the ⋯ buttons stay one column; a
                    // navy mic on the sky of the tab bar's round button, clear on the running appointment's wash in
                    // light and dark.
                    Button(action: onRecord) {
                        Image(systemName: "mic.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.brandSky.onFill)
                            .frame(width: 30, height: 30)
                            .background(TabBarAddButton.fill, in: Circle())
                            .frame(width: Self.menuSize, height: Self.menuSize)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Record Meeting")
                    .accessibilityIdentifier("AppointmentRecord")
                }
                Menu { menuItems } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                        .foregroundStyle(Color.brandNavy.readable)
                        .frame(width: Self.menuSize, height: Self.menuSize)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Appointment Actions")
            }
        }
        .cardListRow(highlighted: isOpen)
        .sheet(isPresented: $choosingEntry) {
            AppointmentEntryPicker(appointment: appointment, notes: linkCandidates ?? [])
        }
        .sheet(isPresented: $editing) {
            AppointmentEditSheet(mode: .edit(appointment))
        }
    }

    /// The time ("12:30–13:30", "Now · until 13:30") with the repeat symbol; `fixed`: never cut or made smaller (the
    /// last choice where nothing else is left: made smaller rather than cut).
    private func timeText(fixed: Bool) -> some View {
        HStack(spacing: Space.s) {
            Text(time)
                .lineLimit(1)
                .minimumScaleFactor(fixed ? 1 : 0.6)
            if appointment.isRecurring {
                Image(systemName: "repeat")
                    .imageScale(.small)
                    .accessibilityLabel("Repeats")
            }
        }
        .fixedSize(horizontal: fixed, vertical: false)
        .layoutPriority(1)
    }

    /// The bowl's name with its folder; `.shortened`: it takes the room left and is cut at its end, needing room for
    /// a few letters at least (`minBowlWidth`); `.none`: not shown.
    @ViewBuilder
    private func bowlLabel(_ form: AppointmentLine.Bowl) -> some View {
        if let bowlName, form != .none {
            let shortened = form == .shortened
            let label = Label(bowlName, systemImage: "folder.fill")
                .labelStyle(.tight)
                .foregroundStyle(Color.brandProject)
                .lineLimit(1)
            if shortened {
                label.frame(minWidth: minBowlWidth, idealWidth: minBowlWidth, maxWidth: .infinity, alignment: .leading)
            } else {
                label
            }
        }
    }

    @ViewBuilder
    private var linksLabel: some View {
        if linked > 0 {
            Label("\(linked)", systemImage: "link")
                .labelStyle(.tight)
                .fixedSize()
                .accessibilityLabel(String(localized: "\(linked) linked entries"))
        }
    }

    private var time: String {
        if let runningUntil { return AppointmentTime.runningUntil(runningUntil) }
        return AppointmentPage.time(appointment, showsDay: showsDay)
    }

    @ViewBuilder
    private var menuItems: some View {
        if TodayPlan.offersRecording(appointment, now: TodayClock.now) {
            Button { onRecord() } label: { Label("Record Meeting", systemImage: "mic") }
        }
        Button { onNewNote() } label: { Label("New Note", systemImage: "square.and.pencil") }
        Button { onNewTodo() } label: { Label("New To-do", systemImage: "checklist") }
        if linkCandidates != nil {
            Button { choosingEntry = true } label: { Label("Link Entry", systemImage: "link.badge.plus") }
        }
        if AppointmentBriefing.isOffered(linked: linkedEntries) {
            // On its page, in its section "Briefing", as there.
            Button {
                AppointmentBriefingRequest.ask(for: appointment)
                onOpen()
            } label: {
                Label(AppointmentBriefing.actionTitle(updating: false), systemImage: AppointmentBriefing.symbol)
            }
        }
        // Only where Porridge may change it (`AppointmentEditing.canEdit`: a writable calendar, not an invitation).
        if AppointmentEditing.canEdit(appointment) {
            Button { editing = true } label: { Label("Edit Appointment", systemImage: "pencil") }
        }
        AppointmentBowlMenu(projects: projects, current: bowlName, onChoose: onBowl)
    }
}

/// An appointment opened from Today or from its bowl (changed only through Edit Appointment's form), built like an entry's
/// page (owner, 2026-12-01: "Today appointments auch als View öffnen nicht als popup genauso wie zb todos", then "Sie
/// appointment view passt nicht zu den anderen, nehme todo als vergleich"): the same bar (`EntryChrome`: back pill,
/// the navy calendar square and "Appointment" as a to-do's says "To-do"; Share and ⋯ More as pills), then on the page itself, without cards, the title where an entry has its title and in its font,
/// the meta line under it as an entry's (`EntryMetaLine`'s form: when, repeats, place and calendar in grey, the bowl as
/// a coloured value that opens the bowl menu; a place on a line of its own), "Linked Entries" in the rows of Details'
/// "Same Appointment" (`RelatedEntryRows`), "Briefing" while something is linked (`AppointmentBriefingSection`: Prepare
/// Briefing in place, as a note's Summarize), then "Actions": Record Meeting, New Note, New To-do and Link Entry (an entry
/// of any kind there already, `AppointmentEntryPicker`) one under the other in rows of the same form
/// (`AppointmentActionRows`), and Edit Appointment where Porridge may change it (`AppointmentEditSheet`). Record Meeting
/// (today's and those to come: `TodayPlan.offersRecording`), New Note, New To-do, Link Entry, Edit Appointment and Bowl
/// are in ⋯ More too, with Delete Appointment at its end. On a
/// phone pushed onto the stack, on an iPad of regular width in the entry column under the system's bar. What it opens
/// (a linked entry, a new note or to-do, the recorder) comes on top of it; back returns to it.
struct AppointmentPage: View {
    /// The appointment as it was opened (a snapshot: the route keeps it).
    let opened: CalendarAppointment
    let notes: [Note]
    let projects: [NoteFolder]
    var onRecord: (CalendarAppointment) -> Void
    var onNewNote: (CalendarAppointment) -> Void
    var onNewTodo: (CalendarAppointment) -> Void
    /// The back pill of the app's own bar (phone, an iPad window of compact width); nil in the iPad's entry column.
    var onBack: (() -> Void)?
    /// The appointment was deleted here: the page closes.
    var onDeleted: (() -> Void)?
    /// Where a briefing note ("Save as Note") goes when the appointment has no bowl (the bowl open; nil: the Inbox).
    var briefingBowl: String?
    @Environment(\.modelContext) private var context
    @Environment(\.usesSystemBars) private var usesSystemBars
    /// "Link Entry": the entries of every kind to link to it (`AppointmentEntryPicker`).
    @State private var choosingEntry = false
    /// "Edit Appointment" (`AppointmentEditSheet`), and Delete Appointment's question from ⋯ More.
    @State private var editing = false
    @State private var confirmingDelete = false
    /// "Prepare Briefing" / "Update Briefing", written in the section "Briefing"; it ends with the page.
    @State private var briefingRun = AppointmentBriefingRun()
    /// The question before a briefing goes into the notes invited people may see.
    @State private var askingShared = false
    /// The briefing in the appointment's notes (`BriefingBlock`), read from the calendar as the page opens and after
    /// a save or an edit.
    @State private var savedBriefing: String?
    /// Deleted in the form: the page closes once the form is gone.
    @State private var closesAfterSheet = false
    /// The appointment as saved in the form (`AppointmentEditing.save`), until another one is opened here.
    @State private var edited: CalendarAppointment?

    init(appointment: CalendarAppointment, notes: [Note], projects: [NoteFolder], onRecord: @escaping (CalendarAppointment) -> Void,
         onNewNote: @escaping (CalendarAppointment) -> Void, onNewTodo: @escaping (CalendarAppointment) -> Void,
         onBack: (() -> Void)? = nil, onDeleted: (() -> Void)? = nil, briefingBowl: String? = nil) {
        opened = appointment
        self.briefingBowl = briefingBowl
        self.notes = notes
        self.projects = projects
        self.onRecord = onRecord
        self.onNewNote = onNewNote
        self.onNewTodo = onNewTodo
        self.onBack = onBack
        self.onDeleted = onDeleted
    }

    /// The appointment shown: as saved here, else as opened.
    private var appointment: CalendarAppointment { edited ?? opened }

    /// Porridge may change it (a writable calendar, not an invitation, not a CalDAV account's).
    private var canEdit: Bool { AppointmentEditing.canEdit(appointment) }

    /// "18:00–22:00", "All Day"; with the day "Mon 24 Nov, 18:00–22:00" ("Today, …").
    static func time(_ appointment: CalendarAppointment, showsDay: Bool) -> String {
        let hours = "\(appointment.start.formatted(date: .omitted, time: .shortened))–\(appointment.end.formatted(date: .omitted, time: .shortened))"
        guard showsDay else { return appointment.isAllDay ? String(localized: "All Day") : hours }
        let day = AppointmentRef.when(start: appointment.start, isAllDay: true)
        return appointment.isAllDay ? day : "\(day), \(hours)"
    }

    /// The grey facts of the meta line, in its order: when, repeats, place, calendar.
    static func facts(_ appointment: CalendarAppointment) -> [String] {
        var facts = [time(appointment, showsDay: true)]
        if appointment.isRecurring { facts.append(String(localized: "Repeats")) }
        if let location = appointment.location, !location.isEmpty { facts.append(location) }
        if !appointment.calendarName.isEmpty { facts.append(appointment.calendarName) }
        return facts
    }

    /// What Share hands over: the title, when and where.
    static func shareText(_ appointment: CalendarAppointment) -> String {
        ([appointment.title] + facts(appointment)).joined(separator: "\n")
    }

    private var bowl: NoteFolder? {
        let key = AppointmentLinks.shared.bowl(for: appointment)
        return projects.first { Projects.key($0) == key }
    }

    private var offersRecording: Bool { TodayPlan.offersRecording(appointment, now: TodayClock.now) }

    var body: some View {
        let linked = AppointmentLinks.shared.notes(for: appointment, among: notes)
        let isOver = appointment.end < TodayClock.now
        ScrollView {
            VStack(alignment: .leading, spacing: Space.m) {
                // The head as an entry's: the title in its font and color, the meta line under it.
                VStack(alignment: .leading, spacing: Space.s) {
                    Text(appointment.title)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(isOver ? Color.secondary : Color.brandNavy)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                    metaLine
                        .padding(.top, Space.xxs)
                }

                VStack(alignment: .leading, spacing: 0) {
                    ListHeader(title: String(localized: "Linked Entries"), count: linked.isEmpty ? nil : linked.count, tint: .brandNavy)
                    if linked.isEmpty {
                        Text("Nothing linked yet")
                            .font(.rowDetail)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, Space.s)
                    } else {
                        RelatedEntryRows(notes: linked)
                    }
                }

                let briefingNote = AppointmentBriefing.existing(among: linked)
                if AppointmentBriefing.isOffered(linked: linked) || savedBriefing != nil || briefingNote != nil || briefingRun.phase != .idle {
                    AppointmentBriefingSection(
                        appointment: appointment, run: briefingRun,
                        sourceCount: AppointmentBriefing.sourceNotes(linked).count,
                        savedText: savedBriefing, note: briefingNote,
                        canPrepare: AppointmentBriefing.isOffered(linked: linked),
                        onPrepare: requestBriefing, onSaveAsNote: saveBriefingAsNote
                    )
                }

                // The actions in a section of their own, one under the other, each a row as those under "Linked
                // Entries" (owner, 2026-12-02: the loose row of links under the entries was not like the app).
                VStack(alignment: .leading, spacing: 0) {
                    ListHeader(title: String(localized: "Actions"), tint: .brandNavy)
                    AppointmentActionRows(actions: pageActions)
                }
            }
            .padding(.horizontal, Space.pageMargin)
            .padding(.vertical, Space.l)
            // A readable measure, as an entry's page.
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color.appBackground)
        .inlineNavigationTitle()
        .modifier(EntryChrome(
            usesSystemBars: usesSystemBars, title: String(localized: "Appointment"), systemImage: "calendar",
            tint: .brandNavy, onBack: onBack
        ) { actions })
        .accessibilityIdentifier("AppointmentPage")
        .sheet(isPresented: $choosingEntry) { AppointmentEntryPicker(appointment: appointment, notes: notes) }
        .sheet(isPresented: $editing, onDismiss: {
            if closesAfterSheet {
                closesAfterSheet = false
                onDeleted?()
            }
        }) {
            AppointmentEditSheet(mode: .edit(appointment), onSaved: { edited = $0; readBriefing() }, onDeleted: { closesAfterSheet = true })
        }
        .modifier(AppointmentDeleteConfirmation(appointment: appointment, isPresented: $confirmingDelete) { onDeleted?() })
        .alert(AppointmentBriefing.askTitle, isPresented: $askingShared) {
            Button(AppointmentBriefing.saveTitle) { startBriefing() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(AppointmentBriefing.sharedNotesHint(appointment) ?? "")
        }
        .alert("Briefing Failed", isPresented: .shown(briefingRun.failure != nil, dismiss: { briefingRun.dismissFailure() })) {
            Button("OK") { briefingRun.dismissFailure() }
        } message: {
            Text(briefingRun.failure ?? "")
        }
        // Saved into its notes: the appointment as it is now, the block read back.
        .onChange(of: briefingRun.result) {
            guard briefingRun.result?.isSaved == true else { return }
            if let saved = briefingRun.saved { edited = saved }
            readBriefing()
        }
        .task(id: appointment) {
            readBriefing()
            if AppointmentBriefingRequest.take(appointment) { requestBriefing() }
        }
        // Prepare Briefing from the row's menu while this page is open already (the iPad's entry column).
        .onReceive(NotificationCenter.default.publisher(for: AppointmentBriefingRequest.notification)) { _ in
            if AppointmentBriefingRequest.take(appointment) { requestBriefing() }
        }
        // Another appointment opened in the same place (the iPad's entry column): what was saved here is let go.
        .onChange(of: opened) {
            edited = nil
            briefingRun.reset()
        }
    }

    /// The meta line in `EntryMetaLine`'s form: the facts in grey, then the bowl as a coloured value (or "Bowl" in the
    /// sky of "Details" while it has none), which opens the bowl menu.
    /// With a place, the place has a line of its own between the time and the calendar with the bowl (a place of
    /// several lines, an address, broke the line in its middle: owner, 2026-12-02).
    private var metaLine: some View {
        let parts = Self.metaParts(appointment)
        return VStack(alignment: .leading, spacing: Space.xs) {
            if let location = parts.location {
                factsLine(parts.when, bowl: false)
                Text(location)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                factsLine(parts.rest, bowl: true)
            } else {
                factsLine(parts.when + parts.rest, bowl: true)
            }
        }
        .font(.footnote)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The meta line's facts split for the page: when (and Repeats), the place, the calendar.
    static func metaParts(_ appointment: CalendarAppointment) -> (when: [String], location: String?, rest: [String]) {
        var when = [time(appointment, showsDay: true)]
        if appointment.isRecurring { when.append(String(localized: "Repeats")) }
        let location = appointment.location.flatMap { $0.isEmpty ? nil : $0 }
        let rest = appointment.calendarName.isEmpty ? [] : [appointment.calendarName]
        return (when, location, rest)
    }

    /// Facts in grey with " ·" between them, then (`bowl`) the bowl as a coloured value that opens the bowl menu.
    private func factsLine(_ facts: [String], bowl showsBowl: Bool) -> some View {
        WrapLayout(spacing: Space.s, lineSpacing: Space.xs) {
            ForEach(Array(facts.enumerated()), id: \.offset) { index, fact in
                // One line where it fits; a fact wider than the page (the day and hours at the largest text
                // sizes) wraps instead of being cut.
                Text(index < facts.count - 1 ? fact + " ·" : fact)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if showsBowl { bowlMenu }
        }
    }

    private var bowlMenu: some View {
            Menu {
                AppointmentBowlItems(projects: projects, current: bowl?.name, onChoose: setBowl)
            } label: {
                if let bowl {
                    EntryMetaValueLabel(text: bowl.name, symbol: "folder.fill", color: EntryMetaLine.color(.bowl))
                } else {
                    EntryMetaValueLabel(text: String(localized: "Bowl"), symbol: "folder", color: .brandSkyText)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(bowl.map { String(localized: "Bowl: \($0.name)") } ?? String(localized: "Bowl: None"))
            .accessibilityIdentifier("AppointmentBowl")
    }

    /// Record Meeting (today's and those to come), New Note, New To-do, Link Entry (an entry there already, of whatever
    /// kind, linked as from its own Details): as in ⋯ More.
    private var pageActions: [AppointmentActionRows.Action] {
        var actions: [AppointmentActionRows.Action] = []
        if offersRecording {
            actions.append(.init(title: "Record Meeting", systemImage: "mic", identifier: "AppointmentRecordMeeting") { onRecord(appointment) })
        }
        actions.append(.init(title: "New Note", systemImage: "square.and.pencil", identifier: "AppointmentNewNote") { onNewNote(appointment) })
        actions.append(.init(title: "New To-do", systemImage: "checklist", identifier: "AppointmentNewTodo") { onNewTodo(appointment) })
        actions.append(.init(title: "Link Entry", systemImage: "link.badge.plus", identifier: "AppointmentLinkEntry") { choosingEntry = true })
        if canEdit {
            actions.append(.init(title: "Edit Appointment", systemImage: "pencil", identifier: "AppointmentEdit") { editing = true })
        }
        return actions
    }

    private func readBriefing() {
        savedBriefing = AppointmentBriefing.saved(in: appointment)
    }

    /// "Prepare Briefing", "Update Briefing" while one is shown; nil while nothing linked can be briefed from.
    private var briefingTitle: String? {
        let linked = AppointmentLinks.shared.notes(for: appointment, among: notes)
        guard AppointmentBriefing.isOffered(linked: linked) else { return nil }
        let shown = savedBriefing != nil || briefingRun.result != nil || AppointmentBriefing.existing(among: linked) != nil
        return AppointmentBriefing.actionTitle(updating: shown)
    }

    /// The section's button, ⋯ More, the row's menu: asks first where invited people may see the notes it goes into
    /// (`AppointmentBriefing.asksBeforeSaving`), else starts at once.
    private func requestBriefing() {
        guard !briefingRun.isWriting else { return }
        let editability = AppointmentEditing.editor.editability(of: appointment)
        if AppointmentBriefing.asksBeforeSaving(appointment, editability: editability) {
            askingShared = true
        } else {
            startBriefing()
        }
    }

    private func startBriefing() {
        briefingRun.start(appointment, linked: AppointmentLinks.shared.notes(for: appointment, among: notes))
    }

    /// "Save as Note", where the appointment cannot be changed: the note linked to it, its text shown in the section.
    private func saveBriefingAsNote(_ text: String) {
        // The links as they are now (an entry linked meanwhile, a briefing note made on another device).
        let current = (try? context.fetch(FetchDescriptor<Note>())) ?? notes
        AppointmentBriefing.store(text, for: appointment, linked: AppointmentLinks.shared.notes(for: appointment, among: current),
                                  fallbackBowl: briefingBowl, in: context)
        briefingRun.reset()
    }

    private func setBowl(_ folder: NoteFolder?) {
        AppointmentLinks.shared.setBowl(folder.map(Projects.key), for: appointment, notes: notes, in: context)
    }

    /// The bar's pills, where an entry has ✦ AI, Share and ⋯ More: Share and ⋯ More (two, so "Appointment" keeps its
    /// room in the bar beside them, as "To-do" beside three).
    @ViewBuilder
    private var actions: some View {
        ShareLink(item: Self.shareText(appointment)) { Label("Share", systemImage: "square.and.arrow.up") }
            .brandToolbarButton()
            .accessibilityLabel("Share")
            .accessibilityIdentifier("entry.share")
            .help("Share")
        Menu {
            if offersRecording {
                Button { onRecord(appointment) } label: { Label("Record Meeting", systemImage: "mic") }
            }
            Button { onNewNote(appointment) } label: { Label("New Note", systemImage: "square.and.pencil") }
            Button { onNewTodo(appointment) } label: { Label("New To-do", systemImage: "checklist") }
            Button { choosingEntry = true } label: { Label("Link Entry", systemImage: "link.badge.plus") }
            if let title = briefingTitle {
                Button { requestBriefing() } label: { Label(title, systemImage: AppointmentBriefing.symbol) }
                    .disabled(briefingRun.isWriting)
            }
            if canEdit {
                Button { editing = true } label: { Label("Edit Appointment", systemImage: "pencil") }
            }
            Divider()
            AppointmentBowlMenu(projects: projects, current: bowl?.name, onChoose: setBowl)
            if canEdit {
                Divider()
                Button(role: .destructive) { confirmingDelete = true } label: { Label("Delete Appointment", systemImage: "trash") }
            }
        } label: {
            BrandMenuLabel(title: "More", systemImage: "ellipsis")
        }
        .accessibilityLabel("More")
        .accessibilityIdentifier("entry.more")
        .help("More")
    }
}

/// "Bowl" as a submenu: the active bowls (the current one ticked) and None.
struct AppointmentBowlMenu: View {
    let projects: [NoteFolder]
    let current: String?
    var onChoose: (NoteFolder?) -> Void

    var body: some View {
        Menu {
            AppointmentBowlItems(projects: projects, current: current, onChoose: onChoose)
        } label: {
            Label("Bowl", systemImage: "folder")
        }
    }
}

/// The bowl menu's items: None, then the active bowls I may change (the current one ticked).
struct AppointmentBowlItems: View {
    let projects: [NoteFolder]
    let current: String?
    var onChoose: (NoteFolder?) -> Void

    var body: some View {
        Button { onChoose(nil) } label: {
            if current == nil { Label(EntryDetails.noneBowl, systemImage: "checkmark") } else { Text(EntryDetails.noneBowl) }
        }
        ForEach(projects.filter { !$0.isArchived && !BowlSharing.shared.isReadOnly($0.id) }) { project in
            Button { onChoose(project) } label: {
                if project.name == current { Label(project.name, systemImage: "checkmark") } else { Text(project.name) }
            }
        }
    }
}

// MARK: - An entry's appointment

/// Choosing the appointment for an entry: a day (the entry's own at first) and its appointments.
struct AppointmentPicker: View {
    let note: Note

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var day: Date
    @State private var appointments: [CalendarAppointment] = []
    @State private var status = CalendarAccess.status

    init(note: Note) {
        self.note = note
        _day = State(initialValue: AppointmentLinks.shared.appointment(for: note.id)?.start ?? note.createdAt)
    }

    var body: some View {
        let current = AppointmentLinks.shared.appointment(for: note.id)
        NavigationStack {
            List {
                Section {
                    DatePicker("Day", selection: $day, displayedComponents: .date)
                }
                Section {
                    switch status {
                    case .granted:
                        if appointments.isEmpty {
                            Text("No appointments on this day").foregroundStyle(.secondary)
                        }
                        ForEach(appointments) { appointment in
                            Button {
                                AppointmentLinks.shared.link(note, to: appointment, in: note.modelContext ?? context)
                                dismiss()
                            } label: {
                                HStack(spacing: Space.m) {
                                    VStack(alignment: .leading, spacing: Space.xxs) {
                                        Text(appointment.title).foregroundStyle(.primary)
                                        Text(appointment.isAllDay ? String(localized: "All Day") : appointment.start.formatted(date: .omitted, time: .shortened))
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if current?.matches(appointment) == true {
                                        Image(systemName: "checkmark").foregroundStyle(Color.brandNavy.readable)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    case .notDetermined:
                        Button("Show Appointments") {
                            Task {
                                _ = await CalendarAccess.requestAccess()
                                load()
                            }
                        }
                    case .denied:
                        Text("Porridge may not read your calendars. Allow it in the Settings app under Privacy, Calendars.")
                            .foregroundStyle(.secondary)
                    }
                }
                if current != nil {
                    Section {
                        Button("Remove Appointment", role: .destructive) {
                            AppointmentLinks.shared.link(note, to: nil, in: context)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("Appointment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .onChange(of: day) { load() }
            .onAppear { load() }
        }
        .presentationDetents([.medium, .large])
    }

    private func load() {
        status = CalendarAccess.status
        appointments = CalendarAccess.appointments(on: day).filter { !$0.isDeclined }
    }
}

// MARK: - Linking an entry from the appointment

/// "Link Entry" on an appointment's page: the entries of every kind to link to it (`AppointmentEntryChoice`), the most
/// recently changed first, searched by title; each row as in "Linked Entries" (`RelatedEntryRows`: the kind's symbol,
/// the title, the day) with where it is linked already. A tap links it (`AppointmentLinks.linkChosen`, as Details
/// would: from the Inbox into the appointment's bowl) and closes the sheet; one linked here already is ticked and
/// cannot be chosen again. Without a search, the entries that fit the appointment stand first under "Suggested", each
/// with its reason ("Title matches", "Mentions Sam"), the others under "Recent" (`AppointmentEntryChoice.suggestions`);
/// with none to suggest the list is one as before.
struct AppointmentEntryPicker: View {
    let appointment: CalendarAppointment
    let notes: [Note]

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var symbolWidth: CGFloat = 20
    @State private var query = ""
    /// "Suggested" (`AppointmentEntryChoice.suggestions`): worked out once when the sheet opens, not at each letter.
    @State private var suggestions: [AppointmentEntryChoice.Suggestion]?

    var body: some View {
        let suggested = suggestions ?? []
        let candidates = AppointmentLinks.shared.candidates(for: appointment, query: query, among: notes, suggested: suggested)
        // Sections only without a search and with suggestions; else one list as before.
        let sectioned = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !suggested.isEmpty
        NavigationStack {
            List {
                if candidates.isEmpty && !sectioned {
                    Text(query.isEmpty ? "No entries yet" : "No entries found").foregroundStyle(.secondary)
                }
                if sectioned {
                    let recent = AppointmentEntryChoice.recent(candidates, without: suggested)
                    CardSection {
                        ForEach(suggested) { suggestion in
                            button(suggestion.candidate, reason: AppointmentEntryChoice.detail(suggestion))
                                .accessibilityIdentifier("AppointmentLinkSuggestion")
                        }
                    } header: {
                        ListHeader(title: String(localized: "Suggested"), count: suggested.count, tint: .brandNavy, isFirst: true)
                    }
                    if !recent.isEmpty {
                        CardSection {
                            ForEach(recent) { candidate in
                                button(candidate, reason: nil).accessibilityIdentifier("AppointmentLinkCandidate")
                            }
                        } header: {
                            ListHeader(title: String(localized: "Recent"), tint: .brandNavy)
                        }
                    }
                } else {
                    ForEach(candidates) { candidate in
                        button(candidate, reason: nil).accessibilityIdentifier("AppointmentLinkCandidate")
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search Entries"))
            .navigationTitle("Link Entry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            if suggestions == nil {
                suggestions = AppointmentLinks.shared.suggestions(for: appointment, among: notes, in: context)
            }
        }
    }

    /// `reason`: what a suggested row says under its title in place of where it is linked (`AppointmentEntryChoice.detail`).
    private func button(_ candidate: AppointmentEntryChoice.Candidate, reason: String?) -> some View {
        Button {
            AppointmentLinks.shared.linkChosen(candidate.note, to: appointment, in: context)
            dismiss()
        } label: {
            row(candidate, reason: reason).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!candidate.canChoose)
        .accessibilityLabel(label(candidate, reason: reason))
        .accessibilityAddTraits(candidate.state == .linkedHere ? .isSelected : [])
    }

    private func row(_ candidate: AppointmentEntryChoice.Candidate, reason: String?) -> some View {
        let note = candidate.note
        return HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            Image(systemName: note.kindSymbol)
                .foregroundStyle(.secondary)
                .frame(width: symbolWidth)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(note.displayTitle)
                    .foregroundStyle(.primary)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    .multilineTextAlignment(.leading)
                let day = note.createdAt.formatted(.dateTime.day().month(.abbreviated))
                Text([day, reason ?? AppointmentEntryChoice.detail(candidate.state)].compactMap { $0 }.joined(separator: "\u{00A0}· "))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if candidate.state == .linkedHere {
                Image(systemName: "checkmark").foregroundStyle(Color.brandNavy.readable)
            }
        }
        .padding(.vertical, Space.xxs)
    }

    private func label(_ candidate: AppointmentEntryChoice.Candidate, reason: String?) -> String {
        let note = candidate.note
        let base = "\(EntryMeta.kindWord(for: note)), \(note.displayTitle)"
        return [base, reason ?? AppointmentEntryChoice.detail(candidate.state)].compactMap { $0 }.joined(separator: ", ")
    }
}

// MARK: - Related entries

/// Entries under an entry ("Similar", the same appointment): symbol, title and day, each opening the entry. At the
/// accessibility text sizes the title wraps and the day stands under it, the symbol in a column that grows with the
/// text, so nothing is cut and the symbol stays on the page's margin.
struct RelatedEntryRows: View {
    let notes: [Note]

    @Environment(\.openNote) private var openNote
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The symbol's column: 20 pt at the default size, growing with the text so a large symbol is not centered
    /// over the page's margin.
    @ScaledMetric(relativeTo: .body) private var symbolWidth: CGFloat = 20

    var body: some View {
        VStack(spacing: 0) {
            ForEach(notes.stillStored) { other in
                Button { openNote(other.id) } label: {
                    row(other)
                        .padding(.vertical, Space.s)
                        .frame(minHeight: Space.minTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(EntryMeta.openLabel(for: other))
                if other.id != notes.last?.id { Divider() }
            }
        }
    }

    @ViewBuilder
    private func row(_ other: Note) -> some View {
        if typeSize.isAccessibilitySize {
            HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                symbol(other)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    title(other)
                    day(other)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                chevron
            }
        } else {
            HStack(spacing: Space.m) {
                symbol(other)
                title(other).lineLimit(1)
                Spacer(minLength: Space.s)
                day(other)
                chevron
            }
        }
    }

    private func symbol(_ other: Note) -> some View {
        Image(systemName: other.kindSymbol)
            .foregroundStyle(.secondary)
            .frame(width: symbolWidth)
    }

    private func title(_ other: Note) -> some View {
        Text(other.displayTitle)
            .foregroundStyle(.primary)
            .multilineTextAlignment(.leading)
    }

    /// Never cut: the title gives way ("2. D…" beside a long title before, 2026-12-02).
    private func day(_ other: Note) -> some View {
        Text(other.createdAt.formatted(.dateTime.day().month(.abbreviated)))
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: false)
            .layoutPriority(1)
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.caption.weight(.bold))
            .foregroundStyle(.tertiary)
    }
}

/// The actions of an appointment's page, one under the other in the form of the rows under "Linked Entries"
/// (`RelatedEntryRows`: the symbol in the same column, the title in body, a hairline between them, at least 44 pt
/// high), each in the form of Today's "Show Appointments" and a to-do's "Add Subtask": semibold in the readable navy.
struct AppointmentActionRows: View {
    struct Action: Identifiable {
        let title: LocalizedStringKey
        let systemImage: String
        let identifier: String
        let perform: () -> Void
        var id: String { identifier }
    }

    let actions: [Action]

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var symbolWidth: CGFloat = 20

    var body: some View {
        VStack(spacing: 0) {
            ForEach(actions) { action in
                Button(action: action.perform) {
                    HStack(alignment: typeSize.isAccessibilitySize ? .firstTextBaseline : .center, spacing: Space.m) {
                        Image(systemName: action.systemImage)
                            .frame(width: symbolWidth)
                        Text(action.title)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.brandNavy.readable)
                    .padding(.vertical, Space.s)
                    .frame(minHeight: Space.minTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(action.identifier)
                if action.id != actions.last?.id { Divider() }
            }
        }
    }
}
