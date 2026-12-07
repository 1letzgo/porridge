import AppKit

/// An appointment of the day in Today's list (or of a bowl, among its entries): time, title, its bowl and how many entries are linked; the button at
/// the end (and the context menu) record a meeting for it, start a note for it or file it into a bowl.
final class AppointmentCellView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("appointment")
    private let icon = KindIconView()
    /// At most two lines, broken between words; the second ends in "…" (a wrapping label that cuts its last line).
    private let name = NSTextField.label(font: .systemFont(ofSize: NSFont.systemFontSize + 1, weight: .semibold), color: .brandNavy, lines: 2)
    /// Direction 3: "Now · until 13:30" in a green pill over the running appointment's title.
    private let nowPill = NowPillLabel()
    /// The line under the title: the time (never cut), " · " and the bowl (cut at its end, keeping a few letters),
    /// " · " and the linked entries; what does not fit goes as on the iPhone (`AppointmentLine`).
    private let timeText = NSTextField.label(font: AppointmentCellView.lineFont, color: .secondaryLabelColor)
    private let bowlText = NSTextField.label(font: AppointmentCellView.lineFont, color: .secondaryLabelColor)
    private let linksText = NSTextField.label(font: AppointmentCellView.lineFont, color: .secondaryLabelColor)
    private lazy var summary = NSStackView.horizontal([timeText, bowlText, linksText], spacing: 0, alignment: .firstBaseline)
    private var text: NSStackView!
    private static let lineFont = NSFont.systemFont(ofSize: NSFont.systemFontSize)
    /// The least the cut bowl keeps: its separator and a few letters (" · Jon…").
    private static let minBowlWidth = ceil((" · Jon…" as NSString).size(withAttributes: [.font: lineFont]).width) + 4
    private let actions = NSButton()
    /// Today's timeline: the time in a column before the icon.
    private let timeLabel = NSTextField.label(font: .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize + 1, weight: .semibold), color: .secondaryLabelColor)
    /// Today: "Record" at the appointment running or next (Record Meeting, as on its page).
    private let record = NSButton()
    /// Today's timeline: the bar between the time and the icon (`TimelineTrack`).
    private let barView = TimelineBarView()
    private var appointment: CalendarAppointment?
    /// Builds the menu of the appointment (`AppointmentActions.menu`).
    var menuProvider: ((CalendarAppointment) -> NSMenu)?
    /// From the text to the ⋯ button: more while the mic stands between them.
    private var recordRoom: NSLayoutConstraint!
    /// Records a meeting for the appointment (the Record button).
    var onRecord: ((CalendarAppointment) -> Void)?

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        icon.symbol = "calendar"
        icon.tint = .brandNavy
        bowlText.lineBreakMode = .byTruncatingTail
        timeText.lineBreakMode = .byTruncatingTail
        linksText.lineBreakMode = .byTruncatingTail
        // The bowl gives way first (cut at its end); the time only where it alone does not fit; the links are shown or
        // left out whole (`fitLine`). All below the priority holding the cell at its column's width: harder, the links
        // made the cell wider than its row, `fitLine` then measured the line narrower and hid them, and so on without
        // end until AppKit ended the app (`AppointmentLine.cellWidthPriority`).
        bowlText.setContentCompressionResistancePriority(.init(AppointmentLine.bowlResistance), for: .horizontal)
        linksText.setContentCompressionResistancePriority(.init(AppointmentLine.linksResistance), for: .horizontal)
        timeText.setContentCompressionResistancePriority(.init(AppointmentLine.timeResistance), for: .horizontal)
        for label in [timeText, bowlText, linksText] {
            label.setContentHuggingPriority(.defaultHigh, for: .horizontal)
            label.setAccessibilityElement(false)
        }
        actions.image = .symbol("ellipsis.circle", size: 15, weight: .regular, label: String(localized: "Appointment Actions"))
        actions.isBordered = false
        actions.contentTintColor = .secondaryLabelColor
        actions.target = self
        actions.action = #selector(showActions)
        actions.toolTip = String(localized: "Appointment Actions")
        actions.setContentHuggingPriority(.required, for: .horizontal)
        actions.setContentCompressionResistancePriority(.required, for: .horizontal)
        // The labels give way (the line "… · 2 linked entries" ends in "…"), never the ⋯ button: with the labels'
        // default resistance the row grew past the column and pushed the button out of view.
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        summary.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // Record goes under the line (beside the title it took the narrow list's whole width).
        let text = NSStackView.vertical([nowPill, name, summary], spacing: 3)
        self.text = text
        text.setCustomSpacing(5, after: nowPill)
        nowPill.isHidden = true
        // The text takes the width of the row; the button keeps its own at the end.
        text.setHuggingPriority(.init(1), for: .horizontal)
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        timeLabel.isHidden = true
        timeLabel.setAccessibilityElement(false)
        // "All Day" (`time.allDayShort`) has two lines where the word is longer than English ("Ganz-" "tags").
        timeLabel.maximumNumberOfLines = 2
        timeLabel.lineBreakMode = .byClipping
        // Direction 3: the mic on a square of navy wash (28 pt, corner 8) before the ⋯ button.
        record.title = ""
        record.image = .symbol("mic", size: 13, weight: .semibold, label: String(localized: "Record Meeting"))
        record.imagePosition = .imageOnly
        record.isBordered = false
        record.contentTintColor = .brandNavy
        record.wantsLayer = true
        record.layer?.cornerRadius = 8
        record.layer?.cornerCurve = .continuous
        record.translatesAutoresizingMaskIntoConstraints = false
        record.target = self
        record.action = #selector(recordMeeting)
        record.toolTip = String(localized: "Record Meeting")
        record.isHidden = true
        record.setAccessibilityLabel(String(localized: "Record Meeting"))
        record.setAccessibilityIdentifier("TodayRecord")
        record.setContentHuggingPriority(.required, for: .horizontal)
        record.setContentCompressionResistancePriority(.required, for: .horizontal)
        // Time, icon and title start on one line, as in the entries' rows (owner, 2026-11-30: "Das Icon sollte top der
        // Zeile sein nicht mittig"); the ⋯ button stays in the middle of the row.
        let row = NSStackView.horizontal([timeLabel, icon, text], spacing: KindIconView.titleGap, alignment: .top)
        // Room for the bar after the time.
        row.setCustomSpacing(TimelineBarView.columnGap, after: timeLabel)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        row.distribution = .fill
        addSubview(row)
        actions.translatesAutoresizingMaskIntoConstraints = false
        addSubview(actions)
        addSubview(record)
        barView.place(in: self)
        // Room for the mic before the ⋯ button while it shows (`show`).
        recordRoom = row.trailingAnchor.constraint(equalTo: actions.leadingAnchor, constant: -Space.m)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            recordRoom,
            record.widthAnchor.constraint(equalToConstant: 28),
            record.heightAnchor.constraint(equalToConstant: 28),
            record.trailingAnchor.constraint(equalTo: actions.leadingAnchor, constant: -6),
            record.centerYAnchor.constraint(equalTo: actions.centerYAnchor),
            actions.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            // As wide as an entry's to-do box, so the boxes of the entries under it stand in its middle.
            actions.widthAnchor.constraint(equalToConstant: NoteCellView.boxSide),
            actions.centerYAnchor.constraint(equalTo: centerYAnchor),
            actions.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 9),
            actions.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -9),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9),
            // The title is as wide as the text column (as the two-line preview of `NoteCellView`): a wrapping label
            // works out its height for the width it is given. Only "at most as wide", it kept its one-line width as
            // its own, was squeezed to the column and measured one line high, so it was cut after the first line.
            name.widthAnchor.constraint(equalTo: text.widthAnchor),
            summary.widthAnchor.constraint(lessThanOrEqualTo: text.widthAnchor),
            timeLabel.widthAnchor.constraint(equalToConstant: TimelineSlot.columnWidth),
        ])
    }

    /// The time column's font, smaller for a word wider than the column ("Ganztägig" for "All Day").
    private static func timeFont(for text: String) -> NSFont {
        let size = NSFont.smallSystemFontSize + 1
        let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold)
        // A label needs 2 pt on either side.
        let room = TimelineSlot.columnWidth - 4
        let width = text.size(withAttributes: [.font: font]).width
        guard width > room, text.rangeOfCharacter(from: .decimalDigits) == nil else { return font }
        return .monospacedDigitSystemFont(ofSize: max(8, floor(size * room / width * 2) / 2), weight: .semibold)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        #if DEBUG
        LayoutWatch.layout(self)
        #endif
        // Two lines for a long title: measured at the width the row really has.
        fitWrappingLabels([name])
        fitLine()
    }

    /// Which parts of the line are shown at the width the row has (`AppointmentLine`, as on the iPhone).
    private func fitLine() {
        // Decided in its row at its column's width only: decided also while the table measured the row at another
        // width, the links were shown there and hidden here, 300 times in one turn of the run loop.
        let width = text.bounds.width
        guard width > 0, decidesAtColumnWidth() else { return }
        let bowl = bowlText.stringValue.isEmpty ? nil : bowlText.intrinsicContentSize.width
        let links = linksText.stringValue.isEmpty ? nil : linksText.intrinsicContentSize.width
        let choice = AppointmentLine.choose(width: width, time: timeText.intrinsicContentSize.width, bowl: bowl, links: links,
                                            minBowl: Self.minBowlWidth, spacing: 0)
        let showsBowl = bowl != nil && choice.bowl != .none
        let showsLinks = links != nil && choice.links
        if bowlText.isHidden == showsBowl { bowlText.isHidden = !showsBowl }
        if linksText.isHidden == showsLinks { linksText.isHidden = !showsLinks }
    }

    @MainActor
    /// `showsBowl`: names its bowl (not in the bowl itself); `linked`: how many entries are under it (a bowl's list),
    /// else those linked to the occurrence as Today shows them.
    /// `slot`: a row of Today's timeline (the time column, running, over, Record).
    func show(_ appointment: CalendarAppointment, notes: [Note], showsDay: Bool = false, showsBowl: Bool = true, linked: Int? = nil,
              slot: TimelineSlot? = nil) {
        self.appointment = appointment
        let over = slot?.isOver ?? (appointment.end < TodayClock.now)
        name.stringValue = appointment.title
        name.textColor = over ? .secondaryLabelColor : .brandNavy
        timeLabel.isHidden = slot == nil
        timeLabel.stringValue = slot?.time ?? ""
        timeLabel.font = Self.timeFont(for: timeLabel.stringValue)
        record.isHidden = slot?.isRecordable != true
        recordRoom.constant = record.isHidden ? -Space.m : -Space.m - 34
        barView.bar = slot?.bar
        // Running (direction 3): the block of now over the whole cell, its time included (pale sky, an edge of sky at
        // 28 %), the time in sky, and "Now · until 13:30" in a green pill over the title.
        let running = slot?.isRunning == true
        isRunning = running
        timeLabel.textColor = running ? NSColor.brandSkyText : over ? .tertiaryLabelColor : .secondaryLabelColor
        nowPill.isHidden = !running
        if running { nowPill.text = AppointmentTime.runningUntil(appointment.end) }
        needsDisplay = true
        let time = AppointmentActions.time(appointment, showsDay: showsDay)
        var parts = [time + (appointment.isRecurring ? " ↻" : "")]
        timeText.stringValue = parts[0]
        bowlText.stringValue = ""
        if showsBowl, let bowl = AppointmentLinks.shared.bowl(for: appointment), let project = Library.shared.project(key: bowl) {
            parts.append(project.name)
            // Direction 3: the bowl as a violet dot and its name.
            let line = NSMutableAttributedString(string: " · ", attributes: [.font: Self.lineFont, .foregroundColor: NSColor.secondaryLabelColor])
            line.append(NSAttributedString(string: "● ", attributes: [.font: NSFont.systemFont(ofSize: 7), .foregroundColor: NSColor.brandProject, .baselineOffset: 1.5]))
            line.append(NSAttributedString(string: project.name, attributes: [.font: NSFont.systemFont(ofSize: Self.lineFont.pointSize, weight: .medium), .foregroundColor: NSColor.brandProject.readable]))
            bowlText.attributedStringValue = line
        }
        let linked = linked ?? TodayTodos.shown(AppointmentLinks.shared.notes(for: appointment, among: notes)).count
        linksText.stringValue = ""
        if linked > 0 {
            let words = String(localized: "\(linked) linked entries")
            parts.append(words)
            linksText.stringValue = " · " + words
        }
        bowlText.isHidden = bowlText.stringValue.isEmpty
        linksText.isHidden = linksText.stringValue.isEmpty
        needsLayout = true
        // VoiceOver hears the whole line, whatever the width leaves out.
        setAccessibilityLabel("\(appointment.title), \(parts.joined(separator: " · "))")
    }

    /// The block of now is drawn while the appointment runs.
    private var isRunning = false

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = isRunning ? NSColor.surfaceNow.resolved(for: self) : nil
        layer?.borderWidth = isRunning ? 1 : 0
        layer?.borderColor = NSColor.brandSky.withAlphaComponent(0.28).resolved(for: self)
        record.layer?.backgroundColor = NSColor.brandNavy.withAlphaComponent(0.12).resolved(for: self)
    }

    @objc private func recordMeeting() {
        guard let appointment else { return }
        onRecord?(appointment)
    }

    @objc private func showActions() {
        guard let appointment, let menu = menuProvider?(appointment) else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: actions.bounds.height + 4), in: actions)
    }
}

/// Menus about appointments: what to do with one of the day, and which one an entry belongs to.
@MainActor
enum AppointmentActions {
    /// "18:00–22:00", "All Day"; with the day "Mon 24 Nov, 18:00–22:00" ("Today, …"), as in a bowl.
    static func time(_ appointment: CalendarAppointment, showsDay: Bool) -> String {
        let hours = "\(appointment.start.formatted(date: .omitted, time: .shortened))–\(appointment.end.formatted(date: .omitted, time: .shortened))"
        guard showsDay else { return appointment.isAllDay ? String(localized: "All Day") : hours }
        let day = AppointmentRef.when(start: appointment.start, isAllDay: true)
        return appointment.isAllDay ? day : "\(day), \(hours)"
    }

    /// The appointment opened with a click on its row, read only (the calendar is never changed), as a page of the
    /// detail column like an entry (`AppointmentDetailViewController`; owner, 2026-12-01: "Today appointments auch
    /// als View öffnen nicht als popup genauso wie zb todos"): title, when, where, the calendar, its bowl, the entries
    /// linked to it (a click opens one), Record Meeting, New Note, New To-do and Link Entry (wrapping onto another line
    /// where the column is narrow). `controller` is asked at the click,
    /// once the page is in its window.
    static func pageViews(for appointment: CalendarAppointment, controller: @escaping () -> MainWindowController?,
                          briefing: AppointmentBriefingSectionView.Context? = nil, onOpenNote: @escaping (Note) -> Void) -> [NSView] {
        let links = AppointmentLinks.shared
        var views: [NSView] = []
        // The head as an entry's (`NoteDetailViewController`): the title in its font and navy, the meta line under it
        // (`MetaLineView`: when, repeats, place and calendar in grey, the bowl as a violet value; a click on it opens
        // the bowl menu).
        let isOver = appointment.end < TodayClock.now
        let title = NSTextField.label(appointment.title, font: MacType.font(.title1, weight: .bold),
                                      color: isOver ? .secondaryLabelColor : .brandNavy, lines: 3)
        title.setAccessibilityRole(.staticText)
        views.append(title)
        var facts = [time(appointment, showsDay: true)]
        if appointment.isRecurring { facts.append(String(localized: "Repeats")) }
        if let location = appointment.location, !location.isEmpty { facts.append(location) }
        if !appointment.calendarName.isEmpty { facts.append(appointment.calendarName) }
        let bowl = links.bowl(for: appointment).flatMap { Library.shared.project(key: $0) }
        let bowlValue = EntryMeta.Value(
            kind: .bowl, text: bowl?.name ?? String(localized: "Bowl"), symbol: bowl == nil ? "folder" : "folder.fill",
            tone: bowl == nil ? .secondary : .bowl, section: .organize
        )
        let meta = MetaLineView()
        meta.show(facts: facts.joined(separator: " · "), values: [bowlValue], suggestion: nil)
        meta.onOpen = { [weak meta] _ in
            guard let meta else { return }
            bowlMenu(for: appointment).popUp(positioning: nil, at: NSPoint(x: 0, y: meta.bounds.height + 4), in: meta)
        }
        views.append(meta)
        // "Linked Entries" as on the iPhone (`AppointmentPage`, `RelatedEntryRows`): every entry linked to it, of
        // whatever kind (a note, a to-do, a meeting, a link, an image, a PDF or another file), a row each with the
        // kind's symbol, its title and its day; a click opens it. "Nothing linked yet" while there is none.
        let linked = links.notes(for: appointment, among: Library.shared.notes).stillStored
        let heading = NSTextField.label(
            linked.isEmpty ? String(localized: "Linked Entries") : "\(String(localized: "Linked Entries")) \(linked.count)",
            font: MacType.font(.callout, weight: .semibold), color: .secondaryLabelColor
        )
        views.append(heading)
        if linked.isEmpty {
            views.append(NSTextField.label(String(localized: "Nothing linked yet"), font: MacType.font(.callout), color: .secondaryLabelColor))
        } else {
            views.append(LinkedEntriesList(notes: linked, onOpen: onOpenNote))
        }
        // "Briefing" under a head as "Linked Entries", while something is linked or a briefing is there
        // (`AppointmentBriefingSectionView`: Prepare Briefing in place, as a note's Summarize; the briefing in the
        // appointment's notes, `BriefingBlock`, else a briefing note).
        if let briefing {
            let saved = AppointmentBriefing.saved(in: appointment)
            if AppointmentBriefingSectionView.isShown(linked: linked, saved: saved, run: briefing.run) {
                views.append(NSTextField.label(String(localized: "Briefing"), font: MacType.font(.callout, weight: .semibold), color: .secondaryLabelColor))
                views.append(AppointmentBriefingSectionView(appointment: appointment, linked: linked, saved: saved, context: briefing))
            }
        }
        var buttons: [NSView] = []
        if TodayPlan.offersRecording(appointment, now: TodayClock.now) {
            buttons.append(ActionButton(title: String(localized: "Record Meeting"), symbol: "mic") {
                guard let controller = controller() else { return }
                Capture.startRecording(for: appointment, state: controller.state, in: controller)
            })
        }
        buttons.append(ActionButton(title: String(localized: "New Note"), symbol: "square.and.pencil") {
            controller()?.addNote(for: appointment)
        })
        buttons.append(ActionButton(title: String(localized: "New To-do"), symbol: "checklist") {
            controller()?.addNote(for: appointment, todo: true)
        })
        // An entry there already, of whatever kind, linked as from its own Details.
        let linkEntry = ActionButton(title: String(localized: "Link Entry"), symbol: "link.badge.plus") {
            controller()?.chooseEntry(for: appointment)
        }
        linkEntry.setAccessibilityIdentifier("AppointmentLinkEntry")
        buttons.append(linkEntry)
        // Edit Appointment, where Porridge may change it (`AppointmentEditActions`).
        if let edit = AppointmentEditActions.pageButton(for: appointment, controller: controller) { buttons.append(edit) }
        // Side by side, onto another line where the column is too narrow for all four.
        let actions = FlowView()
        actions.spacing = Space.s
        actions.translatesAutoresizingMaskIntoConstraints = false
        actions.setViews(buttons)
        actions.setAccessibilityIdentifier("AppointmentActions")
        views.append(actions)
        return views
    }

    /// Record Meeting (today's appointments, also once over, and those to come: `TodayPlan.offersRecording`), New Note,
    /// New To-do, Link Entry (`AppointmentEntryPickerController`), and Bowl with the active bowls.
    static func menu(for appointment: CalendarAppointment, in controller: MainWindowController?) -> NSMenu {
        let menu = NSMenu()
        if TodayPlan.offersRecording(appointment, now: TodayClock.now) {
            menu.addItem(ActionMenuItem(String(localized: "Record Meeting"), symbol: "mic") { [weak controller] in
                guard let controller else { return }
                Capture.startRecording(for: appointment, state: controller.state, in: controller)
            })
        }
        menu.addItem(ActionMenuItem(String(localized: "New Note"), symbol: "square.and.pencil") { [weak controller] in
            controller?.addNote(for: appointment)
        })
        menu.addItem(ActionMenuItem(String(localized: "New To-do"), symbol: "checklist") { [weak controller] in
            controller?.addNote(for: appointment, todo: true)
        })
        menu.addItem(ActionMenuItem(String(localized: "Link Entry"), symbol: "link.badge.plus") { [weak controller] in
            controller?.chooseEntry(for: appointment)
        })
        // On its page, in its section "Briefing" (the menu does not read the calendar's notes: always "Prepare").
        if AppointmentBriefing.isOffered(linked: AppointmentLinks.shared.notes(for: appointment, among: Library.shared.notes)) {
            menu.addItem(ActionMenuItem(AppointmentBriefing.actionTitle(updating: false), symbol: AppointmentBriefing.symbol) { [weak controller] in
                controller?.prepareBriefing(for: appointment)
            })
        }
        menu.addItem(.separator())
        let bowlItem = NSMenuItem(title: String(localized: "Bowl"), action: nil, keyEquivalent: "")
        bowlItem.image = .symbol("folder", size: 13, weight: .regular)
        bowlItem.submenu = bowlMenu(for: appointment)
        menu.addItem(bowlItem)
        // Edit Appointment and Delete Appointment, where Porridge may change it (`AppointmentEditActions`).
        let editing = AppointmentEditActions.menuItems(for: appointment, in: controller)
        if !editing.isEmpty { menu.addItem(.separator()) }
        editing.forEach(menu.addItem)
        return menu
    }

    /// Bowl's items: None and the active bowls I may change, the current one ticked.
    static func bowlMenu(for appointment: CalendarAppointment) -> NSMenu {
        let bowls = NSMenu()
        let current = AppointmentLinks.shared.bowl(for: appointment)
        let none = ActionMenuItem(EntryDetails.noneBowl) {
            AppointmentLinks.shared.setBowl(nil, for: appointment, notes: Library.shared.notes, in: Library.shared.context)
        }
        none.state = current == nil ? .on : .off
        bowls.addItem(none)
        for project in Library.shared.activeProjects where !BowlSharing.shared.isReadOnly(project.id) {
            let key = Projects.key(project)
            let item = ActionMenuItem(project.name) {
                AppointmentLinks.shared.setBowl(key, for: appointment, notes: Library.shared.notes, in: Library.shared.context)
            }
            item.state = current == key ? .on : .off
            bowls.addItem(item)
        }
        return bowls
    }

    /// The appointments to link an entry to: those of its own day, of today, and of the days around its day; the
    /// linked one ticked, and a way to remove the link (without `offersRemoving` where it has a row beside the menu).
    static func linkMenu(for note: Note, offersRemoving: Bool = true) -> NSMenu {
        let menu = NSMenu()
        let links = AppointmentLinks.shared
        let current = links.appointment(for: note.id)
        switch CalendarAccess.status {
        case .notDetermined:
            menu.addItem(ActionMenuItem(String(localized: "Show Appointments"), symbol: "calendar") {
                Task { await TodayCalendar.shared.requestAccess() }
            })
            return menu
        case .denied:
            let item = NSMenuItem(title: String(localized: "Porridge may not read your calendars"), action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
            return menu
        case .granted:
            break
        }
        let calendar = Calendar.current
        let ownDay = calendar.startOfDay(for: current?.start ?? note.createdAt)
        func items(for day: Date) -> [NSMenuItem] {
            CalendarAccess.appointments(on: day).filter { !$0.isDeclined }.map { appointment in
                let time = appointment.isAllDay ? String(localized: "All Day") : appointment.start.formatted(date: .omitted, time: .shortened)
                let item = ActionMenuItem("\(time)  \(appointment.title)") {
                    links.link(note, to: appointment, in: note.modelContext ?? Library.shared.context)
                }
                item.state = current?.matches(appointment) == true ? .on : .off
                return item
            }
        }
        func header(_ day: Date) -> NSMenuItem {
            NSMenuItem.sectionHeader(title: AppointmentRef.when(start: day, isAllDay: true))
        }
        let own = items(for: ownDay)
        menu.addItem(header(ownDay))
        if own.isEmpty {
            let item = NSMenuItem(title: String(localized: "No Appointments"), action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }
        own.forEach(menu.addItem)
        let today = calendar.startOfDay(for: Date())
        if today != ownDay {
            let todays = items(for: today)
            if !todays.isEmpty {
                menu.addItem(.separator())
                menu.addItem(header(today))
                todays.forEach(menu.addItem)
            }
        }
        // A week either side of the entry's day, each as a submenu.
        let other = NSMenu()
        for offset in -7...7 where offset != 0 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: ownDay), day != today else { continue }
            let entries = items(for: day)
            guard !entries.isEmpty else { continue }
            let sub = NSMenu()
            entries.forEach(sub.addItem)
            let item = NSMenuItem(title: AppointmentRef.when(start: day, isAllDay: true), action: nil, keyEquivalent: "")
            item.submenu = sub
            other.addItem(item)
        }
        if !other.items.isEmpty {
            menu.addItem(.separator())
            let item = NSMenuItem(title: String(localized: "Other Days"), action: nil, keyEquivalent: "")
            item.submenu = other
            menu.addItem(item)
        }
        if current != nil, offersRemoving {
            menu.addItem(.separator())
            menu.addItem(ActionMenuItem(String(localized: "Remove Appointment"), symbol: "calendar.badge.minus") {
                links.link(note, to: nil, in: nil)
            })
        }
        return menu
    }
}

/// The entries linked to an appointment on its page (`AppointmentActions.pageViews`), in the form of the iPhone's
/// `RelatedEntryRows`: per entry the kind's symbol (`Note.kindSymbol`: note, to-do, meeting, link, image, PDF, file),
/// its title on one line and its day, a line between two; a click on a row opens the entry.
final class LinkedEntriesList: NSStackView {
    init(notes: [Note], onOpen: @escaping (Note) -> Void) {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .width
        spacing = 0
        translatesAutoresizingMaskIntoConstraints = false
        for (index, note) in notes.enumerated() {
            if index > 0 {
                let line = NSBox()
                line.boxType = .separator
                addArrangedSubview(line)
            }
            addArrangedSubview(LinkedEntryRow(note: note) { onOpen(note) })
        }
        // Each row (and line) as wide as the list, so the day and the chevron stand in one column at its end.
        for view in arrangedSubviews { view.widthAnchor.constraint(equalTo: widthAnchor).isActive = true }
        setAccessibilityIdentifier("AppointmentLinkedEntries")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// One entry under "Linked Entries": the whole row is the button.
private final class LinkedEntryRow: NSButton {
    private let onOpen: () -> Void

    init(note: Note, onOpen: @escaping () -> Void) {
        self.onOpen = onOpen
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isBordered = false
        title = ""
        target = self
        action = #selector(open)

        let icon = NSImageView(image: .symbol(note.kindSymbol, size: 13, weight: .regular, label: EntryMeta.kindWord(for: note)))
        icon.contentTintColor = .secondaryLabelColor
        icon.widthAnchor.constraint(equalToConstant: 20).isActive = true
        let name = NSTextField.label(note.displayTitle, font: MacType.font(.body), color: .labelColor)
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        name.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let day = NSTextField.label(note.createdAt.formatted(.dateTime.day().month(.abbreviated)),
                                    font: MacType.font(.caption1), color: .secondaryLabelColor)
        day.setContentCompressionResistancePriority(.required, for: .horizontal)
        let chevron = NSImageView(image: .symbol("chevron.right", size: 10, weight: .bold))
        chevron.contentTintColor = .tertiaryLabelColor
        let row = NSStackView.horizontal([icon, name, day, chevron], spacing: Space.s)
        addSubview(row)
        row.pinEdges(to: self, insets: NSEdgeInsets(top: Space.s, left: 0, bottom: Space.s, right: 0))
        heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true

        toolTip = note.displayTitle
        setAccessibilityLabel(EntryMeta.openLabel(for: note))
        setAccessibilityIdentifier("AppointmentLinkedEntry")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc private func open() { onOpen() }

    /// The whole row is the button: its labels take no clicks.
    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }

    override func accessibilityPerformPress() -> Bool {
        onOpen()
        return true
    }
}

/// "Link Entry" of an appointment (its page, its menu): the entries of every kind to link to it
/// (`AppointmentEntryChoice`), the most recently changed first, a search field over their titles; each row with the
/// kind's symbol, the title and the day, and where it is linked already. A double click, or Link (Return) on the
/// chosen row, links it as its Details would (`AppointmentLinks.linkChosen`) and closes the sheet; one linked here
/// already is ticked and cannot be chosen. Without a search, the entries that fit the appointment stand first under
/// "Suggested" with their reason, the others under "Recent" (`AppointmentEntryChoice.suggestions`, as on iOS).
final class AppointmentEntryPickerController: SheetViewController, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let appointment: CalendarAppointment
    private let search = NSSearchField()
    private let table = NSTableView()
    private let empty = NSTextField.label(font: MacType.font(.callout), color: .secondaryLabelColor)
    /// A row of the table: a section's head ("Suggested", "Recent") or an entry, with the reason it is suggested.
    private enum Row {
        case header(String, count: Int?)
        case entry(AppointmentEntryChoice.Candidate, reason: String?)

        var candidate: AppointmentEntryChoice.Candidate? {
            if case .entry(let candidate, _) = self { return candidate }
            return nil
        }
    }

    private var rows: [Row] = []
    /// "Suggested" (`AppointmentEntryChoice.suggestions`): worked out once when the sheet opens, not at each letter.
    private var suggestions: [AppointmentEntryChoice.Suggestion] = []
    private var linkButton: ActionButton!

    init(appointment: CalendarAppointment) {
        self.appointment = appointment
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Link Entry to “\(appointment.title)”")
        width = 480
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func build() {
        search.placeholderString = String(localized: "Search Entries")
        search.delegate = self
        search.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(search)
        let column = NSTableColumn(identifier: .init("entry"))
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .inset
        table.usesAutomaticRowHeights = true
        // "Suggested" and "Recent" scroll with their rows: heads of the sheet, not bars pinned over it.
        table.floatsGroupRows = false
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(chooseClicked)
        table.setAccessibilityLabel(String(localized: "Entries"))
        table.setAccessibilityIdentifier("AppointmentLinkCandidates")
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(scroll)
        stack.addArrangedSubview(empty)
        NSLayoutConstraint.activate([
            search.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.heightAnchor.constraint(equalToConstant: 340),
        ])
        addCancel()
        addSpacer()
        linkButton = addDefault(String(localized: "action.link", defaultValue: "Link", comment: "Verb: turn the mention into a link; not the noun")) { [weak self] in self?.chooseSelected() }
        suggestions = AppointmentLinks.shared.suggestions(for: appointment, among: Library.shared.notes, in: Library.shared.context)
        reload()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(search)
    }

    private func reload() {
        let query = search.stringValue
        let candidates = AppointmentLinks.shared.candidates(for: appointment, query: query, among: Library.shared.notes,
                                                             suggested: suggestions)
        // Sections only without a search and with suggestions; else one list as before.
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !suggestions.isEmpty {
            let recent = AppointmentEntryChoice.recent(candidates, without: suggestions)
            rows = [.header(String(localized: "Suggested"), count: suggestions.count)]
                + suggestions.map { .entry($0.candidate, reason: AppointmentEntryChoice.detail($0)) }
                + (recent.isEmpty ? [] : [.header(String(localized: "Recent"), count: nil)])
                + recent.map { .entry($0, reason: nil) }
        } else {
            rows = candidates.map { .entry($0, reason: nil) }
        }
        table.reloadData()
        empty.stringValue = query.isEmpty ? String(localized: "No entries yet") : String(localized: "No entries found")
        empty.isHidden = !rows.isEmpty
        if let first = rows.firstIndex(where: { $0.candidate?.canChoose == true }) {
            table.selectRowIndexes([first], byExtendingSelection: false)
        }
        updateButton()
    }

    private func updateButton() {
        let row = table.selectedRow
        linkButton.isEnabled = row >= 0 && row < rows.count && rows[row].candidate?.canChoose == true
    }

    func controlTextDidChange(_ obj: Notification) { reload() }

    /// The arrow keys in the search field move through the rows, Return links the chosen one.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
            let step = selector == #selector(NSResponder.moveDown(_:)) ? 1 : -1
            var row = table.selectedRow
            repeat { row += step } while row >= 0 && row < rows.count && rows[row].candidate?.canChoose != true
            if row >= 0, row < rows.count {
                table.selectRowIndexes([row], byExtendingSelection: false)
                table.scrollRowToVisible(row)
            }
            return true
        case #selector(NSResponder.insertNewline(_:)):
            chooseSelected()
            return true
        default:
            return false
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { rows[row].candidate?.canChoose == true }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool { rows[row].candidate == nil }

    func tableViewSelectionDidChange(_ notification: Notification) { updateButton() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard case .entry(let candidate, let reason) = rows[row] else {
            if case .header(let title, let count) = rows[row] { return header(title, count: count) }
            return nil
        }
        let note = candidate.note
        let icon = NSImageView(image: .symbol(note.kindSymbol, size: 13, weight: .regular, label: EntryMeta.kindWord(for: note)))
        icon.contentTintColor = .secondaryLabelColor
        icon.widthAnchor.constraint(equalToConstant: 20).isActive = true
        let title = NSTextField.label(note.displayTitle, font: MacType.font(.body), color: candidate.canChoose ? .labelColor : .secondaryLabelColor, lines: 2)
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let day = note.createdAt.formatted(.dateTime.day().month(.abbreviated))
        // A suggestion's reason may take a second line rather than be cut.
        let detail = NSTextField.label([day, reason ?? AppointmentEntryChoice.detail(candidate.state)].compactMap { $0 }.joined(separator: " · "),
                                       font: MacType.font(.caption1), color: .secondaryLabelColor, lines: reason == nil ? 1 : 2)
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let text = NSStackView.vertical([title, detail], spacing: Space.xxs)
        var views: [NSView] = [icon, text, NSView()]
        if candidate.state == .linkedHere {
            let tick = NSImageView(image: .symbol("checkmark", size: 12, weight: .semibold, label: String(localized: "Linked")))
            tick.contentTintColor = .brandNavy
            views.append(tick)
        }
        let line = NSStackView.horizontal(views, spacing: Space.s, alignment: .top)
        let cell = NSTableCellView()
        cell.addSubview(line)
        line.pinEdges(to: cell, insets: NSEdgeInsets(top: Space.xs, left: Space.xs, bottom: Space.xs, right: Space.xs))
        cell.setAccessibilityLabel([EntryMeta.kindWord(for: note), note.displayTitle, reason ?? AppointmentEntryChoice.detail(candidate.state)]
            .compactMap { $0 }.joined(separator: ", "))
        return cell
    }

    /// A section's head as in the list (`SectionHeaderCell`): small and bold, the count in grey.
    private func header(_ title: String, count: Int?) -> NSView {
        let label = NSTextField.label(title, font: .systemFont(ofSize: NSFont.smallSystemFontSize + 1, weight: .bold), color: .brandNavy)
        var views: [NSView] = [label]
        if let count {
            views.append(NSTextField.label("\(count)", font: .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize + 1, weight: .semibold),
                                           color: .secondaryLabelColor))
        }
        let line = NSStackView.horizontal(views, spacing: 6)
        let cell = NSTableCellView()
        cell.addSubview(line)
        line.pinEdges(to: cell, insets: NSEdgeInsets(top: Space.s, left: Space.xs, bottom: Space.xxs, right: Space.xs))
        cell.setAccessibilityRole(.staticText)
        cell.setAccessibilityLabel(count.map { "\(title), \($0)" } ?? title)
        return cell
    }

    @objc private func chooseClicked() {
        let row = table.clickedRow
        guard row >= 0, row < rows.count, let candidate = rows[row].candidate else { return }
        choose(candidate)
    }

    private func chooseSelected() {
        let row = table.selectedRow
        guard row >= 0, row < rows.count, let candidate = rows[row].candidate else { return }
        choose(candidate)
    }

    private func choose(_ candidate: AppointmentEntryChoice.Candidate) {
        guard candidate.canChoose else { return }
        AppointmentLinks.shared.linkChosen(candidate.note, to: appointment, in: Library.shared.context)
        Library.shared.save()
        dismiss(nil)
    }

    #if DEBUG
    /// The debug driver: types `query` and chooses the row titled `title`; returns the rows offered before.
    func debugChoose(query: String, title: String?) -> [String] {
        search.stringValue = query
        reload()
        table.layoutSubtreeIfNeeded()
        let lines = rows.enumerated().map { index, row -> String in
            let height = " [\(Int(table.rect(ofRow: index).height))]"
            let text = switch row {
            case .header(let title, let count): "## \(title)" + (count.map { " \($0)" } ?? "")
            case .entry(let candidate, let reason):
                "\(EntryMeta.kindWord(for: candidate.note)) | \(candidate.note.displayTitle) | \(reason ?? AppointmentEntryChoice.detail(candidate.state) ?? "-")"
            }
            return text + height
        }
        if let title, let found = rows.compactMap(\.candidate).first(where: { $0.note.displayTitle == title }) { choose(found) }
        return lines
    }
    #endif
}
