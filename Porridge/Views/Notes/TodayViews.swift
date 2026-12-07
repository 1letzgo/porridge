import SwiftData
import SwiftUI

// MARK: - The Today page

/// Today: the week strip (`DayStripView`: a tap shows a day, a swipe pages a week; not with the largest text sizes), the
/// hint of the day, today's card (in the morning "From Yesterday" with Move to Today and Pick a Day, from
/// two hours before "Day Ends At" "Still Open Today" with Move to Tomorrow and Other Day; Hide puts it away until
/// tomorrow), then the day by kind under plain headings, each only when it has rows (owner, 2026-12-01: "Statt der
/// Begrüßung lieber klassische Kategorie Überschriften für appointments und todo wenn vorhanden"; `TodayPlan`):
/// "Appointments" over the timeline: all-day appointments, then appointments and the to-dos with a reminder at a time of
/// the day by their time (owner, 2026-12-01: "Todos mit Uhrzeit in zeitstrahl"), each appointment with what is linked
/// to it (no now line, no guide line), every appointment a row of its own, also long after it ended (owner, 2026-11-30:
/// "wir blenden jetzt earlyer appointments aus, das war nie angefordert. wollen alle sehen"); a timeline of to-dos
/// alone has no heading; "To-dos", the other open to-dos due (on today the late ones too while the morning card is
/// hidden); "Done Today", the to-dos done that day, ticked (owner, 2026-12-01: "Erledigte todo sollen auch angezeigt
/// werden, aber in Done Today"; no line "1 done today · Logbook"; the Logbook went with the To-dos page, 2026-12-02); then
/// "Captured Today", what came in that day (five, then Show All). No "Up
/// Next" (owner decision of 2026-11-27): later to-dos are in their bowl's To-dos, in a smart filter and on their day when
/// Today is paged forward. Paged a day at a time (`TodayDay`). A to-do ticked here leaves its place with the undo toast and stands
/// under "Done Today"; unticked there, it goes back.
/// Today as the places show it: `TodayPage`, not drawn again while the week strip is dragged or glides
/// (`DayStripMotion`), and drawn with what came in meanwhile once it rests (owner, 2026-11-30, from the iPhone 17 Pro
/// Max: "Das erste Scrollen der wochenliste direkt nach appstart ist immer noch langsam": the first rounds of Today after
/// a start, the sync's and the calendar's, ran in the frames of the first drag). A press on Today, another day and the
/// entry chosen are never held.
struct TodayPageHost: View {
    let page: TodayPage

    var body: some View {
        let _ = DayStripMotion.shared.settled
        // What `==` compares is taken here, on the main thread, as plain values: SwiftUI may compare off it.
        HeldTodayPage(page: page, returns: page.returns, day: page.day, selection: page.selection)
            .equatable()
    }
}

/// `TodayPage` with what its `==` compares as plain values (`TodayPageHost`): equal (not drawn again) only while the
/// strip moves and nothing was pressed or chosen; otherwise always drawn again, as before (its closures never compared
/// equal). The `==` reads only these values and the lock of `StripHold`, never the main actor or a binding: SwiftUI may
/// call it on its render thread (test session, 2026-12-01: a crash in `MainActor.assumeIsolated` there).
struct HeldTodayPage: View {
    let page: TodayPage
    let returns: Int
    let day: Date?
    let selection: UUID?

    var body: some View { page }
}

extension HeldTodayPage: Equatable {
    nonisolated static func == (a: HeldTodayPage, b: HeldTodayPage) -> Bool {
        guard a.returns == b.returns, a.day == b.day, a.selection == b.selection else { return false }
        return StripHold.shared.holdsView()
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
    /// A new to-do for the appointment, linked to it and due on its day.
    var onNewTodo: (CalendarAppointment) -> Void
    /// The hint of the day was tapped.
    var onHint: (DailyHint) -> Void = { _ in }

    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.usesSystemBars) private var usesSystemBars
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The bowls of the app's stock (`NoteStock`): no `@Query` of its own that fetched again at every message of the sync.
    private var projects: [NoteFolder] { NoteStock.shared?.projects ?? [] }
    /// The one-time "What's New" card was put away (`WhatsNew`).
    @AppStorage(WhatsNew.seenKey) private var whatsNewSeen = false
    @AppStorage(AppSettings.onboardingDoneKey) private var onboardingDone = false
    /// Opens an appointment as a page (`AppointmentPage`) with a tap on its row.
    @Environment(\.openAppointment) private var openAppointment
    /// The card's "And 4 More" and "Captured Today"'s "Show All" opened; closed again on another day.
    @State private var showsWholeCard = false
    @State private var showsAllCaptured = false
    /// The card's to-dos whose day is being picked (Pick Date).
    @State private var pickingDay: [Note] = []
    // Today's cards (`TodaySettings`, this device only): read here so a change draws Today again.
    @AppStorage(TodaySettings.dayEndsAtKey) private var dayEndsAt = TodaySettings.defaultDayEndsAt
    @AppStorage(TodaySettings.eveningReviewKey) private var eveningReview = true
    @AppStorage(TodaySettings.hiddenLeftoverKey) private var hiddenLeftover = ""
    @AppStorage(TodaySettings.hiddenEveningKey) private var hiddenEvening = ""

    var body: some View {
        // Timed for the diagnostics of the start (`StripDiagnostics`).
        StripDiagnostics.shared.measure(.todayPageBody) { content }
    }

    @ViewBuilder private var content: some View {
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
                // something it is the list's first row). iPad: the list's first rows, or above the page's empty view,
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
        .task {
            calendar.refreshIfStale()
            AppointmentLinks.shared.linkRecentMeetings(notes, in: context)
        }
        // A new day (also one that began while the app was away) starts on it again.
        .onChange(of: calendar.today) { day = nil }
        .onChange(of: day) {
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
                linked: links.linker(among: notes),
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
                        title: isToday ? String(localized: "Nothing Today") : String(localized: "Nothing on This Day"),
                        message: isToday ? String(localized: "Today's appointments, the to-dos due and what you capture show up here.") : String(localized: "The day's appointments and the to-dos due on it show up here."),
                        systemImage: "calendar"
                    )
                    .refreshable { calendar.refresh() }
                }
            )
        }
        let showsHint = isToday && plan.shows(DailyHints.shared.current) != nil
        let showsStrip = usesSystemBars && !typeSize.isAccessibilitySize
        return AnyView(ScrollViewReader { proxy in List(selection: $selection) {
            // On top: the week strip (iPad; a phone has it above the list), the hint of the day. Without them (a phone
            // on a day without a hint) an empty section of no height stands first, so the list puts the same room
            // before the first section (a heading, the card, a timeline without heading) as between two sections,
            // instead of none (owner, 2026-12-01: "Padding vor erster Kategorie ist zu klein. Abgleichen an abstand
            // zwischen Kategorien").
            if showsStrip || showsHint {
                Section {
                    if showsStrip { strip(shown).todayTopRow().id(Top.strip) }
                    if showsHint { hintBar(isToday: isToday, plan: plan).padding(.bottom, Space.xs).keepsListRowHeight().todayTopRow().id(Top.hint) }
                }
            } else {
                Section {
                    Color.clear
                        .frame(height: 0)
                        .todayTopRow()
                        .accessibilityHidden(true)
                }
            }
            // After the update to the three places: what moved, once, on top of today.
            if showsWhatsNew {
                Section {
                    WhatsNewCard { withAnimation(.snappy) { whatsNewSeen = true } }
                        .listRowInsets(EdgeInsets(top: 0, leading: Space.pageMargin, bottom: Space.m, trailing: Space.pageMargin))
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
            // The day by kind, each heading only over rows: the timeline under "Appointments" (without a heading when it
            // holds only to-dos at a time), then the other to-dos. The headed sections are `CardSection`s, as on Bowls:
            // pinned, except at the largest text sizes, where a pinned heading that tall stood over the rows scrolling
            // under it, their text readable beside its count ("Appointments 8 Wester-"; found by the test run on
            // c9f83aa, 2026-12-01).
            if !plan.timeline.isEmpty {
                if plan.appointmentCount > 0 {
                    CardSection {
                        ForEach(plan.timeline) { item in
                            timelineRows(item, plan: plan, now: now, names: names)
                        }
                    } header: {
                        ListHeader(
                            title: String(localized: "Appointments"), count: plan.appointmentCount,
                            tint: .brandNavy
                        )
                    }
                } else {
                    Section {
                        ForEach(plan.timeline) { item in
                            timelineRows(item, plan: plan, now: now, names: names)
                        }
                    }
                }
            }
            if !plan.todos.isEmpty {
                CardSection {
                    ForEach(plan.todos) { note in
                        NoteListRow(note: note, buckets: note.projectIDs.compactMap { names[$0] }) { onRemove(note) }
                            .lastInSection(note.id == plan.todos.last?.id)
                    }
                } header: {
                    ListHeader(
                        title: isPast ? String(localized: "Still Open") : String(localized: "To-dos"), count: plan.todos.count,
                        tint: isPast ? .red : .brandTask
                    )
                }
            }
            // What was done on the day, the newest first: ticked to-dos (unticked, one goes back to its place) and the
            // rounds done of repeating ones (`DoneRoundRow`, a tap opens the to-do).
            if !plan.done.isEmpty {
                CardSection {
                    ForEach(plan.done) { entry in
                        let buckets = entry.note.projectIDs.compactMap { names[$0] }
                        Group {
                            if entry.isRound {
                                DoneRoundRow(note: entry.note, date: entry.date, buckets: buckets)
                            } else {
                                NoteListRow(note: entry.note, buckets: buckets) { onRemove(entry.note) }
                            }
                        }
                        .lastInSection(entry.id == plan.done.last?.id)
                    }
                } header: {
                    ListHeader(
                        title: isToday ? String(localized: "Done Today") : String(localized: "Done on This Day"),
                        // Direction 3: what is done steps back, in grey.
                        count: plan.done.count, tint: .secondary
                    )
                }
            }
            // What came in on the day, the newest first: five, then Show All.
            if !plan.captured.isEmpty {
                CardSection {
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
                        // Direction 3: what came in, in the sky of notes.
                        count: plan.capturedTotal, tint: .brandSky
                    )
                }
            }
        }
        .cardList()
        // The rows of free time between the timeline's rows are lower than 44 pt (`TimelineGapRow`); every other row
        // keeps 44 pt and more by itself (`keepsListRowHeight`).
        .environment(\.defaultMinListRowHeight, 0)
        // iPad: the week strip is a row of the list; a to-do dragged onto one of its days lands there (woday stage 5).
        .dayDropCatcher(space: DayDropSpace.today, context: context)
        // A to-do ticked done leaves its place for "Done Today" (and back when unticked there): the tick offers Undo.
        .environment(\.ticksLeaveList, true)
        .refreshable { calendar.refresh() }
        // A press on Today: the list goes back to its first row.
        .onChange(of: returns) {
            let first = Top.first(
                strip: showsStrip, hint: showsHint, whatsNew: showsWhatsNew,
                calendar: calendar.status != .granted, plan: plan
            )
            guard let first else { return }
            withAnimation(.snappy) { proxy.scrollTo(first, anchor: .top) }
        } })
    }

    /// The ids of the list's rows that can stand first, in the list's order, for the way back to the top.
    private enum Top {
        static let strip = "today-top-strip"
        static let hint = "today-top-hint"
        static let whatsNew = "today-top-whats-new"
        static let calendar = "today-top-calendar"
        static let card = "today-top-card"

        static func first(strip showsStrip: Bool, hint showsHint: Bool, whatsNew showsWhatsNew: Bool,
                          calendar asksCalendar: Bool, plan: TodayPlan) -> AnyHashable? {
            if showsStrip { return strip }
            if showsHint { return hint }
            if showsWhatsNew { return whatsNew }
            if asksCalendar { return calendar }
            if plan.card != nil { return card }
            if let item = plan.timeline.first { return item.id }
            if let note = plan.todos.first { return note.id }
            if let entry = plan.done.first { return entry.id }
            return plan.captured.first?.id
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

    /// The rows of one item of the timeline: an appointment with the entries linked to it, or a to-do at its time, each
    /// with its bar (`TimelineTrack`), then the free time before the next one, if any. With the largest text sizes the
    /// time is a line of its own above the row (no bars, no free time there).
    @ViewBuilder
    private func timelineRows(_ item: TodayPlan.Item, plan: TodayPlan, now: Date, names: [String: String]) -> some View {
        let mark = plan.track[item.id]
        switch item {
        case .allDay(let appointment, let linked):
            appointmentRows(appointment, linked: linked, time: String(localized: "All Day"), isRunning: false, isOver: false, bars: nil, names: names,
                            recordKey: plan.recordKey)
        case .appointment(let appointment, let linked, let isRunning, let isOver):
            let tint = TimelineTrack.tint(calendarColor: appointment.calendarColor, hasBowl: AppointmentLinks.shared.bowl(for: appointment) != nil)
            appointmentRows(appointment, linked: linked, time: TodayPlan.time(appointment.start), isRunning: isRunning, isOver: isOver,
                            bars: TimelineTrack.bars(for: item, mark: mark, tint: tint, now: now), names: names, recordKey: plan.recordKey)
        case .todo(let note, let at):
            if typeSize.isAccessibilitySize { TimelineTimeRow(time: TodayPlan.time(at)) }
            NoteListRow(note: note, buckets: note.projectIDs.compactMap { names[$0] }) { onRemove(note) }
                .entryTimelineSlot(time: TodayPlan.time(at), bar: TimelineTrack.bars(for: item, mark: mark, tint: .kind(note.kindColor), now: now)?.first)
        }
        if case .free? = mark?.below, !typeSize.isAccessibilitySize {
            TimelineGapRow()
                .id("gap-" + item.id)
        }
    }

    @ViewBuilder
    private func appointmentRows(_ appointment: CalendarAppointment, linked: [Note], time: String, isRunning: Bool, isOver: Bool,
                                 bars: [TimelineTrack.Bar]?, names: [String: String], recordKey: String?) -> some View {
        let links = AppointmentLinks.shared
        if typeSize.isAccessibilitySize { TimelineTimeRow(time: appointment.isAllDay ? time : AppointmentPage.time(appointment, showsDay: false)) }
        AppointmentRow(
            appointment: appointment, bowlName: links.bowl(for: appointment).flatMap { names[$0] }, linked: linked.count,
            projects: projects,
            onBowl: { links.setBowl($0.map(Projects.key), for: appointment, notes: notes, in: context) },
            onRecord: { onRecord(appointment) },
            onNewNote: { onNewNote(appointment) },
            onNewTodo: { onNewTodo(appointment) },
            onOpen: { openAppointment(appointment) },
            isOver: isOver, runningUntil: isRunning ? appointment.end : nil,
            showsRecord: appointment.key == recordKey,
            linkCandidates: notes,
            linkedEntries: linked
        )
        .timelineSlot(time: appointment.isAllDay ? TodayTimeline.allDay : time, isDimmed: isOver, isRunning: isRunning, bar: bars?.first)
        // What belongs to it, one line each with its symbol where the appointment's title starts, the appointment's bar
        // running on beside it.
        ForEach(Array(linked.enumerated()), id: \.element.id) { index, note in
            NoteListRow(note: note, buckets: note.projectIDs.compactMap { names[$0] }, form: .underAppointment(hasNext: index + 1 < linked.count)) {
                onRemove(note)
            }
            .entryTimelineSlot(time: nil, bar: bars.flatMap { index + 1 < $0.count ? $0[index + 1] : nil })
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
            .keepsListRowHeight(insets: 20)
            .cardListRow()
            .lastInSection(true)
        } else {
            Text("Porridge may not read your calendars. Allow it in the Settings app under Privacy, Calendars.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .keepsListRowHeight(insets: 20)
                .cardListRow()
                .lastInSection(true)
        }
    }
}

extension View {
    /// At least the 44 pt a list row had before Today's list let its rows of free time be lower (`TimelineGapRow`),
    /// `insets` (above and below together) included; the content in the middle, as the list placed it.
    func keepsListRowHeight(insets: CGFloat = 0) -> some View {
        frame(minHeight: 44 - insets)
    }
}

/// A round done of a repeating to-do in Today's "Done Today" (`TodoDoneLog`): the to-do's title struck through, a
/// `repeat` symbol with the time it was done and its bowl. Nothing to tick or swipe: the to-do itself is open again
/// for its next round. A tap opens the to-do. (Until 2026-12-02 also a row of the Logbook, which went with the To-dos
/// page.)
struct DoneRoundRow: View {
    let note: Note
    let date: Date
    var buckets: [String] = []
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // An entry deleted for good while this view was alive (`Note.isGoneForGood`): drawn once more before its list
        // lets go of it, it draws nothing instead of reading what it no longer has.
        if note.isGoneForGood {
            EmptyView()
        } else {
            row
        }
    }

    @ViewBuilder
    private var row: some View {
        ListRowLink(value: note.id) {
            HStack(alignment: .top, spacing: Space.m) {
                ThingsRowIcon(systemImage: note.kindSymbol, tint: .brandTask)
                    .padding(.top, Space.xxs)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(note.displayTitle)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .strikethrough(true, color: .secondary)
                        .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                    HStack(spacing: Space.s) {
                        Label(date.formatted(date: .omitted, time: .shortened), systemImage: "repeat")
                            .labelStyle(.tight)
                        if let bowl = buckets.first {
                            Label(bowl, systemImage: "folder")
                                .labelStyle(.tight)
                                .lineLimit(1)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, Space.xxs)
                }
                Spacer(minLength: 0)
                // Done, as the box of a done to-do shows it, but no control: the round cannot be undone here.
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(Color.brandTask)
                    .frame(maxHeight: .infinity)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityLabel(roundLabel)
        .accessibilityIdentifier("DoneRound")
    }

    /// "Water the plants, done at 9:41 AM, repeats, Garden".
    private var roundLabel: String {
        let time = date.formatted(date: .omitted, time: .shortened)
        let state = String(localized: "\(note.displayTitle), done at \(time), repeats")
        return ([state] + buckets.prefix(1)).joined(separator: ", ")
    }
}
