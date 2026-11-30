import SwiftData
import SwiftUI

// MARK: - The Today page

/// Today: the week strip (`DayStripView`: a tap shows a day, a swipe pages a week; not with the largest text sizes), the
/// sentence of the day (`TodaySentence`, its chips scroll to their part), the hint of the day, today's card (in the morning "From Yesterday" with Move to Today and Pick a Day, from
/// two hours before "Day Ends At" "Still Open Today" with Move to Tomorrow and Other Day; Hide puts it away until
/// tomorrow), then the day as one timeline (`TodayPlan`): all-day appointments, then appointments and the to-dos with a
/// reminder at a time of the day by their time, each appointment with what is linked to it (no now line, no guide
/// line), appointments over for more than an hour folded into "N Earlier Appointments" (from two on);
/// under it "Any Time", the other open to-dos due (on today the late ones too while the morning card is hidden); then
/// "3 done today", one line to the Logbook, and "Captured Today", what came in that day (five, then Show All). No "Up
/// Next" (owner decision of 2026-11-27): later to-dos are on the To-dos page and on their day when Today is paged
/// forward. Paged a day at a time (`TodayDay`). Only what is open: done to-dos never show, one ticked here leaves with
/// the undo toast.
/// Today as the places show it: `TodayPage`, not drawn again while the week strip is dragged or glides
/// (`DayStripMotion`), and drawn with what came in meanwhile once it rests (owner, 2026-11-30, from the iPhone 17 Pro
/// Max: "Das erste Scrollen der wochenliste direkt nach appstart ist immer noch langsam": the first rounds of Today after
/// a start, the sync's and the calendar's, ran in the frames of the first drag). A press on Today, another day and the
/// entry chosen are never held.
struct TodayPageHost: View {
    let page: TodayPage

    var body: some View {
        let _ = DayStripMotion.shared.settled
        page.equatable()
    }
}

extension TodayPage: Equatable {
    /// Equal (not drawn again) only while the strip moves and nothing was pressed or chosen; otherwise always drawn
    /// again, as before (its closures never compared equal).
    nonisolated static func == (a: TodayPage, b: TodayPage) -> Bool {
        MainActor.assumeIsolated {
            guard a.returns == b.returns, a.day == b.day, a.selection == b.selection else { return false }
            return DayStripMotion.shared.holdsView()
        }
    }
}

struct TodayPage: View {
    let notes: [Note]
    /// The day shown; nil is today.
    @Binding var day: Date?
    /// Counts the presses on Today (its tab, its row of the sidebar, Go To Today): each takes the week strip back to
    /// today's week and the list to its top (the day itself is set back by the caller).
    var returns = 0
    @Binding var selection: UUID?
    var onRemove: (Note) -> Void
    /// Records a meeting for the appointment.
    var onRecord: (CalendarAppointment) -> Void
    /// A new note for the appointment, linked to it.
    var onNewNote: (CalendarAppointment) -> Void
    /// The hint of the day was tapped.
    var onHint: (DailyHint) -> Void = { _ in }
    /// "3 done today" was tapped: the Logbook opens.
    var onLogbook: () -> Void = {}

    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.usesSystemBars) private var usesSystemBars
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query(sort: \NoteFolder.name) private var projects: [NoteFolder]
    /// The one-time "What's New" card was put away (`WhatsNew`).
    @AppStorage(WhatsNew.seenKey) private var whatsNewSeen = false
    @AppStorage(AppSettings.onboardingDoneKey) private var onboardingDone = false
    /// The appointment opened with a tap on its row.
    @State private var opened: CalendarAppointment?
    /// "N Earlier Appointments" opened; closed again on another day.
    @State private var showsEarlier = false
    /// The card's "And 4 More" and "Captured Today"'s "Show All" opened; closed again on another day.
    @State private var showsWholeCard = false
    @State private var showsAllCaptured = false
    /// The card's to-dos whose day is being picked (Pick Date…).
    @State private var pickingDay: [Note] = []
    // Today's cards (`TodaySettings`, this device only): read here so a change draws Today again.
    @AppStorage(TodaySettings.dayEndsAtKey) private var dayEndsAt = TodaySettings.defaultDayEndsAt
    @AppStorage(TodaySettings.eveningReviewKey) private var eveningReview = true
    @AppStorage(TodaySettings.hiddenLeftoverKey) private var hiddenLeftover = ""
    @AppStorage(TodaySettings.hiddenEveningKey) private var hiddenEvening = ""

    var body: some View {
        let calendar = TodayCalendar.shared
        let shown = day ?? calendar.today
        // Drawn again every minute, so a running appointment, one over and the folding move on (rows keep their
        // identity: only what moved changes).
        TimelineView(.everyMinute) { _ in
            let _ = calendar.clockVersion
            let now = TodayClock.now
            let isToday = TodayDay.isToday(shown, now: now)
            // Built once for the list and the bar above it (code review, 2026-11-30: two to four times before).
            let plan = self.plan(shown, now: now)
            list(shown, plan: plan, isToday: isToday, now: now)
                // Phone: the week strip above the list (and the hint of the day above an empty day; on a day with
                // something it is a row under the sentence). iPad: the list's first rows, or above the page's empty view,
                // so the large title stays sharp.
                .pageTopBar(onPad: .inList) {
                    if !usesSystemBars {
                        VStack(spacing: 0) {
                            strip(shown)
                            if showsEmptyView(shown, plan: plan, now: now) { hintBar(isToday: isToday, plan: plan) }
                        }
                    }
                }
        }
        .sheet(item: $opened) { appointment in
            AppointmentSheet(
                appointment: appointment, notes: notes, projects: projects,
                onRecord: onRecord, onNewNote: onNewNote, onOpenNote: { selection = $0.id }
            )
        }
        .task {
            calendar.refreshIfStale()
            AppointmentLinks.shared.linkRecentMeetings(notes, in: context)
        }
        // A new day (also one that began while the app was away) starts on it again.
        .onChange(of: calendar.today) { day = nil }
        .onChange(of: day) {
            showsEarlier = false
            showsWholeCard = false
            showsAllCaptured = false
        }
        .sheet(isPresented: Binding(get: { !pickingDay.isEmpty }, set: { if !$0 { pickingDay = [] } })) {
            DueDatePickerSheet(notes: pickingDay) { key in
                withAnimation(.snappy) { Undoable.moveDue(key, pickingDay, in: context) }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { calendar.refreshIfStale() }
        }
    }

    /// The hint of the day ("1 to-do is overdue"), today only: a bar for the empty views below (`emptyStateBar`). The
    /// one about late to-dos gives way while "From Yesterday" shows them.
    @ViewBuilder
    private func hintBar(isToday: Bool, plan: TodayPlan) -> some View {
        if isToday, let hint = visibleHint(plan: plan) {
            DailyHintBanner(hint: hint) { onHint(hint) }
                .emptyStateBar()
                .transition(.opacity)
        }
    }

    /// The week strip (`DayStripView`), left out with the largest text sizes: a tap shows the day. The day comes without
    /// an animation: the whole list changes, and animating that made the change stutter (owner, 2026-11-30: "Ganzer
    /// Bereich des datumsverschieben ist aktuell noch sehr ruckelig"). The strip gets its dots as one index
    /// (`DayStrip.Index`) and is drawn again only when it changed.
    @ViewBuilder
    private func strip(_ shown: Date) -> some View {
        if !typeSize.isAccessibilitySize {
            let calendar = TodayCalendar.shared
            let now = TodayClock.now
            // The appointments counted per day come with the calendar's reading (in the background on the iPhone).
            let index = StripDiagnostics.shared.measure(.todayStripIndex) {
                DayStrip.index(notes: notes, appointmentsByDay: calendar.status == .granted ? calendar.windowAppointmentsByDay() : [:], now: now)
            }
            DayStripView(index: index, shown: shown, now: now, returns: returns) { picked in
                day = TodayDay.isToday(picked) ? nil : picked
            }
            .equatable()
            .emptyStateBar()
        }
    }

    /// Nothing at all on the day (the calendar read, no appointment, nothing due, no card, no What's New): one message
    /// in the middle of the page.
    private func showsEmptyView(_ shown: Date, plan: TodayPlan, now: Date) -> Bool {
        let isToday = TodayDay.isToday(shown, now: now)
        let showsWhatsNew = isToday && onboardingDone && !whatsNewSeen
        return TodayCalendar.shared.status == .granted && !showsWhatsNew && plan.isEmpty
    }

    /// The settings of today's cards as stored (`TodaySettings`).
    private var cardSettings: TodaySettings {
        TodaySettings(dayEndsAt: TodaySettings.clamped(dayEndsAt), eveningReview: eveningReview,
                      hiddenLeftover: hiddenLeftover.isEmpty ? nil : hiddenLeftover,
                      hiddenEvening: hiddenEvening.isEmpty ? nil : hiddenEvening)
    }

    private func plan(_ shown: Date, now: Date) -> TodayPlan {
        let calendar = TodayCalendar.shared
        let links = AppointmentLinks.shared
        StripDiagnostics.shared.count("today_notes", notes.count)
        return StripDiagnostics.shared.measure(.todayPlan) {
            TodayPlan.build(
                notes: notes, appointments: calendar.appointments(on: shown), status: calendar.status, day: shown, now: now,
                linked: links.linker(among: notes), showsEarlier: showsEarlier,
                cards: cardSettings, showsAllCaptured: showsAllCaptured
            )
        }
    }

    /// The hint of the day as Today shows it (`TodayPlan.shows`): the plan matters only for the hint about late to-dos.
    private func visibleHint(plan: TodayPlan) -> DailyHint? {
        guard let hint = DailyHints.shared.current else { return nil }
        guard hint.kind == .overdue else { return hint }
        return plan.shows(hint)
    }

    private func list(_ shown: Date, plan: TodayPlan, isToday: Bool, now: Date) -> some View {
        let calendar = TodayCalendar.shared
        let names = Dictionary(projects.map { (Projects.key($0), $0.name) }, uniquingKeysWith: { a, _ in a })
        // A day in the past calls what is left of it "Still Open", in red.
        let isPast = TodayDay.offset(of: shown, now: now) < 0
        // Nothing at all on the day (the calendar read, no appointment, nothing due, no card): one message in the
        // middle of the page (as on the Mac).
        let showsWhatsNew = isToday && onboardingDone && !whatsNewSeen
        if calendar.status == .granted, plan.isEmpty, !showsWhatsNew {
            return AnyView(
                VStack(spacing: 0) {
                    // iPad: the strip and the hint above the empty view (on a phone they stand above the page already).
                    if usesSystemBars {
                        strip(shown)
                        hintBar(isToday: isToday, plan: plan)
                    }
                    EmptyStateView(
                        title: isToday ? "Nothing Today" : "Nothing on This Day",
                        message: isToday ? "Today's appointments, the to-dos due and what you capture show up here." : "The day's appointments and the to-dos due on it show up here.",
                        systemImage: "calendar"
                    )
                    .refreshable { calendar.refresh() }
                }
            )
        }
        let sentence = TodaySentence.make(plan: plan, day: shown, now: now)
        let showsHint = isToday && plan.shows(DailyHints.shared.current) != nil
        let showsStrip = usesSystemBars && !typeSize.isAccessibilitySize
        return AnyView(ScrollViewReader { proxy in List(selection: $selection) {
            // On top: the week strip (iPad; a phone has it above the list), the sentence of the day, the hint of the day.
            if showsStrip || sentence != nil || showsHint {
                Section {
                    if showsStrip { strip(shown).todayTopRow().id(Top.strip) }
                    if let sentence {
                        TodaySentenceView(sentence: sentence) { scroll(to: $0, with: proxy) }
                            .padding(.horizontal, 20)
                            .padding(.top, showsStrip || !usesSystemBars ? 0 : 6)
                            .padding(.bottom, 6)
                            .todayTopRow()
                            .id(Top.sentence)
                    }
                    if showsHint { hintBar(isToday: isToday, plan: plan).padding(.bottom, 4).todayTopRow().id(Top.hint) }
                }
            }
            // After the update to the three places: what moved, once, on top of today.
            if showsWhatsNew {
                Section {
                    WhatsNewCard { withAnimation(.snappy) { whatsNewSeen = true } }
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 12, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .id(Top.whatsNew)
                }
            }
            // Without the calendars: the way to them (asked once) or where to allow them; the timeline has the to-dos.
            if calendar.status != .granted {
                Section {
                    calendarAccessRow
                        .id(Top.calendar)
                }
            }
            // Today's card: "From Yesterday" in the morning, "Still Open Today" in the evening.
            if let card = plan.card {
                cardSection(card, now: now, names: names)
            }
            if !plan.timeline.isEmpty {
                Section {
                    ForEach(plan.timeline) { item in
                        timelineRows(item, names: names)
                    }
                }
            }
            if !plan.anyTime.isEmpty {
                Section {
                    ForEach(plan.anyTime) { note in
                        NoteListRow(note: note, buckets: note.projectIDs.compactMap { names[$0] }) { onRemove(note) }
                            .lastInSection(note.id == plan.anyTime.last?.id)
                    }
                } header: {
                    ListHeader(
                        title: isPast ? String(localized: "Still Open") : String(localized: "Any Time"), count: plan.anyTime.count,
                        tint: isPast ? .red : .brandTask, isFirst: plan.timeline.isEmpty && plan.card == nil && calendar.status == .granted
                    )
                }
            }
            // One quiet line for what was done, to the Logbook (no done rows in Today).
            if plan.doneCount > 0 {
                Section {
                    TodayDoneRow(count: plan.doneCount, isToday: isToday, onOpen: onLogbook)
                        .id(Top.done)
                }
            }
            // What came in on the day, the newest first: five, then Show All.
            if !plan.captured.isEmpty {
                Section {
                    ForEach(plan.captured) { note in
                        NoteListRow(note: note, buckets: note.projectIDs.compactMap { names[$0] }) { onRemove(note) }
                            .lastInSection(note.id == plan.captured.last?.id && plan.capturedTotal <= plan.captured.count)
                    }
                    if plan.capturedTotal > plan.captured.count {
                        CapturedShowAllRow(total: plan.capturedTotal) {
                            withAnimation(.snappy) { showsAllCaptured = true }
                        }
                    }
                } header: {
                    ListHeader(
                        title: isToday ? String(localized: "Captured Today") : String(localized: "Captured on This Day"),
                        count: plan.capturedTotal, tint: .brandNavy
                    )
                }
            }
        }
        .cardList()
        // iPad: the week strip is a row of the list; a to-do dragged onto one of its days lands there (woday stage 5).
        .dayDropCatcher(space: DayDropSpace.today, context: context)
        // A to-do ticked done leaves Today: the tick offers Undo.
        .environment(\.ticksLeaveList, true)
        .refreshable { calendar.refresh() }
        // A press on Today: the list goes back to its first row.
        .onChange(of: returns) {
            let first = Top.first(
                strip: showsStrip, sentence: sentence != nil, hint: showsHint, whatsNew: showsWhatsNew,
                calendar: calendar.status != .granted, plan: plan
            )
            guard let first else { return }
            withAnimation(.snappy) { proxy.scrollTo(first, anchor: .top) }
        } })
    }

    /// The ids of the list's rows that can stand first, in the list's order, for the way back to the top.
    private enum Top {
        static let strip = "today-top-strip"
        static let sentence = "today-top-sentence"
        static let hint = "today-top-hint"
        static let whatsNew = "today-top-whats-new"
        static let calendar = "today-top-calendar"
        static let card = "today-top-card"
        static let done = "today-top-done"

        static func first(strip showsStrip: Bool, sentence hasSentence: Bool, hint showsHint: Bool, whatsNew showsWhatsNew: Bool,
                          calendar asksCalendar: Bool, plan: TodayPlan) -> AnyHashable? {
            if showsStrip { return strip }
            if hasSentence { return sentence }
            if showsHint { return hint }
            if showsWhatsNew { return whatsNew }
            if asksCalendar { return calendar }
            if plan.card != nil { return card }
            if let item = plan.timeline.first { return item.id }
            if let note = plan.anyTime.first { return note.id }
            if plan.doneCount > 0 { return done }
            return plan.captured.first?.id
        }
    }

    /// A chip of the sentence: its part of the page scrolls to the top.
    private func scroll(to target: TodaySentence.Target, with proxy: ScrollViewProxy) {
        withAnimation(.snappy) {
            switch target {
            case .appointment(let key): proxy.scrollTo("appointment-" + key, anchor: .top)
            case .timelineTodo(let id): proxy.scrollTo("todo-" + id.uuidString, anchor: .top)
            case .note(let id): proxy.scrollTo(id, anchor: .top)
            }
        }
    }

    /// Today's card: its head with Hide, its to-dos (three, then "And 4 More"), and its buttons.
    @ViewBuilder
    private func cardSection(_ card: TodayPlan.Card, now: Date, names: [String: String]) -> some View {
        let shown = showsWholeCard ? card.notes : Array(card.notes.prefix(TodayPlan.cardRows))
        let dayKey = Todos.dueKey(now)
        Section {
            TodayCardHead(card: card, onMain: { move(card, to: card.mainKey(now: now)) }, onHide: {
                withAnimation(.snappy) { TodaySettings.hide(card.kind, on: dayKey) }
            })
            .id(Top.card)
            ForEach(shown) { note in
                NoteListRow(note: note, buckets: note.projectIDs.compactMap { names[$0] }) { onRemove(note) }
                    .environment(\.cardRowWash, TodayCardWash.color(card.kind))
                    .listRowSeparator(.hidden)
            }
            if shown.count < card.notes.count {
                TodayCardMoreRow(kind: card.kind, count: card.notes.count - shown.count) {
                    withAnimation(.snappy) { showsWholeCard = true }
                }
            }
            TodayCardActions(
                card: card,
                onMain: { move(card, to: card.mainKey(now: now)) },
                onDay: { move(card, to: Todos.dueKey(for: $0, now: now)) },
                onPickDate: { pickingDay = card.notes }
            )
        }
    }

    /// The card's to-dos to a day, all at once, with one undo toast.
    private func move(_ card: TodayPlan.Card, to key: String) {
        withAnimation(.snappy) { Undoable.moveDue(key, card.notes, in: context) }
    }

    /// The rows of one item of the timeline: an appointment with the entries linked to it, a to-do at its time, or the
    /// folded appointments. With the largest text sizes the time is a line of its own above the row.
    @ViewBuilder
    private func timelineRows(_ item: TodayPlan.Item, names: [String: String]) -> some View {
        switch item {
        case .allDay(let appointment, let linked):
            appointmentRows(appointment, linked: linked, time: String(localized: "All Day"), isRunning: false, isOver: false, names: names)
        case .appointment(let appointment, let linked, let isRunning, let isOver):
            appointmentRows(appointment, linked: linked, time: TodayPlan.time(appointment.start), isRunning: isRunning, isOver: isOver, names: names)
        case .todo(let note, let at):
            if typeSize.isAccessibilitySize { TimelineTimeRow(time: TodayPlan.time(at)) }
            NoteListRow(note: note, buckets: note.projectIDs.compactMap { names[$0] }) { onRemove(note) }
                .entryTimelineSlot(time: TodayPlan.time(at), dot: .brandTask)
        case .earlier(let count):
            EarlierAppointmentsRow(count: count, isExpanded: $showsEarlier)
        }
    }

    @ViewBuilder
    private func appointmentRows(_ appointment: CalendarAppointment, linked: [Note], time: String, isRunning: Bool, isOver: Bool,
                                 names: [String: String]) -> some View {
        let links = AppointmentLinks.shared
        if typeSize.isAccessibilitySize { TimelineTimeRow(time: appointment.isAllDay ? time : AppointmentSheet.time(appointment, showsDay: false)) }
        AppointmentRow(
            appointment: appointment, bowlName: links.bowl(for: appointment).flatMap { names[$0] }, linked: linked.count,
            projects: projects,
            onBowl: { links.setBowl($0.map(Projects.key), for: appointment, notes: notes, in: context) },
            onRecord: { onRecord(appointment) },
            onNewNote: { onNewNote(appointment) },
            onOpen: { opened = appointment },
            isOver: isOver, runningUntil: isRunning ? appointment.end : nil
        )
        .timelineSlot(time: time, dot: .brandNavy, isDimmed: isOver, isRunning: isRunning)
        // What belongs to it, moved in a little.
        ForEach(linked) { note in
            NoteListRow(note: note, buckets: note.projectIDs.compactMap { names[$0] }) { onRemove(note) }
                .entryTimelineSlot(time: nil, dot: nil, isUnderAppointment: true)
        }
    }

    /// Without the calendars: "Show Appointments" (asks once), or where to allow them.
    @ViewBuilder
    private var calendarAccessRow: some View {
        let calendar = TodayCalendar.shared
        if calendar.status == .notDetermined {
            Button {
                Task { await calendar.requestAccess() }
            } label: {
                Label("Show Appointments", systemImage: "calendar.badge.plus")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.brandNavy.readable)
            }
            .buttonStyle(.plain)
            .cardListRow()
            .lastInSection(true)
        } else {
            Text("Porridge may not read your calendars. Allow it in the Settings app under Privacy, Calendars.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .cardListRow()
                .lastInSection(true)
        }
    }
}

extension View {
    /// An entry linked to the appointment above it, moved in a little as belonging to it (Today, a bowl).
    func underAppointment() -> some View {
        padding(.leading, 24)
    }
}

/// An appointment of the day (or, in its bowl, the next occurrence of its series): time, title, its bowl and how
/// many entries are linked; a tap opens it (`AppointmentSheet`), its menu files it into a bowl, records a meeting
/// for it or starts a note for it.
struct AppointmentRow: View {
    let appointment: CalendarAppointment
    let bowlName: String?
    let linked: Int
    let projects: [NoteFolder]
    var onBowl: (NoteFolder?) -> Void
    var onRecord: () -> Void
    var onNewNote: () -> Void
    var onOpen: () -> Void = {}
    /// The day before the time ("Mon 24 Nov, 18:00–22:00"): in a bowl, where appointments of many days show.
    var showsDay = false
    /// Over (grey title); nil: by the clock now.
    var isOver: Bool?
    /// Running until then (Today's timeline): the line says "Now · until 13:30" instead of the time.
    var runningUntil: Date?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let isOver = self.isOver ?? (appointment.end < TodayClock.now)
        // The icon stays by the first line of the title, one or two lines, as in the entries' rows and level with the
        // time of Today's timeline (owner, 2026-11-30: "Das Icon sollte top der Zeile sein nicht mittig"); only the
        // menu button stays in the middle of the row.
        HStack(alignment: .top, spacing: 12) {
            ThingsRowIcon(systemImage: "calendar", tint: .brandNavy)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(appointment.title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(isOver ? .secondary : .primary)
                    .lineLimit(2)
                // The largest text sizes: the time stays whole on its line ("18:00–22:00", never broken at "–"), the
                // bowl and the links go under it instead of being squeezed beside it.
                (typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 6))) {
                    HStack(spacing: 6) {
                        Text(time)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        if appointment.isRecurring {
                            Image(systemName: "repeat")
                                .imageScale(.small)
                                .accessibilityLabel("Repeats")
                        }
                    }
                    .layoutPriority(1)
                    if let bowlName {
                        Label(bowlName, systemImage: "folder.fill")
                            .labelStyle(.tight)
                            .foregroundStyle(Color.brandProject)
                            .lineLimit(1)
                    }
                    if linked > 0 {
                        Label("\(linked)", systemImage: "link")
                            .labelStyle(.tight)
                            .accessibilityLabel(linked == 1 ? String(localized: "1 linked entry") : String(localized: "\(linked) linked entries"))
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            // Room for the menu button: the gap before it, the row's spacing and its 44 pt.
            Spacer(minLength: 8 + 12 + 44)
        }
        .frame(minHeight: 44, alignment: .top)
        .overlay(alignment: .trailing) {
            Menu { menuItems } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .foregroundStyle(Color.brandNavy.readable)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Appointment Actions")
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .contextMenu { menuItems }
        .accessibilityAction(named: Text("Open"), onOpen)
        .accessibilityIdentifier("AppointmentRow")
        .cardListRow()
    }

    private var time: String {
        if let runningUntil { return String(localized: "Now · until \(TodayPlan.time(runningUntil))") }
        return AppointmentSheet.time(appointment, showsDay: showsDay)
    }

    @ViewBuilder
    private var menuItems: some View {
        if appointment.end > Date() {
            Button { onRecord() } label: { Label("Record Meeting", systemImage: "mic") }
        }
        Button { onNewNote() } label: { Label("New Note", systemImage: "square.and.pencil") }
        AppointmentBowlMenu(projects: projects, current: bowlName, onChoose: onBowl)
    }
}

/// An appointment opened from Today or from its bowl, read only (the calendar is never changed): title, when, where,
/// the calendar, its bowl (to change), the entries linked to it, and Record Meeting (while it is not over) and New Note.
struct AppointmentSheet: View {
    let appointment: CalendarAppointment
    let notes: [Note]
    let projects: [NoteFolder]
    var onRecord: (CalendarAppointment) -> Void
    var onNewNote: (CalendarAppointment) -> Void
    var onOpenNote: (Note) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context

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
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(appointment.title)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.primary)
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
                    .padding(.vertical, 4)
                }
                Section("Bowl") {
                    Label(bowl?.name ?? String(localized: "None"), systemImage: "folder.fill")
                        .labelStyle(.tight)
                        .foregroundStyle(bowl == nil ? Color.secondary : Color.brandProject)
                    AppointmentBowlMenu(projects: projects, current: bowl?.name) {
                        links.setBowl($0.map(Projects.key), for: appointment, notes: notes, in: context)
                    }
                }
                Section("Linked Entries") {
                    if linked.isEmpty {
                        Text("Nothing linked yet").foregroundStyle(.secondary)
                    }
                    ForEach(linked) { note in
                        Button {
                            dismiss()
                            onOpenNote(note)
                        } label: {
                            Text(note.displayTitle).foregroundStyle(.primary).lineLimit(2)
                        }
                    }
                }
                Section {
                    if appointment.end > Date() {
                        Button {
                            dismiss()
                            onRecord(appointment)
                        } label: { Label("Record Meeting", systemImage: "mic") }
                    }
                    Button {
                        dismiss()
                        onNewNote(appointment)
                    } label: { Label("New Note", systemImage: "square.and.pencil") }
                }
            }
            .navigationTitle("Appointment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .accessibilityIdentifier("AppointmentSheet")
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
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 2) {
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
                    HStack(spacing: 10) {
                        Image(systemName: other.kindSymbol)
                            .foregroundStyle(.secondary)
                            .frame(width: 20)
                        Text(other.displayTitle)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text(other.createdAt.formatted(.dateTime.day().month(.abbreviated)))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open \(other.displayTitle)")
                if other.id != notes.last?.id { Divider() }
            }
        }
    }
}
