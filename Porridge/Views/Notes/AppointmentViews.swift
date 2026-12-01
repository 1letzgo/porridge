import SwiftData
import SwiftUI

/// An appointment of the day (or, in its bowl, the next occurrence of its series): time, title, its bowl and how
/// many entries are linked; a tap opens it (`AppointmentPage`), its menu files it into a bowl, records a meeting
/// for it or starts a note or a to-do for it.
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
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The bowl's folder and a few letters of its name ("📁 Jon…"), the least it is shown with.
    @ScaledMetric(relativeTo: .subheadline) private var minBowlWidth: CGFloat = 56
    /// The menu button's side at the row's trailing edge; an entry under the appointment has its to-do box in the
    /// middle of the same width (`LinkedEntryLayout`).
    static let menuSize: CGFloat = 44

    var body: some View {
        let isOver = self.isOver ?? (appointment.end < TodayClock.now)
        let recordButton = showsRecord && !typeSize.isAccessibilitySize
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
        .accessibilityAction(named: Text("Open"), onOpen)
        .accessibilityIdentifier("AppointmentRow")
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
        .cardListRow()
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
                .accessibilityLabel(linked == 1 ? String(localized: "1 linked entry") : String(localized: "\(linked) linked entries"))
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
        AppointmentBowlMenu(projects: projects, current: bowlName, onChoose: onBowl)
    }
}

/// An appointment opened from Today or from its bowl, read only (the calendar is never changed): title, when, where,
/// the calendar, its bowl (to change), the entries linked to it, and Record Meeting (today's and those to come:
/// `TodayPlan.offersRecording`), New Note and New To-do. A page like an entry's (owner, 2026-12-01: "Today
/// appointments auch als View öffnen nicht als popup genauso wie zb todos"): on a phone pushed onto the stack with the
/// app's own bar and its back pill, on an iPad of regular width in the entry column under the system's bar
/// (`EntryChrome`). What it opens (a linked entry, a new note or to-do, the recorder) comes on top of it; back
/// returns to it.
struct AppointmentPage: View {
    let appointment: CalendarAppointment
    let notes: [Note]
    let projects: [NoteFolder]
    var onRecord: (CalendarAppointment) -> Void
    var onNewNote: (CalendarAppointment) -> Void
    var onNewTodo: (CalendarAppointment) -> Void
    /// The back pill of the app's own bar (phone, an iPad window of compact width); nil in the iPad's entry column.
    var onBack: (() -> Void)?
    @Environment(\.modelContext) private var context
    @Environment(\.openNote) private var openNote
    @Environment(\.usesSystemBars) private var usesSystemBars

    /// "18:00–22:00", "All Day"; with the day "Mon 24 Nov, 18:00–22:00" ("Today, …").
    static func time(_ appointment: CalendarAppointment, showsDay: Bool) -> String {
        let hours = "\(appointment.start.formatted(date: .omitted, time: .shortened))–\(appointment.end.formatted(date: .omitted, time: .shortened))"
        guard showsDay else { return appointment.isAllDay ? String(localized: "All Day") : hours }
        let day = AppointmentRef.when(start: appointment.start, isAllDay: true)
        return appointment.isAllDay ? day : "\(day), \(hours)"
    }

    var body: some View {
        let links = AppointmentLinks.shared
        let bowlKey = links.bowl(for: appointment)
        let bowl = projects.first { Projects.key($0) == bowlKey }
        let linked = links.notes(for: appointment, among: notes)
        List {
            Section {
                VStack(alignment: .leading, spacing: Space.s) {
                    Text(appointment.title)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.primary)
                        .accessibilityAddTraits(.isHeader)
                    Group {
                        Label(Self.time(appointment, showsDay: true), systemImage: "clock")
                        if appointment.isRecurring {
                            Label("Repeats", systemImage: "repeat")
                        }
                        if let location = appointment.location {
                            Label(location, systemImage: "mappin.and.ellipse")
                        }
                        if !appointment.calendarName.isEmpty {
                            Label(appointment.calendarName, systemImage: "calendar")
                        }
                    }
                    .labelStyle(.tight)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
                .padding(.vertical, Space.xs)
            }
            .listRowBackground(Color.appSecondaryBackground)
            Section("Bowl") {
                Label(bowl?.name ?? String(localized: "None"), systemImage: "folder.fill")
                    .labelStyle(.tight)
                    .foregroundStyle(bowl == nil ? Color.secondary : Color.brandProject)
                AppointmentBowlMenu(projects: projects, current: bowl?.name) {
                    links.setBowl($0.map(Projects.key), for: appointment, notes: notes, in: context)
                }
            }
            .listRowBackground(Color.appSecondaryBackground)
            Section("Linked Entries") {
                if linked.isEmpty {
                    Text("Nothing linked yet").foregroundStyle(.secondary)
                }
                ForEach(linked) { note in
                    Button {
                        openNote(note.id)
                    } label: {
                        Text(note.displayTitle).foregroundStyle(.primary).lineLimit(2)
                    }
                }
            }
            .listRowBackground(Color.appSecondaryBackground)
            Section {
                if TodayPlan.offersRecording(appointment, now: TodayClock.now) {
                    Button {
                        onRecord(appointment)
                    } label: { Label("Record Meeting", systemImage: "mic") }
                }
                Button {
                    onNewNote(appointment)
                } label: { Label("New Note", systemImage: "square.and.pencil") }
                Button {
                    onNewTodo(appointment)
                } label: { Label("New To-do", systemImage: "checklist") }
                .accessibilityIdentifier("AppointmentNewTodo")
            }
            .listRowBackground(Color.appSecondaryBackground)
        }
        .listStyle(.insetGrouped)
        // The cards' edges on the page's margin, under the bar's back pill and title, as the entry's text; the page
        // white as an entry's, the cards in the grouped grey on it, right below the bar.
        .contentMargins(.horizontal, Space.pageMargin, for: .scrollContent)
        .contentMargins(.top, 0, for: .scrollContent)
        .environment(\.defaultMinListHeaderHeight, 0)
        .scrollContentBackground(.hidden)
        .background(Color.appBackground)
        .inlineNavigationTitle()
        .modifier(EntryChrome(
            usesSystemBars: usesSystemBars, title: String(localized: "Appointment"), systemImage: "calendar",
            tint: .brandNavy, onBack: onBack
        ) { EmptyView() })
        .accessibilityIdentifier("AppointmentPage")
    }
}

/// "Bowl" as a submenu: the active bowls (the current one ticked) and None.
struct AppointmentBowlMenu: View {
    let projects: [NoteFolder]
    let current: String?
    var onChoose: (NoteFolder?) -> Void

    var body: some View {
        Menu {
            Button { onChoose(nil) } label: {
                if current == nil { Label("None", systemImage: "checkmark") } else { Text("None") }
            }
            ForEach(projects.filter { !$0.isArchived && !BowlSharing.shared.isReadOnly($0.id) }) { project in
                Button { onChoose(project) } label: {
                    if project.name == current { Label(project.name, systemImage: "checkmark") } else { Text(project.name) }
                }
            }
        } label: {
            Label("Bowl", systemImage: "folder")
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

// MARK: - Related entries

/// Entries under an entry ("Similar", the same appointment): symbol, title and day, each opening the entry.
struct RelatedEntryRows: View {
    let notes: [Note]

    @Environment(\.openNote) private var openNote

    var body: some View {
        VStack(spacing: 0) {
            ForEach(notes.stillStored) { other in
                Button { openNote(other.id) } label: {
                    HStack(spacing: Space.m) {
                        Image(systemName: other.kindSymbol)
                            .foregroundStyle(.secondary)
                            .frame(width: 20)
                        Text(other.displayTitle)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: Space.s)
                        Text(other.createdAt.formatted(.dateTime.day().month(.abbreviated)))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, Space.s)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open \(other.displayTitle)")
                if other.id != notes.last?.id { Divider() }
            }
        }
    }
}
