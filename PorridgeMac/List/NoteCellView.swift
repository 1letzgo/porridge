import AppKit

/// A note in the middle column: the icon of its kind, title, a preview of two lines and a footer with the date,
/// the site, the length and its state. An entry in the inbox names its suggested bowl at the end of the footer
/// ("✦ Reading"); a click files it there.
/// The cell follows its note: a title typed in the detail shows here at once.
final class NoteCellView: NSTableCellView {
    private var leading: NSLayoutConstraint!
    static let identifier = NSUserInterfaceItemIdentifier("note")

    private let icon = KindIconView()
    /// Today's timeline: the time (a to-do's reminder) in a column before the icon; empty under an appointment.
    /// Today's timeline: the bar between the time and the icon, its place fixed whether the row is moved in or not.
    private let barView = TimelineBarView()
    private let timeLabel = NSTextField.label(font: .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize + 1, weight: .semibold), color: .secondaryLabelColor)
    private let todoBox = TodoCheckboxButton()
    /// Direction 3: the title semibold in navy (done: medium, grey, struck through).
    private let titleLabel = NSTextField.label(font: .systemFont(ofSize: NSFont.systemFontSize + 1, weight: .semibold))
    private let previewLabel = NSTextField.label(font: .systemFont(ofSize: NSFont.systemFontSize), color: .secondaryLabelColor, lines: 2)
    /// What a document is: "Invoice · Telekom · 119,00 € · 2 Mar 2026".
    private let documentLabel = NSTextField.label(font: .systemFont(ofSize: NSFont.systemFontSize, weight: .medium), color: .brandNavy)
    private let footerLabel = NSTextField.label(font: .systemFont(ofSize: NSFont.smallSystemFontSize), color: .secondaryLabelColor)
    private let badge = StateBadge()
    private let thumbnail = NSImageView()
    /// "✦ Bowl": the suggested bowl of an Inbox entry, a click files it (with the one undo toast and ⌘Z).
    private let suggestion = NSButton()
    /// The appointments an Inbox entry's summary suggests, one navy line under the footer ("Training · Sun 3 Jan,
    /// 10:00 – 13:00  2 more"); a click shows them in a popover (`InboxEventsPopover`), without opening the entry.
    private let eventsButton = NSButton()
    /// Under an appointment (`isUnderAppointment`): the kind's symbol without a tile, in the flucht of the appointment's
    /// title, and at the end of the line the time made, the due day or the state (`EntryRowModel.linkedDetail`).
    private let symbolView = NSImageView()
    private let detailLabel = NSTextField.label(font: .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular), color: .secondaryLabelColor)
    /// Under an appointment: the state's symbol in place of the detail, never left out.
    private let detailBadge = StateBadge()
    private var row: NSStackView!
    private var footer: NSStackView!
    private var textStack: NSStackView!
    private var suggestionKey: String?
    private var observing: Observing?
    private(set) var noteID: UUID?
    private var namesBuckets = false
    private var thumbnailFile: String?
    /// The footer's width: that of the text, or, beside a picture, on to the picture's trailing edge and below it.
    private var footerBesideText: NSLayoutConstraint!
    private var footerUnderPicture: [NSLayoutConstraint] = []
    private var hasPicture = false

    /// Ticks a to-do from its box in the row.
    var onToggleDone: ((Note) -> Void)?

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        thumbnail.translatesAutoresizingMaskIntoConstraints = false
        thumbnail.imageScaling = .scaleProportionallyUpOrDown
        thumbnail.wantsLayer = true
        thumbnail.layer?.cornerRadius = 7
        thumbnail.layer?.masksToBounds = true
        thumbnail.setAccessibilityElement(false)
        // Every part gives way before the row would measure wider than its column (`ListRowParts`): the texts first,
        // then the suggested bowl, the state's symbol last.
        badge.setResistance(.init(ListRowParts.stateResistance))
        badge.setContentHuggingPriority(.required, for: .horizontal)
        footerLabel.setContentCompressionResistancePriority(.init(ListRowParts.textResistance), for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.init(ListRowParts.textResistance), for: .horizontal)
        previewLabel.setContentCompressionResistancePriority(.init(ListRowParts.textResistance), for: .horizontal)
        documentLabel.setContentCompressionResistancePriority(.init(ListRowParts.textResistance), for: .horizontal)
        documentLabel.lineBreakMode = .byTruncatingTail
        todoBox.target = self
        todoBox.reservesRing = true
        todoBox.action = #selector(toggleDone)

        suggestion.isBordered = false
        suggestion.target = self
        suggestion.action = #selector(fileSuggested)
        suggestion.imagePosition = .imageLeading
        suggestion.setButtonType(.momentaryChange)
        suggestion.lineBreakMode = .byTruncatingTail
        suggestion.isHidden = true
        suggestion.setAccessibilityIdentifier("SuggestedBowl")
        // In the narrow list (260 pt) a long name is cut off rather than pushing the badge past the edge.
        suggestion.setContentCompressionResistancePriority(.init(ListRowParts.suggestionResistance), for: .horizontal)
        suggestion.widthAnchor.constraint(lessThanOrEqualToConstant: 150).isActive = true
        let footer = NSStackView.horizontal([footerLabel, NSView(), badge, suggestion], spacing: 6)
        self.footer = footer
        footer.setHuggingPriority(.defaultLow, for: .horizontal)
        eventsButton.isBordered = false
        eventsButton.target = self
        eventsButton.action = #selector(showEvents)
        eventsButton.imagePosition = .imageLeading
        eventsButton.setButtonType(.momentaryChange)
        eventsButton.lineBreakMode = .byTruncatingTail
        eventsButton.alignment = .left
        eventsButton.isHidden = true
        eventsButton.toolTip = String(localized: "Show Suggested Appointments")
        eventsButton.setAccessibilityIdentifier("InboxAppointmentSuggestion")
        eventsButton.setContentCompressionResistancePriority(.init(ListRowParts.textResistance), for: .horizontal)
        let text = NSStackView.vertical([titleLabel, documentLabel, previewLabel, footer, eventsButton], spacing: 3)
        textStack = text
        // The text takes the width of the row; the box and the picture keep theirs at the end.
        text.setHuggingPriority(.init(1), for: .horizontal)
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        text.setCustomSpacing(5, after: previewLabel)
        // A to-do keeps the icon of its kind; the box that ticks it stands apart, at the end of the row.
        todoBox.translatesAutoresizingMaskIntoConstraints = false
        timeLabel.isHidden = true
        timeLabel.alignment = .left
        timeLabel.setAccessibilityElement(false)
        symbolView.translatesAutoresizingMaskIntoConstraints = false
        symbolView.isHidden = true
        symbolView.setAccessibilityElement(false)
        detailLabel.isHidden = true
        detailLabel.setContentHuggingPriority(.required, for: .horizontal)
        detailLabel.setContentCompressionResistancePriority(.init(ListRowParts.detailResistance), for: .horizontal)
        detailLabel.setAccessibilityElement(false)
        detailBadge.isHidden = true
        detailBadge.setResistance(.init(ListRowParts.stateResistance))
        detailBadge.setContentHuggingPriority(.required, for: .horizontal)
        detailBadge.setAccessibilityElement(false)
        let row = NSStackView.horizontal([timeLabel, icon, symbolView, text, detailLabel, detailBadge, thumbnail, todoBox], spacing: KindIconView.titleGap, alignment: .top)
        self.row = row
        row.setCustomSpacing(10, after: thumbnail)
        row.setCustomSpacing(Self.linkedSymbolGap, after: symbolView)
        // Today's timeline: room for the bar after the time (`TimelineTrack`).
        row.setCustomSpacing(TimelineBarView.columnGap, after: timeLabel)
        row.distribution = .fill
        addSubview(row)
        leading = row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10)
        NSLayoutConstraint.activate([
            todoBox.widthAnchor.constraint(equalToConstant: Self.boxSide),
            todoBox.heightAnchor.constraint(equalToConstant: Self.boxSide),
            symbolView.widthAnchor.constraint(equalToConstant: Self.linkedSymbolWidth),
            leading,
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9),
            titleLabel.widthAnchor.constraint(lessThanOrEqualTo: text.widthAnchor),
            eventsButton.widthAnchor.constraint(lessThanOrEqualTo: text.widthAnchor),
            previewLabel.widthAnchor.constraint(equalTo: text.widthAnchor),
            documentLabel.widthAnchor.constraint(lessThanOrEqualTo: text.widthAnchor),
            thumbnail.widthAnchor.constraint(equalToConstant: 44),
            thumbnail.heightAnchor.constraint(equalToConstant: 44),
            timeLabel.widthAnchor.constraint(equalToConstant: TimelineSlot.columnWidth),
        ])
        // The status ends at the row's trailing edge in every row, also under a picture.
        footerBesideText = footer.widthAnchor.constraint(equalTo: text.widthAnchor)
        footerBesideText.isActive = true
        footerUnderPicture = [
            footer.trailingAnchor.constraint(equalTo: thumbnail.trailingAnchor),
            footer.topAnchor.constraint(greaterThanOrEqualTo: thumbnail.bottomAnchor, constant: 3),
        ]
        textField = titleLabel
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        #if DEBUG
        LayoutWatch.layout(self)
        #endif
        // The preview's two lines: measured at the width the row really has.
        fitWrappingLabels([previewLabel])
        // Under an appointment the time or the due day stands only where the whole title fits beside it; the state's
        // symbol (`detailBadge`) always stands, the title gives way to it. Decided in its row at its column's width only
        // (`rowPlacement`), as the appointment's line.
        if isUnderAppointment, !detailLabel.stringValue.isEmpty, decidesAtColumnWidth() {
            let room = textStack.frame.width + (detailLabel.isHidden ? 0 : detailLabel.frame.width + row.spacing)
            let detail = detailLabel.intrinsicContentSize.width + row.spacing
            let fits = titleLabel.intrinsicContentSize.width + detail <= room
            if detailLabel.isHidden == fits {
                detailLabel.isHidden = !fits
                needsLayout = true
            }
        }
    }

    /// Shows the note and follows it until another one is shown.
    /// `namesBuckets`: the row names its bowls in place of the date (a list that mixes bowls, the to-dos folder).
    /// The to-do's box at the end of the row, as wide as the appointment's ⋯ button so the boxes of the entries under
    /// it stand in the middle of that button (`AppointmentCellView`).
    static let boxSide: CGFloat = 34
    /// Under an appointment: the symbol's column and the gap to the title (the iPhone's `LinkedEntryLayout`, for the
    /// Mac's smaller text).
    static let linkedSymbolWidth: CGFloat = 16
    static let linkedSymbolGap: CGFloat = 7

    /// Under the appointment it is linked to (Today, a bowl; owner, 2026-11-30: chose proposal A): one line, the kind's
    /// symbol where the appointment's title starts (the row moved in by the tile and its gap, `KindIconView.titleLeading`),
    /// no preview or footer, the detail at the end. Set before `show`.
    var isUnderAppointment = false {
        didSet {
            leading.constant = 10 + (isUnderAppointment ? KindIconView.titleLeading : 0)
            row.alignment = isUnderAppointment ? .centerY : .top
            symbolView.isHidden = !isUnderAppointment
            detailLabel.isHidden = !isUnderAppointment
            if !isUnderAppointment { detailBadge.isHidden = true }
            footer.isHidden = isUnderAppointment
            placeFooter()
            icon.isHidden = isUnderAppointment
        }
    }

    /// A row of Today's timeline: the time column (nil: none, every other list).
    var slot: TimelineSlot? {
        didSet {
            timeLabel.isHidden = slot == nil
            timeLabel.stringValue = slot?.time ?? ""
            if slot?.bar != nil, barView.superview == nil { barView.place(in: self) }
            barView.bar = slot?.bar
        }
    }

    /// A row of a bowl's To-dos agenda (nil: every other list): the kind's icon as in every list, the footer's due day only
    /// where the block's head does not say it (Overdue, Later). Set before `show`.
    var agenda: AgendaSlot?

    /// `showsSuggestions`: the Inbox's list (how long it waits, "✦ Bowl").
    func show(_ note: Note, buckets: [NoteFolder], showsSuggestions: Bool, namesBuckets: Bool = false) {
        self.namesBuckets = namesBuckets
        noteID = note.id
        observing?.cancel()
        observing = Observing { [weak self, weak note] in
            guard let self, let note, !note.isGoneForGood else { return }
            self.render(note, buckets: buckets, showsSuggestions: showsSuggestions)
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        observing?.cancel()
        observing = nil
        noteID = nil
    }

    private func render(_ note: Note, buckets: [NoteFolder], showsSuggestions: Bool) {
        let processing = Library.shared.processing
        let isTodo = TodoBridge.isTodo(note)
        icon.symbol = NoteKindStyle.symbol(for: note)
        icon.tint = NoteKindStyle.tint(for: note)
        icon.isPinned = note.isPinned
        todoBox.isHidden = !isTodo
        if isTodo {
            todoBox.isDone = TodoBridge.isDone(note)
            // The ring of the subtasks ticked (an open to-do with subtasks).
            todoBox.progress = note.todoProgress
            todoBox.isEnabled = !note.isDeleted && !BowlSharing.shared.isReadOnly(note)
        }
        // A done to-do is struck through and grey.
        let done = isTodo && TodoBridge.isDone(note)
        let titleStyle = NSMutableParagraphStyle()
        titleStyle.lineBreakMode = .byTruncatingTail
        let titleFont = NSFont.systemFont(ofSize: NSFont.systemFontSize + 1, weight: done ? .medium : .semibold)
        let title = NSMutableAttributedString(string: note.displayTitle, attributes: [
            .paragraphStyle: titleStyle,
            .font: titleFont,
            .foregroundColor: done ? NSColor.secondaryLabelColor : NSColor.brandNavy,
            .strikethroughStyle: done ? NSUnderlineStyle.single.rawValue : 0,
        ])
        // A priority: "!!!", "!!" or "!" before the title in navy (red is late, orange links), grey once done.
        if isTodo, let priority = note.todoPriority {
            title.insert(NSAttributedString(string: priority.marks + " ", attributes: [
                .paragraphStyle: titleStyle,
                .font: NSFontManager.shared.convert(titleFont, toHaveTrait: .boldFontMask),
                .foregroundColor: done ? NSColor.secondaryLabelColor : NSColor.brandNavy,
            ]), at: 0)
        }
        titleLabel.attributedStringValue = title
        let document = note.isDocument ? note.documentInfo.flatMap { $0.isEmpty ? nil : $0.line } : nil
        documentLabel.stringValue = document ?? ""
        documentLabel.isHidden = document == nil
        let preview = isUnderAppointment ? "" : note.preview
        previewLabel.stringValue = preview
        previewLabel.isHidden = preview.isEmpty
        if isUnderAppointment { documentLabel.isHidden = true }
        previewLabel.maximumNumberOfLines = document == nil ? 2 : 1
        let names = bucketNames(note)
        let model = EntryRowModel.current(note, bucketNames: names, showsInboxAge: showsSuggestions,
                                          agenda: agenda.map { .init(showsDueDay: $0.showsDueDay) },
                                          stage: processing.stages[note.id], style: .mac)
        footerLabel.attributedStringValue = footer(model)
        badge.show(model.badge)

        // Under an appointment: the state's symbol when there is one (it keeps its place), else the time made or the
        // due day.
        var detail = ""
        if isUnderAppointment {
            symbolView.image = .symbol(NoteKindStyle.symbol(for: note), size: 13, weight: .semibold)
            symbolView.contentTintColor = NoteKindStyle.tint(for: note).readable
            if model.badge == nil, let part = EntryRowModel.linkedDetail(note) {
                detail = part.text
                detailLabel.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: part.isBold ? .semibold : .regular)
                detailLabel.textColor = part.tone == .task ? .brandTaskStrongText : .tone(part.tone)
            }
        }
        detailBadge.show(isUnderAppointment ? model.badge : nil)
        detailLabel.stringValue = detail
        detailLabel.isHidden = !isUnderAppointment || detail.isEmpty

        // The first picture or PDF of the note, small (not under an appointment).
        let attachment = note.attachmentsData == nil || isUnderAppointment ? nil : note.attachments.first { $0.kind != .file }
        thumbnail.isHidden = attachment == nil
        hasPicture = attachment != nil
        placeFooter()
        if let attachment, attachment.fileName != thumbnailFile {
            thumbnailFile = attachment.fileName
            thumbnail.image = nil
            if let cached = Thumbnails.cached(attachment, maxPixels: 120) {
                thumbnail.image = NSImage(cgImage: cached, size: .zero)
            } else {
                let id = note.id
                Task { @MainActor [weak self] in
                    let image = await Thumbnails.load(attachment, maxPixels: 120)
                    guard let self, self.noteID == id, let image else { return }
                    self.thumbnail.image = NSImage(cgImage: image, size: .zero)
                }
            }
        } else if attachment == nil {
            thumbnailFile = nil
        }

        // The bowl suggested for an inbox entry, as one violet word at the end of the footer.
        let suggested = showsSuggestions ? EntryMeta.suggestion(for: note, bowls: buckets) : nil
        suggestionKey = suggested.map(Projects.key)
        suggestion.isHidden = suggested == nil
        if let suggested {
            let color = NSColor.brandProject.readable
            let font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
            suggestion.image = .symbol("sparkles", size: font.pointSize, weight: .semibold).tinted(color)
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            suggestion.attributedTitle = NSAttributedString(string: suggested.name, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph])
            suggestion.toolTip = String(localized: "File into “\(suggested.name)”")
            suggestion.setAccessibilityLabel(String(localized: "File into \(suggested.name)"))
        }

        // The appointments its summary suggests (the Inbox only; not in a bowl shared with me to view only).
        let events = showsSuggestions && !isUnderAppointment && EntryAction.canFile(note) ? note.pendingEventSuggestions : []
        eventsButton.isHidden = events.isEmpty
        if let line = SummaryEvents.inboxLine(events) {
            let font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
            let color = NSColor.brandNavy.readable
            eventsButton.image = .symbol("calendar.badge.plus", size: font.pointSize, weight: .semibold).tinted(color)
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            let title = NSMutableAttributedString(string: line.text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph])
            if let more = line.more {
                title.append(NSAttributedString(string: "  " + more, attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: paragraph]))
            }
            eventsButton.attributedTitle = title
            eventsButton.setAccessibilityLabel(SummaryEvents.inboxSpoken(events))
        }

        let said = isUnderAppointment ? (isTodo ? "" : model.badge?.text ?? detail) : footerLabel.stringValue
        setAccessibilityLabel([isTodo ? (done ? String(localized: "Done To-do") : String(localized: "To-do", comment: "Kind of entry")) : NoteKindStyle.name(for: note), note.todoPriority?.accessibilityLabel ?? "", note.displayTitle, preview, TodoBridge.dueAccessibility(of: note), said].filter { !$0.isEmpty }.joined(separator: ", "))
    }

    /// The footer beside the text or under the picture; none while it is hidden (under an appointment): a hidden footer
    /// held to the text's width kept the text as wide as its state ("Summarized"), and the row measured 322 pt in a
    /// 252 pt column.
    private func placeFooter() {
        let beside = !footer.isHidden && !hasPicture
        let under = !footer.isHidden && hasPicture
        if !beside { footerBesideText.isActive = false }
        if !under { NSLayoutConstraint.deactivate(footerUnderPicture) }
        if beside { footerBesideText.isActive = true }
        if under { NSLayoutConstraint.activate(footerUnderPicture) }
    }

    /// The footer's parts (`EntryRowModel`) as one line, " · " between them, each colored by its tone.
    private func footer(_ model: EntryRowModel) -> NSAttributedString {
        let font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        let result = NSMutableAttributedString()
        for part in model.parts {
            if result.length > 0 { result.append(NSAttributedString(string: " · ", attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor])) }
            let color = NSColor.tone(part.tone)
            let partFont = part.isBold ? NSFont.systemFont(ofSize: font.pointSize, weight: .semibold) : font
            // Direction 3: a bowl as a violet dot and its name, medium.
            if part.role == .bowls, part.symbol == nil || part.symbol?.hasPrefix("folder") == true {
                result.append(NSAttributedString(string: "● ", attributes: [.font: NSFont.systemFont(ofSize: 7), .foregroundColor: NSColor.brandProject, .baselineOffset: 1.5]))
                result.append(NSAttributedString(string: part.text, attributes: [.font: NSFont.systemFont(ofSize: font.pointSize, weight: .medium), .foregroundColor: color]))
                continue
            }
            if let symbol = part.symbol {
                let attachment = NSTextAttachment()
                let image = NSImage.symbol(symbol, size: font.pointSize, weight: part.isBold ? .semibold : .regular).tinted(color)
                attachment.image = image
                attachment.bounds = NSRect(x: 0, y: -2, width: image.size.width, height: image.size.height)
                result.append(NSAttributedString(attachment: attachment))
                result.append(NSAttributedString(string: " ", attributes: [.font: partFont]))
            }
            result.append(NSAttributedString(string: part.text, attributes: [.font: partFont, .foregroundColor: color]))
        }
        // One line, cut at the end (an attributed text would wrap by default).
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        result.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: result.length))
        return result
    }

    private func bucketNames(_ note: Note) -> [String] {
        guard namesBuckets else { return [] }
        return note.projectIDs.compactMap { Library.shared.project(key: $0)?.name }
    }

    @objc private func fileSuggested() {
        guard let id = noteID, let note = Library.shared.note(id), let key = suggestionKey else { return }
        Undoable.move([note], toBowl: key, named: Library.shared.project(key: key)?.name, in: Library.shared.context)
    }

    @objc private func showEvents() {
        guard let id = noteID, let note = Library.shared.note(id) else { return }
        InboxEventsPopover.shared.show(note, from: eventsButton)
    }

    @objc private func toggleDone() {
        guard let id = noteID, let note = Library.shared.note(id) else { return }
        onToggleDone?(note)
    }
}

/// The round box of a to-do, in the list and the detail: green and ticked when done. In a list row (`reservesRing`)
/// an open to-do with subtasks has a thin ring around it, the share of them ticked from twelve o'clock clockwise.
final class TodoCheckboxButton: NSButton {
    var isDone = false { didSet { needsDisplay = true; updateAccessibility() } }
    var isPinned = false { didSet { needsDisplay = true } }
    /// The subtasks of the to-do (the ring); nil or none: no ring.
    var progress: Todos.Progress? { didSet { if progress != oldValue { needsDisplay = true; updateAccessibility() } } }
    /// The box is drawn 4 pt smaller than the button on each side, leaving room for the ring (the list's rows).
    var reservesRing = false { didSet { needsDisplay = true } }

    init() {
        super.init(frame: .zero)
        isBordered = false
        title = ""
        setButtonType(.momentaryChange)
        updateAccessibility()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The progress the ring shows: an open to-do with subtasks.
    private var ring: Todos.Progress? {
        guard !isDone, let progress, progress.total > 0 else { return nil }
        return progress
    }

    private func updateAccessibility() {
        setAccessibilityRole(.checkBox)
        let state = isDone ? String(localized: "state.done", defaultValue: "Done", comment: "State of a to-do or a change, and the button that marks a to-do as done; not the button that closes a sheet") : String(localized: "Not Done")
        let subtasks = ring.map { ", " + String(localized: "\($0.done) of \($0.total) subtasks done") } ?? ""
        setAccessibilityLabel(state + subtasks)
        setAccessibilityValue(isDone ? 1 : 0)
        toolTip = isDone ? String(localized: "Mark as Not Done") : String(localized: "Mark as Done")
    }

    override var intrinsicContentSize: NSSize { NSSize(width: 22, height: 22) }

    override func draw(_ dirtyRect: NSRect) {
        let side = min(bounds.width, bounds.height) - (reservesRing ? 8 : 4)
        let rect = NSRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2, width: side, height: side)
        let path = NSBezierPath(roundedRect: rect, xRadius: side * 0.28, yRadius: side * 0.28)
        let alpha: CGFloat = isEnabled ? 1 : 0.5
        if isDone {
            NSColor.brandTask.withAlphaComponent(alpha).setFill()
            path.fill()
            let check = NSImage.symbol("checkmark", size: side * 0.55, weight: .bold).tinted(NSColor.brandOnFill.withAlphaComponent(alpha))
            check.draw(in: NSRect(x: rect.midX - check.size.width / 2, y: rect.midY - check.size.height / 2, width: check.size.width, height: check.size.height))
        } else {
            NSColor.brandTask.withAlphaComponent((isHighlighted ? 0.3 : 0.08) * alpha).setFill()
            path.fill()
            NSColor.brandTaskText.withAlphaComponent(alpha).setStroke()
            path.lineWidth = 1.6
            path.stroke()
        }
        if reservesRing, let ring {
            drawRing(ring.fraction, around: rect, alpha: alpha)
        }
        if isPinned {
            let dot = NSRect(x: rect.maxX - 5, y: rect.maxY - 5, width: 9, height: 9)
            NSColor.brandNavy.setFill()
            NSBezierPath(ovalIn: dot).fill()
        }
    }

    /// The ring 3 pt outside the box: a faint track, and over it the share ticked, from the middle of the top edge
    /// clockwise (a dash as long as the share of the outline).
    private func drawRing(_ fraction: Double, around box: NSRect, alpha: CGFloat) {
        let outer = box.insetBy(dx: -3, dy: -3)
        let r = box.width * 0.28 + 3
        let top = isFlipped ? outer.minY : outer.maxY
        let bottom = isFlipped ? outer.maxY : outer.minY
        let path = CGMutablePath()
        path.move(to: CGPoint(x: outer.midX, y: top))
        path.addArc(tangent1End: CGPoint(x: outer.maxX, y: top), tangent2End: CGPoint(x: outer.maxX, y: bottom), radius: r)
        path.addArc(tangent1End: CGPoint(x: outer.maxX, y: bottom), tangent2End: CGPoint(x: outer.minX, y: bottom), radius: r)
        path.addArc(tangent1End: CGPoint(x: outer.minX, y: bottom), tangent2End: CGPoint(x: outer.minX, y: top), radius: r)
        path.addArc(tangent1End: CGPoint(x: outer.minX, y: top), tangent2End: CGPoint(x: outer.midX, y: top), radius: r)
        path.closeSubpath()
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.setLineWidth(1.5)
        context.addPath(path)
        context.setStrokeColor(NSColor.brandTask.withAlphaComponent(0.25 * alpha).cgColor)
        context.strokePath()
        if fraction > 0 {
            let length = 2 * (outer.width - 2 * r) + 2 * (outer.height - 2 * r) + 2 * .pi * r
            context.addPath(path)
            context.setLineCap(.round)
            context.setLineDash(phase: 0, lengths: [length * fraction, length * 2])
            context.setStrokeColor(NSColor.brandTaskText.withAlphaComponent(alpha).cgColor)
            context.strokePath()
        }
        context.restoreGState()
    }
}

private extension StateBadge {
    /// The row's state (`EntryRowModel.Badge`) as its symbol; nil hides it.
    func show(_ state: EntryRowModel.Badge?) {
        guard let state else { return show(nil as String?) }
        show(state.text, color: state.color, spinning: state.isSpinning, symbol: state.symbol, count: state.count)
    }
}

private extension EntryRowModel.Badge {
    /// The Mac's colors of the state (the iPhone's differ: "Summarized" is the accent color there; `NoteRow`).
    var color: NSColor {
        switch kind {
        case .processing: .controlAccentColor
        case .failed: .brandDangerText
        case .waiting: .secondaryLabelColor
        case .suggestedTodos: .brandTaskText
        case .summarized: .brandSkyText
        }
    }
}
