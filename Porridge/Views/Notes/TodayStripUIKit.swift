import os
import QuartzCore
import UIKit
import UIKit.UIGestureRecognizerSubclass

// MARK: - The week strip in UIKit (iPhone, iPad)

/// What the strip shows; handed over by `DayStripView` whenever SwiftUI draws Today again (never while the strip moves).
struct DayStripModel {
    /// The dots and rings of every day (`DayStrip.index`).
    var index: DayStrip.Index
    /// The day Today shows (its start).
    var shown: Date
    var now: Date
    /// Counts the presses on Today: each change is a command to go back to the week of the day shown.
    var returns: Int
    /// The day a dragged to-do is over ("2026-12-03"), lit up in sky.
    var targetedKey: String?
    /// iPad: the strip is a row of Today's list, whose catcher takes drops for it (`DayDragState.placeProviders`).
    var reportsDropPlaces: Bool
}

/// The week strip under Today's bar as a paging `UICollectionView` (owner, 2026-11-30, from the iPhone 17 Pro Max:
/// "Springt nicht zurück. Das Scrollen ist immer noch ruckelig"; two rounds of SwiftUI fixes had not helped there). One
/// item is one week across the whole width, pages are weeks from a fixed anchor day (two years each way,
/// `DayStrip.pages`), the system pages them (its threshold, its flick). The weeks are drawn in plain UIKit
/// (`DayStripWeekCell`): nothing in SwiftUI is evaluated or written while the strip moves. What it shows comes in with
/// `apply(_:)`; only the cells in sight are configured again.
///
/// Pulled down (on the strip or its grabber) the week grows into its month (owner, 2026-12-04: "Today, kalenderleiste
/// soll zur monatsandicht herunter gezogen werden können"): the height follows the finger (`expansion`, 0 the week, 1
/// the month), the week's row stays under it while the weeks before it open above and those after it below, and the
/// release snaps to week or month by where it is and how fast it went (`DayStrip.snapsOpen`). The month pages sideways
/// a month at a time (`monthPager`, made at the first opening). A tap on the grabber opens or closes; a day tapped in
/// the month shows it and the month stays open. With Reduce Motion the change is a cross-fade.
final class DayStripUIView: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    /// A tap on a day.
    var onPick: (Date) -> Void = { _ in }
    /// The strip's height changed while it opens or closes (SwiftUI gives it that height, `DayStripView`).
    var onHeight: (CGFloat) -> Void = { _ in }

    private let layout = UICollectionViewFlowLayout()
    private lazy var collectionView = DayStripCollectionView(frame: .zero, collectionViewLayout: layout)
    private var model: DayStripModel?
    /// The day the pages count from: page 0 is its week (five days: from the day before it).
    private var anchor = Calendar.current.startOfDay(for: Date())
    /// Below 300 pt five days around the day shown instead of the week.
    private var isNarrow = false
    /// The presses on Today already carried out.
    private var seenReturns = 0
    /// The page the strip rests on (or was last sent to).
    private var restPage = 0
    /// The width the pages were laid out for (the height changes while the month opens; the pages do not).
    private var laidOutWidth: CGFloat = 0
    /// The steps of the warm-up still to come, one per pass of the run loop with the strip at rest (`warmUp`); nil
    /// before it began.
    private var warmUpSteps: [WarmUpStep]?
    private let haptics = UISelectionFeedbackGenerator()
    /// "MON" by weekday (1: Sunday), as `DayStrip.weekday` writes it, kept for every week after (`weekdayText`).
    private var weekdayTexts: [Int: String] = [:]
    #if DEBUG
    private var frames: DayStripFrameCounter?
    #endif

    // The month view.
    /// 0: the week, 1: the month, in between while it opens or closes.
    private(set) var expansion: CGFloat = 0
    /// The month view rests open.
    private(set) var isOpen = false
    private let monthLayout = UICollectionViewFlowLayout()
    /// The months, made at the first opening.
    private var monthPager: DayStripCollectionView?
    /// Clips the month to the strip's height while it opens.
    private let monthClip = UIView()
    private let grabber = DayStripGrabber()
    private let verticalPan = UIPanGestureRecognizer()
    private lazy var panDelegate = DayStripPanDelegate(strip: self)
    /// The month of month page 0 (its first day).
    private var monthAnchor = DayStrip.monthStart(of: Date())
    private var monthRestPage = 0
    /// Where the month opened from: pushed up on that month with no other day picked, the strip goes back to that week;
    /// otherwise onto the week then active (`DayStrip.activeWeek`).
    private var opening: DayStrip.MonthOpening?
    /// The month's row that the week's row becomes while it opens or closes.
    private var unfoldRow = 0
    /// The rows of the month in sight, between two months' while it is paged (the open strip's height follows them,
    /// owner, 2026-12-04: "Es wird eine Woche zu viel angezeigt").
    private var monthRowsInSight = CGFloat(DayStrip.monthRows)
    private var panStartExpansion: CGFloat = 0
    private var spring: DayStripSpring?

    override init(frame: CGRect) {
        super.init(frame: frame)
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        layout.sectionInset = .zero
        collectionView.backgroundColor = .clear
        collectionView.isPagingEnabled = true
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.showsVerticalScrollIndicator = false
        collectionView.decelerationRate = .fast
        collectionView.scrollsToTop = false
        collectionView.isDirectionalLockEnabled = true
        collectionView.alwaysBounceVertical = false
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.isPrefetchingEnabled = false
        collectionView.clipsToBounds = true
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(DayStripWeekCell.self, forCellWithReuseIdentifier: DayStripWeekCell.reuseID)
        let stamp = DayStripTouchStamp()
        stamp.cancelsTouchesInView = false
        stamp.delaysTouchesBegan = false
        stamp.delaysTouchesEnded = false
        collectionView.addGestureRecognizer(stamp)
        collectionView.accessibilityIdentifier = "TodayDayStrip"
        collectionView.accessibilityLabel = String(localized: "Week")
        addSubview(collectionView)
        monthClip.clipsToBounds = true
        monthClip.alpha = 0
        monthClip.isHidden = true
        monthClip.accessibilityElementsHidden = true
        addSubview(monthClip)
        grabber.addTarget(self, action: #selector(grabberTapped), for: .touchUpInside)
        grabber.accessibilityIdentifier = "TodayStripGrabber"
        grabber.accessibilityLabel = String(localized: "Show Month")
        addSubview(grabber)
        verticalPan.addTarget(self, action: #selector(panned(_:)))
        verticalPan.delegate = panDelegate
        addGestureRecognizer(verticalPan)
        clipsToBounds = true
        accessibilityContainerType = .semanticGroup
        let center = NotificationCenter.default
        for name in [NSLocale.currentLocaleDidChangeNotification, .NSSystemTimeZoneDidChange] {
            center.addObserver(self, selector: #selector(languageOrZoneChanged), name: name, object: nil)
        }
    }

    /// Another language or time zone: the weekdays are written again.
    @objc private func languageOrZoneChanged() {
        weekdayTexts = [:]
        configureVisibleCells()
    }

    /// The weekday of a day as the strip writes it ("MON"), written once per weekday: the date formatter took 2 to 14 ms
    /// at the first day of a week now and then, also in the middle of a drag (measured in the simulator; owner,
    /// 2026-11-30, from the iPhone 17 Pro Max: "Direkt zum starten ist das Scrollen in der Wochenmitte noch Hackelig").
    fileprivate func weekdayText(_ date: Date) -> String {
        let weekday = Calendar.current.component(.weekday, from: date)
        if let known = weekdayTexts[weekday] { return known }
        let text = DayStrip.weekday(date)
        weekdayTexts[weekday] = text
        return text
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// As high as a week: the weekday, a 44 pt box, the dots, 2 pt above and below, 6 pt under it (8 pt lower since the
    /// weekend has no wash, owner, 2026-11-30: "Wochenenden ohne Extra Kasten um die tage"). The mark with its ring of
    /// what is done sits in the middle of it (`DayStripDayView.layoutSubviews`).
    static var height: CGFloat {
        DayStripDayView.edgeRoom + DayStripDayView.weekdayFont.lineHeight + 3 + DayStripDayView.circleBox + 3 + 5
            + DayStripDayView.edgeRoom + 6
    }

    /// The grabber's band under the week or the month.
    static let grabberHeight: CGFloat = 14
    /// The month's head: its name and year, then the weekdays.
    static let monthTitleHeight: CGFloat = 34
    static let monthWeekdaysHeight: CGFloat = 18
    /// A week of the month: the number's mark, its ring and the dots, with 4 pt above and below them, so a day's ring
    /// keeps clear of the dots of the week above (50 before: the ring of the day shown touched them).
    static let monthRowHeight: CGFloat = 58

    /// Room under the month's last week (besides the 4 pt of its row) on the pale blue surface (direction 3), so its dots have air
    /// below, as above the month's name.
    static let monthBottom: CGFloat = 8

    /// The month view as high as its head, its weeks (4 to 6, between two counts while paged) and `monthBottom` below.
    static func monthHeight(rows: CGFloat) -> CGFloat {
        monthTitleHeight + monthWeekdaysHeight + rows * monthRowHeight + monthBottom
    }

    /// The month view of the most weeks (the month pages are this high; the strip shows as much of it as the month has).
    static var monthHeight: CGFloat { monthHeight(rows: CGFloat(DayStrip.monthRows)) }

    /// The strip with the week and the grabber, as it starts.
    static var collapsedHeight: CGFloat { height + grabberHeight }

    /// The strip's height at an opening of `expansion` (0: the week, 1: the month of `rows` weeks), the grabber included.
    static func height(at expansion: CGFloat, rows: CGFloat) -> CGFloat {
        height + (monthHeight(rows: rows) - height) * expansion + grabberHeight
    }

    /// The strip's height now.
    var currentHeight: CGFloat { Self.height(at: expansion, rows: monthRowsInSight) }

    /// The middle of the numbers of a month's row, from the top of the month view.
    static func monthNumberCenter(row: Int) -> CGFloat {
        monthTitleHeight + monthWeekdaysHeight + CGFloat(row) * monthRowHeight
            + DayStripDayView.numberCenter(height: monthRowHeight, style: .month)
    }

    /// The middle of the week's numbers, from the top of the strip.
    static var weekNumberCenter: CGFloat {
        DayStripDayView.numberCenter(height: height - 6, style: .week)
    }

    // MARK: What it shows

    func apply(_ new: DayStripModel) {
        let calendar = Calendar.current
        guard let old = model else {
            model = new
            anchor = calendar.startOfDay(for: new.shown)
            seenReturns = new.returns
            restPage = 0
            setNeedsLayout()
            return
        }
        model = new
        let drawn = old.index != new.index || !calendar.isDate(old.shown, inSameDayAs: new.shown)
            || !calendar.isDate(old.now, inSameDayAs: new.now) || old.targetedKey != new.targetedKey
        if drawn {
            configureVisibleCells()
            configureVisibleMonthCells()
        }
        if new.returns != seenReturns {
            // A press on Today: always, whatever the strip thinks it shows and whatever it is doing; an open month
            // closes onto the week of the day shown (today).
            seenReturns = new.returns
            show(new.shown, command: true)
            if expansion > 0 || spring != nil {
                // After SwiftUI's update: closing sets the strip's height.
                let shown = new.shown
                DispatchQueue.main.async { [weak self] in self?.closeForToday(shown) }
            }
        } else if !calendar.isDate(old.shown, inSameDayAs: new.shown) {
            show(new.shown, command: false)
            // The month open: a day of the month before or after brings its month into sight.
            if expansion > 0, !DayStrip.isDay(new.shown, inMonthOf: monthInSight) { showMonth(of: new.shown) }
        }
        if old.reportsDropPlaces != new.reportsDropPlaces { updateDropPlaces() }
    }

    /// The week of `day` into sight: a week or two away sliding, further (or with Reduce Motion) at once. Five days
    /// stand around the day shown: they start again from it. `command`: a press on Today; a drag or a glide going on is
    /// stopped first, and the strip is put on the page even when it seems to be there.
    private func show(_ day: Date, command: Bool) {
        let target = DayStrip.weeks(from: anchor, to: day)
        guard !isNarrow, DayStrip.clampedPage(target) == target, laidOutWidth > 0 else {
            if command { StripLog.returned(from: weekKey(currentPage), to: Todos.dueKey(day), animated: false) }
            return rebase(on: day)
        }
        if command, collectionView.isTracking || collectionView.isDragging || collectionView.isDecelerating {
            // The finger lets go of the strip and its glide stops where it is.
            collectionView.panGestureRecognizer.isEnabled = false
            collectionView.panGestureRecognizer.isEnabled = true
            collectionView.setContentOffset(collectionView.contentOffset, animated: false)
            #if DEBUG
            finishFrameCount()
            #endif
            StripDiagnostics.shared.dragRested()
            DayStripMotion.shared.ended()
        }
        let current = currentPage
        let move = DayStrip.move(from: current, to: target, reduceMotion: UIAccessibility.isReduceMotionEnabled)
        let animated = move == .slide && window != nil
        if command { StripLog.returned(from: weekKey(current), to: weekKey(target), animated: animated) }
        restPage = target
        collectionView.setContentOffset(offset(for: target), animated: animated)
    }

    /// The pages count from `day` again, its week in sight.
    private func rebase(on day: Date) {
        anchor = Calendar.current.startOfDay(for: day)
        restPage = 0
        collectionView.reloadData()
        guard laidOutWidth > 0 else { return }
        collectionView.layoutIfNeeded()
        collectionView.setContentOffset(offset(for: 0), animated: false)
    }

    /// VoiceOver's Previous Week / Next Week.
    fileprivate func step(_ weeks: Int) {
        let next = DayStrip.clampedPage(restPage + weeks)
        restPage = next
        collectionView.setContentOffset(offset(for: next), animated: !UIAccessibility.isReduceMotionEnabled)
        UIAccessibility.post(notification: .pageScrolled, argument: nil)
    }

    // MARK: Layout

    /// The grabber's touch reaches 30 pt up into the strip (44 pt in all), but there a day's mark and its ring still
    /// take the tap: only the room under the marks (the dots, the gaps) opens or closes.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        guard hit === grabber, point.y < grabber.frame.minY else { return hit }
        let content: UIView = monthClip.isUserInteractionEnabled && !monthClip.isHidden ? monthClip : collectionView
        guard let day = content.hitTest(convert(point, to: content), with: event) as? DayStripDayView else { return hit }
        let mark = DayStripDayView.markRect(in: day.bounds, style: day.style)
            .insetBy(dx: -DayStripDayView.ringOutset, dy: -DayStripDayView.ringOutset)
        return mark.contains(day.convert(point, from: self)) ? day : hit
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width
        guard width > 0, bounds.height > 0 else { return }
        // The week keeps its height; only the month's opening changes with the strip's (`layoutExpansion`).
        layoutExpansion()
        guard width != laidOutWidth else { return }
        let narrow = width < DayStrip.fiveDayWidth
        let page = narrow != isNarrow ? 0 : restPage
        if narrow != isNarrow, let model {
            anchor = Calendar.current.startOfDay(for: model.shown)
        }
        isNarrow = narrow
        laidOutWidth = width
        restPage = page
        layout.invalidateLayout()
        collectionView.reloadData()
        // Put on its week before the cells are made: only that week is built (not the first page's as well).
        collectionView.contentOffset = offset(for: page)
        collectionView.layoutIfNeeded()
        if let monthPager {
            monthLayout.invalidateLayout()
            monthPager.reloadData()
            monthPager.contentOffset = monthOffset(for: monthRestPage)
            monthPager.layoutIfNeeded()
        }
        StripDiagnostics.shared.mark("strip_first_layout")
        warmUp()
    }

    /// What the first drags after a start did for the first time, done before with the strip at rest, one step per pass
    /// of the run loop (a few milliseconds each), never during a drag (owner, 2026-11-30, from the iPhone 17 Pro Max:
    /// "Direkt zum starten ist das Scrollen in der Wochenmitte noch Hackelig"; measured in the simulator).
    private enum WarmUpStep {
        /// The week before the one in sight, in the second cell: the first reuse of a week cell and the first week
        /// configured again (other days, labels, dots) cost 5 to 43 ms in the first drag back.
        case previousWeek
        /// The next week back in the second cell: the first drag forward finds it ready, and the first drag back
        /// configures a week already seen once.
        case nextWeek
        /// The haptic engine woken: its first `prepare()` at the start of a drag cost up to 3.5 ms.
        case haptics
    }

    /// A drag shows two weeks at once, and the second needs a cell of its own: made here, once, with the strip at rest
    /// (half a page on, both weeks built and configured, then back), so it waits in the reuse queue and a drag only takes
    /// it (owner, 2026-11-30, from the iPhone 17 Pro Max: "Die ersten 2-4 Wochen lädt er merklich noch": every first drag
    /// built a week cell, seven days with their layers, in its first frames). From then on the strip pages with the same
    /// two cells. The rest of what a first drag did for the first time follows in the next passes (`WarmUpStep`).
    private func warmUp() {
        guard warmUpSteps == nil, laidOutWidth > 0, window != nil else { return }
        warmUpSteps = [.previousWeek, .nextWeek, .haptics]
        peek(restPage < (DayStrip.pages.last ?? 0) ? 1 : -1)
        scheduleWarmUp()
    }

    private func scheduleWarmUp() {
        guard warmUpSteps?.isEmpty == false else { return }
        DispatchQueue.main.async { [weak self] in self?.warmUpStep() }
    }

    /// The next step, if the strip rests; while it moves the steps wait until it came to rest (`cameToRest`).
    private func warmUpStep() {
        guard var steps = warmUpSteps, let step = steps.first, isAtRest, window != nil else { return }
        steps.removeFirst()
        warmUpSteps = steps
        switch step {
        case .previousWeek:
            peek(restPage > (DayStrip.pages.first ?? 0) ? -1 : 1)
        case .nextWeek:
            peek(restPage < (DayStrip.pages.last ?? 0) ? 1 : -1)
        case .haptics:
            haptics.prepare()
        }
        if steps.isEmpty { StripDiagnostics.shared.mark("strip_warmup_done") }
        scheduleWarmUp()
    }

    /// The strip half a page towards the next (1) or the previous (-1) week and back, in one pass (nothing of it is
    /// drawn): both weeks are built and configured.
    private func peek(_ towards: Int) {
        let resting = collectionView.contentOffset
        collectionView.contentOffset = CGPoint(x: resting.x + CGFloat(towards) * 0.5 * pageWidth, y: resting.y)
        collectionView.layoutIfNeeded()
        collectionView.contentOffset = resting
        collectionView.layoutIfNeeded()
    }

    /// No finger on the strip, no glide, no slide: it stands on its page.
    private var isAtRest: Bool {
        !collectionView.isTracking && !collectionView.isDragging && !collectionView.isDecelerating
            && abs(collectionView.contentOffset.x - offset(for: restPage).x) < 0.5
    }

    private var pageWidth: CGFloat { max(collectionView.bounds.width, 1) }

    private func offset(for page: Int) -> CGPoint {
        CGPoint(x: CGFloat(DayStrip.clampedPage(page) - (DayStrip.pages.first ?? 0)) * pageWidth, y: 0)
    }

    /// The page most of the width shows, read from the scroll view itself.
    private var currentPage: Int {
        DayStrip.page(atOffset: collectionView.contentOffset.x, width: pageWidth)
    }

    private func page(ofItem item: Int) -> Int { item + (DayStrip.pages.first ?? 0) }

    private func days(onPage page: Int) -> [DayStrip.Day] {
        let dates = DayStrip.days(around: anchor, weeks: page, narrow: isNarrow)
        return DayStrip.marks(for: dates, index: model?.index ?? DayStrip.Index())
    }

    /// The first day of a page ("2026-11-30"), for the log.
    private func weekKey(_ page: Int) -> String {
        DayStrip.days(around: anchor, weeks: page, narrow: isNarrow).first.map { Todos.dueKey($0) } ?? "?"
    }

    // MARK: Cells

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        collectionView === monthPager ? DayStrip.monthPages.count : DayStrip.pages.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        if collectionView === monthPager {
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: DayStripMonthCell.reuseID, for: indexPath)
            if let cell = cell as? DayStripMonthCell { configure(cell, monthPage: monthPage(ofItem: indexPath.item)) }
            return cell
        }
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: DayStripWeekCell.reuseID, for: indexPath)
        if let cell = cell as? DayStripWeekCell { configure(cell, page: page(ofItem: indexPath.item)) }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout,
                        sizeForItemAt indexPath: IndexPath) -> CGSize {
        collectionView.bounds.size
    }

    private func configure(_ cell: DayStripWeekCell, page: Int) {
        guard let model else { return }
        cell.configure(days: days(onPage: page), shownKey: Todos.dueKey(model.shown), now: model.now,
                       targetedKey: model.targetedKey, strip: self)
    }

    private func configureVisibleCells() {
        for indexPath in collectionView.indexPathsForVisibleItems {
            if let cell = collectionView.cellForItem(at: indexPath) as? DayStripWeekCell {
                configure(cell, page: page(ofItem: indexPath.item))
            }
        }
    }

    // MARK: The month

    private func monthPage(ofItem item: Int) -> Int { item + (DayStrip.monthPages.first ?? 0) }

    private func month(onPage page: Int) -> Date { DayStrip.month(monthAnchor, movedBy: page) }

    private func monthOffset(for page: Int) -> CGPoint {
        CGPoint(x: CGFloat(DayStrip.clampedMonthPage(page) - (DayStrip.monthPages.first ?? 0)) * max(monthPager?.bounds.width ?? 1, 1), y: 0)
    }

    /// The month page most of the width shows.
    private var monthCurrentPage: Int {
        guard let monthPager, monthPager.bounds.width > 0 else { return monthRestPage }
        return DayStrip.clampedMonthPage(Int((monthPager.contentOffset.x / monthPager.bounds.width).rounded()) + (DayStrip.monthPages.first ?? 0))
    }

    /// The month in sight (its first day).
    private var monthInSight: Date { month(onPage: monthCurrentPage) }

    private func configure(_ cell: DayStripMonthCell, monthPage page: Int) {
        guard let model else { return }
        let month = month(onPage: page)
        let grid = DayStrip.monthGrid(for: month)
        cell.configure(month: month, days: DayStrip.marks(for: grid, index: model.index),
                       weekdays: grid.prefix(7).map { weekdayText($0) }, shownKey: Todos.dueKey(model.shown), now: model.now,
                       targetedKey: model.targetedKey, strip: self)
    }

    private func configureVisibleMonthCells() {
        guard let monthPager else { return }
        for indexPath in monthPager.indexPathsForVisibleItems {
            if let cell = monthPager.cellForItem(at: indexPath) as? DayStripMonthCell {
                configure(cell, monthPage: monthPage(ofItem: indexPath.item))
            }
        }
    }

    /// The months, made when the month first opens (nothing of it is built before).
    @discardableResult
    private func makeMonthPager() -> DayStripCollectionView {
        if let monthPager { return monthPager }
        monthLayout.scrollDirection = .horizontal
        monthLayout.minimumLineSpacing = 0
        monthLayout.minimumInteritemSpacing = 0
        monthLayout.sectionInset = .zero
        let pager = DayStripCollectionView(frame: CGRect(x: 0, y: 0, width: bounds.width, height: Self.monthHeight),
                                           collectionViewLayout: monthLayout)
        pager.backgroundColor = .clear
        pager.isPagingEnabled = true
        pager.showsHorizontalScrollIndicator = false
        pager.showsVerticalScrollIndicator = false
        pager.decelerationRate = .fast
        pager.scrollsToTop = false
        pager.isDirectionalLockEnabled = true
        pager.alwaysBounceVertical = false
        pager.contentInsetAdjustmentBehavior = .never
        pager.isPrefetchingEnabled = false
        pager.dataSource = self
        pager.delegate = self
        pager.register(DayStripMonthCell.self, forCellWithReuseIdentifier: DayStripMonthCell.reuseID)
        pager.accessibilityIdentifier = "TodayMonthStrip"
        monthClip.addSubview(pager)
        monthPager = pager
        return pager
    }

    /// The month pages count from the month of `day` again, its month in sight.
    private func rebaseMonth(on day: Date) {
        let pager = makeMonthPager()
        monthAnchor = DayStrip.monthStart(of: day)
        monthRestPage = 0
        monthRowsInSight = CGFloat(DayStrip.rowCount(ofMonthOf: monthAnchor))
        layoutExpansion()
        if expansion > 0 { onHeight(currentHeight) }
        pager.reloadData()
        pager.layoutIfNeeded()
        pager.setContentOffset(monthOffset(for: 0), animated: false)
        pager.layoutIfNeeded()
    }

    /// The month of `day` into sight: the next or the previous month sliding, further (or with Reduce Motion) at once.
    private func showMonth(of day: Date) {
        guard let monthPager else { return rebaseMonth(on: day) }
        let target = DayStrip.months(from: monthAnchor, to: day)
        guard DayStrip.clampedMonthPage(target) == target else { return rebaseMonth(on: day) }
        let animated = !UIAccessibility.isReduceMotionEnabled && abs(target - monthCurrentPage) <= 1 && window != nil
        monthRestPage = target
        monthPager.setContentOffset(monthOffset(for: target), animated: animated)
    }

    /// VoiceOver's Previous Month / Next Month.
    fileprivate func stepMonth(_ months: Int) {
        guard let monthPager else { return }
        let next = DayStrip.clampedMonthPage(monthRestPage + months)
        monthRestPage = next
        monthPager.setContentOffset(monthOffset(for: next), animated: !UIAccessibility.isReduceMotionEnabled)
        UIAccessibility.post(notification: .pageScrolled, argument: DayStrip.monthTitle(month(onPage: next)))
    }

    /// The week in sight onto the strip's page of `day` (without sliding: the week is hidden while the month is open).
    private func putWeek(on day: Date) {
        let target = DayStrip.weeks(from: anchor, to: day)
        if !isNarrow, DayStrip.clampedPage(target) == target, laidOutWidth > 0 {
            guard target != restPage || currentPage != target else { return }
            restPage = target
            collectionView.setContentOffset(offset(for: target), animated: false)
        } else if !DayStrip.days(around: anchor, weeks: currentPage, narrow: isNarrow).contains(where: { Calendar.current.isDate($0, inSameDayAs: day) }) {
            rebase(on: day)
        }
    }

    // MARK: Opening and closing

    /// Lays out the week, the month and the grabber for `expansion`: the month's row of the week (`unfoldRow`) starts
    /// where the week's numbers are and moves to its place in the month as the strip grows, the weeks before it showing
    /// above it, those after it below; the week fades into the month in the first third of the way.
    private func layoutExpansion() {
        let width = bounds.width
        guard width > 0 else { return }
        let progress = min(max(expansion, 0), 1)
        let visible = Self.height(at: progress, rows: monthRowsInSight) - Self.grabberHeight
        let rowCenter = Self.monthNumberCenter(row: unfoldRow)
        let monthTop = (Self.weekNumberCenter - rowCenter) * (1 - progress)
        monthClip.frame = CGRect(x: 0, y: 0, width: width, height: visible)
        if let monthPager {
            let frame = CGRect(x: 0, y: monthTop, width: width, height: Self.monthHeight)
            if monthPager.frame != frame { monthPager.frame = frame }
        }
        let weekFrame = CGRect(x: 0, y: monthTop + rowCenter - Self.weekNumberCenter, width: width, height: Self.height)
        if collectionView.frame != weekFrame { collectionView.frame = weekFrame }
        // Touches go to what the strip is on its way to (a sideways swipe while it closes pages the week, not the
        // fading month).
        let monthLeads = progress >= 0.5
        collectionView.isUserInteractionEnabled = !monthLeads
        monthClip.isUserInteractionEnabled = monthLeads
        let fade = Self.smoothstep(progress / 0.35)
        collectionView.alpha = 1 - fade
        monthClip.alpha = fade
        grabber.frame = CGRect(x: (width - DayStripGrabber.width) / 2, y: visible, width: DayStripGrabber.width, height: Self.grabberHeight)
    }

    private static func smoothstep(_ value: CGFloat) -> CGFloat {
        let x = min(max(value, 0), 1)
        return x * x * (3 - 2 * x)
    }

    /// The opening as it moves: laid out here, the new height handed to SwiftUI.
    private func setExpansion(_ value: CGFloat) {
        let clamped = min(max(value, 0), 1)
        guard clamped != expansion else { return }
        expansion = clamped
        layoutExpansion()
        onHeight(currentHeight)
    }

    /// Before opening from the week: the month of the week in sight, its row of that week, the month built and in sight.
    private func prepareOpening() {
        let dates = DayStrip.days(around: anchor, weeks: currentPage, narrow: isNarrow)
        let shown = model?.shown ?? Date()
        let month = DayStrip.monthToOpen(days: dates, shown: shown)
        let week = dates.contains(where: { Calendar.current.isDate($0, inSameDayAs: shown) }) ? shown : dates[dates.count / 2]
        opening = DayStrip.MonthOpening(month: month, week: week, shown: shown)
        unfoldRow = DayStrip.row(ofWeekOf: week, inMonthOf: month) ?? 0
        monthClip.isHidden = false
        rebaseMonth(on: month)
        configureVisibleMonthCells()
    }

    /// Before closing from the month: the week then active (`DayStrip.activeWeek`) into the strip, its row the one the
    /// month shrinks onto.
    private func prepareClosing() {
        let month = monthInSight
        let day = DayStrip.activeWeek(monthInSight: month, shown: model?.shown ?? Date(), today: model?.now ?? Date(),
                                      opening: opening)
        unfoldRow = DayStrip.row(ofWeekOf: day, inMonthOf: month) ?? 0
        putWeek(on: day)
    }

    /// A press on Today with the month open: today's month in sight, then closed onto today's week.
    private func closeForToday(_ shown: Date) {
        stopSpring()
        if !DayStrip.isDay(shown, inMonthOf: monthInSight) { rebaseMonth(on: shown) }
        opening = nil
        prepareClosing()
        settle(open: false, velocity: 0)
    }

    @objc private func grabberTapped() {
        toggle()
    }

    /// Opens or closes (the grabber, VoiceOver).
    fileprivate func toggle() {
        stopSpring()
        let opens = expansion < 0.5
        if expansion == 0 { prepareOpening() } else if expansion == 1 { prepareClosing() }
        beginMotion()
        settle(open: opens, velocity: 0)
    }

    /// Whether a vertical drag may begin here: down while it is the week, up while it is the month, either way in
    /// between; not while the strip is paged sideways.
    fileprivate func allowsVerticalDrag(velocity: CGPoint) -> Bool {
        guard abs(velocity.y) > abs(velocity.x), laidOutWidth > 0 else { return false }
        if collectionView.isDragging || collectionView.isDecelerating { return false }
        if let monthPager, monthPager.isDragging || monthPager.isDecelerating { return false }
        if spring != nil { return true }
        if expansion == 0 { return velocity.y > 0 }
        if expansion == 1 { return velocity.y < 0 }
        return true
    }

    @objc private func panned(_ pan: UIPanGestureRecognizer) {
        let travel = Self.monthHeight(rows: monthRowsInSight) - Self.height
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        switch pan.state {
        case .began:
            stopSpring()
            if expansion == 0 { prepareOpening() } else if expansion == 1 { prepareClosing() }
            panStartExpansion = expansion
            beginMotion()
        case .changed:
            // With Reduce Motion the strip does not follow the finger: the release cross-fades.
            guard !reduceMotion else { return }
            setExpansion(panStartExpansion + pan.translation(in: self).y / travel)
        case .ended, .cancelled, .failed:
            let velocity = pan.velocity(in: self).y / travel
            let opens: Bool
            if reduceMotion || pan.state != .ended {
                opens = pan.state == .ended ? pan.translation(in: self).y > 0 : panStartExpansion >= 0.5
            } else {
                opens = DayStrip.snapsOpen(progress: Double(expansion), velocity: Double(velocity))
            }
            settle(open: opens, velocity: velocity)
        default:
            break
        }
    }

    /// To the week (`open` false) or the month: a spring from where it is with the finger's speed, a cross-fade with
    /// Reduce Motion, at once without a window.
    private func settle(open: Bool, velocity: CGFloat) {
        let target: CGFloat = open ? 1 : 0
        if expansion == target { return finish(open: open) }
        if window == nil {
            setExpansion(target)
            return finish(open: open)
        }
        if UIAccessibility.isReduceMotionEnabled {
            UIView.transition(with: self, duration: 0.25, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                self.setExpansion(target)
            }
            return finish(open: open)
        }
        spring = DayStripSpring(from: expansion, to: target, velocity: velocity) { [weak self] value, done in
            guard let self else { return }
            self.setExpansion(value)
            if done {
                self.spring = nil
                self.finish(open: open)
            }
        }
    }

    private func stopSpring() {
        spring?.stop()
        spring = nil
    }

    /// At rest on the week or the month: only what is in sight is read by VoiceOver, the grabber says what it does.
    private func finish(open: Bool) {
        let changed = open != isOpen
        isOpen = open
        monthClip.isHidden = !open
        monthClip.accessibilityElementsHidden = !open
        collectionView.accessibilityElementsHidden = open
        grabber.accessibilityLabel = open ? String(localized: "Show Week") : String(localized: "Show Month")
        if !open { opening = nil }
        if changed { UIAccessibility.post(notification: .layoutChanged, argument: grabber) }
        DayStripMotion.shared.ended()
        if open { warmUpMonths() }
    }

    /// The months before and after the one in sight built once, with the month open and at rest, the first time it
    /// opens: the first page to another month otherwise built a cell of 42 days in its first frames (measured in the
    /// simulator: 15 of 30 frames dropped). From then on the months page with the same cells.
    private var monthsWarmed = false

    private func warmUpMonths() {
        guard !monthsWarmed else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let pager = self.monthPager, self.isOpen, self.spring == nil, pager.bounds.width > 0,
                  !pager.isTracking, !pager.isDragging, !pager.isDecelerating else { return }
            self.monthsWarmed = true
            let resting = pager.contentOffset
            for towards: CGFloat in [1, -1] {
                pager.contentOffset = CGPoint(x: resting.x + towards * 0.5 * pager.bounds.width, y: resting.y)
                pager.layoutIfNeeded()
            }
            pager.contentOffset = resting
            pager.layoutIfNeeded()
        }
    }

    /// Nothing else on the main thread while the strip opens or closes (`DayStripMotion`).
    private func beginMotion() {
        DayStripMotion.shared.began { [weak self] in
            guard let self, self.window != nil else { return false }
            return self.spring != nil || self.verticalPan.state == .began || self.verticalPan.state == .changed
        }
    }

    // MARK: Coming to rest

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        // Nothing else on the main thread until it rests (`DayStripMotion`).
        DayStripMotion.shared.began { [weak self] in
            guard let self, self.window != nil else { return false }
            return [self.collectionView, self.monthPager].contains { view in
                guard let view else { return false }
                return view.isTracking || view.isDragging || view.isDecelerating
            }
        }
        StripDiagnostics.shared.dragBegan()
        haptics.prepare()
        #if DEBUG
        frames?.stop()
        frames = DayStripFrameCounter()
        #endif
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if scrollView.isDragging { StripDiagnostics.shared.dragMoved() }
        if scrollView === monthPager { followMonthRows() }
    }

    /// Paging between months of different weeks: the open strip's height goes from one count to the other with the
    /// page's offset (the finger's or the slide's), the grabber and the list below with it.
    private func followMonthRows() {
        guard let monthPager, monthPager.bounds.width > 0 else { return }
        let position = monthPager.contentOffset.x / monthPager.bounds.width + CGFloat(DayStrip.monthPages.first ?? 0)
        let lower = DayStrip.clampedMonthPage(Int(position.rounded(.down)))
        let upper = DayStrip.clampedMonthPage(lower + 1)
        let fraction = min(max(position - CGFloat(lower), 0), 1)
        let from = CGFloat(DayStrip.rowCount(ofMonthOf: month(onPage: lower)))
        let to = CGFloat(DayStrip.rowCount(ofMonthOf: month(onPage: upper)))
        let rows = from + (to - from) * fraction
        guard abs(rows - monthRowsInSight) > 0.001 else { return }
        monthRowsInSight = rows
        guard expansion > 0 else { return }
        layoutExpansion()
        onHeight(currentHeight)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { cameToRest(scrollView, byFinger: true) }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        cameToRest(scrollView, byFinger: true)
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        cameToRest(scrollView, byFinger: false)
    }

    /// The tick when a drag comes to rest on another week or month; nothing is reported outside (no one needs the week
    /// in sight).
    private func cameToRest(_ scrollView: UIScrollView, byFinger: Bool) {
        if scrollView === monthPager {
            let page = monthCurrentPage
            if byFinger, page != monthRestPage { haptics.selectionChanged() }
            monthRestPage = page
        } else {
            let page = currentPage
            if byFinger, page != restPage { haptics.selectionChanged() }
            restPage = page
            StripLog.rested(week: weekKey(page), page: page)
        }
        #if DEBUG
        finishFrameCount()
        #endif
        StripDiagnostics.shared.dragRested()
        if spring == nil, verticalPan.state != .began, verticalPan.state != .changed { DayStripMotion.shared.ended() }
        scheduleWarmUp()
    }

    #if DEBUG
    private func finishFrameCount() {
        guard let frames else { return }
        frames.stop()
        StripLog.frames(frames)
        self.frames = nil
    }
    #endif

    // MARK: Dropping a to-do onto a day

    /// The days a to-do can be dropped on now: the month's while it is open, else the week's.
    private var dropCells: [(UICollectionView, [DayStripDayView])] {
        if expansion >= 0.5, let monthPager {
            return monthPager.visibleCells.compactMap { ($0 as? DayStripMonthCell).map { (monthPager, $0.dayViews) } }
        }
        return collectionView.visibleCells.compactMap { ($0 as? DayStripWeekCell).map { (collectionView, $0.dayViews) } }
    }

    /// The day under a point of the strip (its own coordinates), for the drop on the iPhone's strip.
    func dayKey(at point: CGPoint) -> String? {
        for (_, views) in dropCells {
            for view in views where !view.isHidden {
                if view.bounds.contains(convert(point, to: view)), let key = view.key { return key }
            }
        }
        return nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // Taken away in the middle of a drag or an opening: what waited for it runs now, the month rests where it was
        // going.
        if window == nil {
            if let spring {
                let target: CGFloat = spring.target
                stopSpring()
                setExpansion(target)
                finish(open: target == 1)
            }
            DayStripMotion.shared.ended()
        }
        updateDropPlaces()
        warmUp()
    }

    /// iPad: Today's list hands a drop to its catcher, which finds the day under the finger here (only asked while a to-do
    /// is dragged: nothing is measured while the strip scrolls).
    private func updateDropPlaces() {
        let key = "strip-\(ObjectIdentifier(self).hashValue)"
        guard window != nil, model?.reportsDropPlaces == true else {
            DayDragState.shared.placeProviders[key] = nil
            return
        }
        DayDragState.shared.placeProviders[key] = { [weak self] in self?.dropPlaces() ?? [] }
    }

    private func dropPlaces() -> [DayDragState.Place] {
        guard let window else { return [] }
        return dropCells.flatMap { _, views -> [DayDragState.Place] in
            views.compactMap { view in
                guard !view.isHidden, let key = view.key else { return nil }
                let frame = view.convert(view.bounds, to: window).intersection(convert(bounds, to: window))
                guard !frame.isNull, frame.width > 1 else { return nil }
                return DayDragState.Place(space: DayDropSpace.today, id: "strip-" + key, target: .day(key), frame: frame)
            }
        }
    }

    deinit {
        spring?.stop()
        let key = "strip-\(ObjectIdentifier(self).hashValue)"
        Task { @MainActor in DayDragState.shared.placeProviders[key] = nil }
    }
}

/// The strip's scroll views (the weeks, the months): a touch on a day (a control) may still become a drag of the strip;
/// a drag more down or up than sideways is not theirs (it opens or closes the month, `DayStripUIView.panned`).
private final class DayStripCollectionView: UICollectionView {
    override func touchesShouldCancel(in view: UIView) -> Bool { true }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer {
            let velocity = panGestureRecognizer.velocity(in: self)
            if abs(velocity.y) > abs(velocity.x) { return false }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
}

/// When the strip's vertical drag may begin, and that a list around it (iPad: the strip is a row of Today's list) waits
/// for it: a drag that starts on the strip opens or closes the month instead of scrolling the list.
private final class DayStripPanDelegate: NSObject, UIGestureRecognizerDelegate {
    weak var strip: DayStripUIView?

    init(strip: DayStripUIView) {
        self.strip = strip
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let strip, let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
        return strip.allowsVerticalDrag(velocity: pan.velocity(in: strip))
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        guard let strip, other is UIPanGestureRecognizer, let scroll = other.view as? UIScrollView,
              !(scroll is DayStripCollectionView) else { return false }
        return strip.isDescendant(of: scroll)
    }
}

/// The opening's way to rest after a release: a critically damped spring from where it is, with the finger's speed,
/// one step per frame (the strip's height is SwiftUI's, so no animation of UIKit can carry it).
private final class DayStripSpring: NSObject {
    let target: CGFloat
    private var value: Double
    private var velocity: Double
    private let step: (CGFloat, Bool) -> Void
    private var link: CADisplayLink?
    /// The spring's period (s): about as long as a sheet's detent takes.
    private static let response = 0.4

    init(from value: CGFloat, to target: CGFloat, velocity: CGFloat, step: @escaping (CGFloat, Bool) -> Void) {
        self.target = target
        self.value = Double(value)
        self.velocity = Double(velocity)
        self.step = step
        super.init()
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        let frame = min(max(link.targetTimestamp - link.timestamp, 1.0 / 240), 1.0 / 30)
        let omega = 2 * Double.pi / Self.response
        let goal = Double(target)
        // Small steps keep the integration steady at any frame rate.
        let steps = max(1, Int((frame * 480).rounded(.up)))
        let dt = frame / Double(steps)
        for _ in 0..<steps {
            let force = -omega * omega * (value - goal) - 2 * omega * velocity
            velocity += force * dt
            value += velocity * dt
        }
        let done = abs(value - goal) < 0.002 && abs(velocity) < 0.05
        if done { value = goal }
        step(CGFloat(value), done)
        if done { stop() }
    }

    func stop() {
        link?.invalidate()
        link = nil
    }
}

/// The grabber under the week or the month: a fine short line in the hairline's language (owner, 2026-12-04: "Den
/// trennstrich zwischen kalender und termine dünner in appoptip darstellen"; before the system's 5 pt sheet grabber); a tap opens or closes the month, a drag on it as on the strip.
/// Its touch reaches 10 pt up into the strip (the room under the days), so it is easier to hit than it looks.
private final class DayStripGrabber: UIControl {
    static let width: CGFloat = 88
    /// The line: 28 pt long, 1.5 pt thick with round ends, the label color at a quarter (the headers' hairline is a
    /// tenth at 0.5 pt; a control needs a little more to be found), in light and dark alike.
    static let lineWidth: CGFloat = 28
    static let lineThickness: CGFloat = 1.5
    /// Its touch: the 14 pt band and 30 pt up into the strip (`DayStripUIView.hitTest` lets the days' marks keep theirs).
    static let reachUp: CGFloat = 30
    private let bar = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        bar.isUserInteractionEnabled = false
        bar.backgroundColor = UIColor.label.withAlphaComponent(0.25)
        bar.layer.cornerRadius = Self.lineThickness / 2
        addSubview(bar)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        bar.frame = CGRect(x: (bounds.width - Self.lineWidth) / 2, y: (bounds.height - Self.lineThickness) / 2,
                           width: Self.lineWidth, height: Self.lineThickness)
    }

    override var isHighlighted: Bool {
        didSet { bar.alpha = isHighlighted ? 0.4 : 1 }
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.inset(by: UIEdgeInsets(top: -Self.reachUp, left: 0, bottom: 0, right: 0)).contains(point)
    }

    override func accessibilityActivate() -> Bool {
        sendActions(for: .touchUpInside)
        return true
    }
}

/// Notes the moment a finger touches the strip (on a day too, whose control gets the touch itself), for the strip's
/// diagnostics: how long until the drag began and the strip moved. It never recognizes, takes nothing from the strip.
private final class DayStripTouchStamp: UIGestureRecognizer {
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first { StripDiagnostics.shared.touched(at: touch.timestamp) }
        state = .failed
    }
}

// MARK: - A week

/// A week page: seven days (five when narrow) side by side, 10 pt in from either edge, 6 pt free below.
final class DayStripWeekCell: UICollectionViewCell {
    static let reuseID = "DayStripWeek"
    private(set) var dayViews: [DayStripDayView] = []
    private var count = 7

    override init(frame: CGRect) {
        super.init(frame: frame)
        for _ in 0..<7 {
            let view = DayStripDayView()
            contentView.addSubview(view)
            dayViews.append(view)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(days: [DayStrip.Day], shownKey: String, now: Date, targetedKey: String?, strip: DayStripUIView) {
        count = days.count
        for (index, view) in dayViews.enumerated() {
            guard index < days.count else {
                view.isHidden = true
                continue
            }
            view.isHidden = false
            let day = days[index]
            let key = Todos.dueKey(day.date)
            view.show(day, key: key, weekday: strip.weekdayText(day.date), isToday: TodayDay.isToday(day.date, now: now), isShown: key == shownKey,
                      isTargeted: key == targetedKey, now: now)
            view.onTap = { [weak strip] in strip?.onPick(day.date) }
            view.onStep = { [weak strip] weeks in strip?.step(weeks) }
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let inner = contentView.bounds.insetBy(dx: 10, dy: 0)
        let width = inner.width / CGFloat(max(count, 1))
        let height = contentView.bounds.height - 6
        for (index, view) in dayViews.enumerated() where index < count {
            view.frame = CGRect(x: inner.minX + CGFloat(index) * width, y: 0, width: width, height: height)
        }
    }

    /// The day under a point of the cell.
    func dayKey(at point: CGPoint) -> String? {
        dayViews.first { !$0.isHidden && $0.frame.contains(point) }?.key
    }
}

// MARK: - A month

/// A month page of the month view: the month and year ("December 2026", the date formatter's words), the weekdays as
/// the strip writes them, then its weeks of seven days (4 to 6, `DayStrip.monthGrid`), each day marked as in the strip (the day
/// shown filled, today outlined, today's ring, the dots), the days of the months before and after dimmed. The columns
/// are the week's: 10 pt in from either edge.
final class DayStripMonthCell: UICollectionViewCell {
    static let reuseID = "DayStripMonth"
    static let titleFont = UIFont.systemFont(ofSize: 17, weight: .semibold)

    private(set) var dayViews: [DayStripDayView] = []
    private let titleLabel = UILabel()
    private var weekdayLabels: [UILabel] = []
    private var month: Date?

    override init(frame: CGRect) {
        super.init(frame: frame)
        titleLabel.font = Self.titleFont
        titleLabel.textColor = .label
        titleLabel.accessibilityTraits = .header
        contentView.addSubview(titleLabel)
        for _ in 0..<7 {
            let label = UILabel()
            label.font = DayStripDayView.weekdayFont
            label.textColor = .secondaryLabel
            label.textAlignment = .center
            label.isAccessibilityElement = false
            contentView.addSubview(label)
            weekdayLabels.append(label)
        }
        for _ in 0..<(DayStrip.monthRows * 7) {
            let view = DayStripDayView(style: .month)
            contentView.addSubview(view)
            dayViews.append(view)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(month: Date, days: [DayStrip.Day], weekdays: [String], shownKey: String, now: Date,
                   targetedKey: String?, strip: DayStripUIView) {
        if self.month != month {
            self.month = month
            titleLabel.text = DayStrip.monthTitle(month)
        }
        for (label, text) in zip(weekdayLabels, weekdays) {
            label.attributedText = NSAttributedString(string: text, attributes: [.font: DayStripDayView.weekdayFont, .kern: 0.2])
        }
        let calendar = Calendar.current
        // The weeks of this month only (4 to 6): the views of the rows it does not have stay hidden.
        for view in dayViews.dropFirst(days.count) { view.isHidden = true }
        for (view, day) in zip(dayViews, days) {
            view.isHidden = false
            let key = Todos.dueKey(day.date)
            view.show(day, key: key, weekday: "", isToday: TodayDay.isToday(day.date, now: now), isShown: key == shownKey,
                      isTargeted: key == targetedKey, now: now,
                      isDimmed: !calendar.isDate(day.date, equalTo: month, toGranularity: .month))
            view.onTap = { [weak strip] in strip?.onPick(day.date) }
            view.onStep = { [weak strip] months in strip?.stepMonth(months) }
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let inner = contentView.bounds.insetBy(dx: 10, dy: 0)
        let width = inner.width / 7
        // The month's name starts where the first column's mark does.
        let markWidth = min(DayStripDayView.markWidth, max(width - 12, 30))
        let titleX = inner.minX + (width - markWidth) / 2
        titleLabel.frame = CGRect(x: titleX, y: 0, width: inner.maxX - titleX, height: DayStripUIView.monthTitleHeight)
        for (index, label) in weekdayLabels.enumerated() {
            label.frame = CGRect(x: inner.minX + CGFloat(index) * width, y: DayStripUIView.monthTitleHeight,
                                 width: width, height: DayStripUIView.monthWeekdaysHeight)
        }
        let top = DayStripUIView.monthTitleHeight + DayStripUIView.monthWeekdaysHeight
        for (index, view) in dayViews.enumerated() {
            let row = CGFloat(index / 7)
            let column = CGFloat(index % 7)
            view.frame = CGRect(x: inner.minX + column * width, y: top + row * DayStripUIView.monthRowHeight,
                                width: width, height: DayStripUIView.monthRowHeight)
        }
    }
}

// MARK: - A day

/// One day of the strip: "MON" over its number, the dots under them; on the weekend no wash, its number grey as its
/// weekday (owner, 2026-11-30: "Wochenenden ohne Extra Kasten um die tage, nur Beschriftung etwas ausgrauen im
/// vergleich zum schwarz"). The day shown is a filled sky rectangle with rounded corners around weekday and number together, both
/// in navy on it (owner, 2026-11-30, from a screenshot: "Die Markierung des aktiven Tages"; before a filled circle for
/// today and a ring for the day shown, around the number alone); today when not shown a sky outline of the same shape,
/// its weekday and number in sky; today's green ring of what is done follows the same shape 3.5 pt outside it; a to-do
/// dragged over a day gives it a sky outline with a halo. Fixed sizes (the strip is left out with the largest text
/// sizes), colors from the asset catalog in light and dark; shape layers only, set when a day is configured (nothing
/// that costs while the strip moves).
final class DayStripDayView: UIControl {
    static let weekdayFont = UIFont.systemFont(ofSize: 11, weight: .bold)
    static let numberFont = UIFont.monospacedDigitSystemFont(ofSize: 17, weight: .bold)
    /// The box the strip's height counts with (the 36 pt circle and 4 pt around it before; `DayStripUIView.height`).
    static let circleBox: CGFloat = 44
    /// Room above the weekday and below the dots.
    static let edgeRoom: CGFloat = 2
    /// The mark around weekday and number: at most this wide, 6 pt of room above the weekday and below the number.
    static let markWidth: CGFloat = 44
    static let markPadding: CGFloat = 6
    static let markRadius: CGFloat = 12
    /// Today's ring of what is done (and the drop's outline) this far outside the mark.
    static let ringOutset: CGFloat = 3.5

    /// From the ring's line (`ringOutset` outside the mark) to the dots: 3 pt in the week; 5 pt in the month, where the
    /// dots stood half in the ring of the day shown, so they keep clear of its 2.5 pt line.
    static func dotGap(_ style: Style) -> CGFloat { style == .month ? 5 : 3 }

    /// A day of the week strip (weekday over number) or of the month view (the number alone, the weekdays stand
    /// once above the month).
    enum Style {
        case week, month
    }

    var onTap: () -> Void = {}
    var onStep: (Int) -> Void = { _ in }
    private(set) var key: String?
    let style: Style

    private let content = UIView()
    private let weekdayLabel = UILabel()
    private let numberLabel = UILabel()
    private let haloLayer = CAShapeLayer()
    private let targetLayer = CAShapeLayer()
    /// The day shown: the filled mark.
    private let shownLayer = CAShapeLayer()
    /// Today when not shown: the mark's outline.
    private let todayLayer = CAShapeLayer()
    private let trackLayer = CAShapeLayer()
    private let progressLayer = CAShapeLayer()
    private let dots = [CAShapeLayer(), CAShapeLayer(), CAShapeLayer()]

    private var day: DayStrip.Day?
    private var now = Date()
    private var isToday = false
    private var isShown = false
    private var isTargeted = false
    /// A day of the month before or after, in the month view: quieter.
    private var isDimmed = false

    private static let sky = UIColor(named: "BrandSky") ?? .systemTeal
    private static let skyText = UIColor(named: "BrandSkyText") ?? .systemTeal
    private static let onFill = UIColor(named: "BrandOnFill") ?? .black
    private static let navy = UIColor(named: "BrandNavy") ?? .systemIndigo
    private static let task = UIColor(named: "BrandTask") ?? .systemGreen

    init(style: Style = .week) {
        self.style = style
        super.init(frame: .zero)
        content.isUserInteractionEnabled = false
        addSubview(content)
        for layer in [haloLayer, targetLayer, shownLayer, todayLayer, trackLayer, progressLayer] + dots {
            layer.fillColor = UIColor.clear.cgColor
            content.layer.addSublayer(layer)
        }
        progressLayer.lineCap = .round
        weekdayLabel.textAlignment = .center
        numberLabel.textAlignment = .center
        numberLabel.font = Self.numberFont
        weekdayLabel.isHidden = style == .month
        content.addSubview(weekdayLabel)
        content.addSubview(numberLabel)
        isAccessibilityElement = true
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) { (view: DayStripDayView, _) in
            view.applyColors()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func tapped() { onTap() }

    /// What VoiceOver reads, made when it asks (not each time a week is configured: the date formatter and the
    /// localized counts cost most of a configure).
    override var accessibilityLabel: String? {
        get { day.map { DayStrip.accessibilityLabel($0, now: now) } }
        set {}
    }

    /// Previous Week / Next Week (in the month view Previous Month / Next Month), made when VoiceOver first asks.
    private lazy var stepActions = [
        UIAccessibilityCustomAction(name: style == .month ? String(localized: "Previous Month") : String(localized: "Previous Week")) { [weak self] _ in
            self?.onStep(-1)
            return true
        },
        UIAccessibilityCustomAction(name: style == .month ? String(localized: "Next Month") : String(localized: "Next Week")) { [weak self] _ in
            self?.onStep(1)
            return true
        },
    ]

    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get { stepActions }
        set {}
    }

    override func accessibilityActivate() -> Bool {
        onTap()
        return true
    }

    override var isHighlighted: Bool {
        didSet { updateAlpha() }
    }

    private func updateAlpha() {
        content.alpha = (isDimmed ? 0.35 : 1) * (isHighlighted ? 0.55 : 1)
    }

    func show(_ day: DayStrip.Day, key: String, weekday: String, isToday: Bool, isShown: Bool, isTargeted: Bool, now: Date,
              isDimmed: Bool = false) {
        if self.isDimmed != isDimmed {
            self.isDimmed = isDimmed
            updateAlpha()
        }
        let changed = self.day != day || weekdayLabel.attributedText?.string != weekday || self.isToday != isToday || self.isShown != isShown
            || self.isTargeted != isTargeted || self.key != key
        self.key = key
        accessibilityIdentifier = "TodayStripDay-" + key
        self.now = now
        accessibilityTraits = isShown ? [.button, .selected] : .button
        guard changed else { return }
        self.day = day
        self.isToday = isToday
        self.isShown = isShown
        self.isTargeted = isTargeted
        weekdayLabel.attributedText = NSAttributedString(string: weekday, attributes: [
            .font: Self.weekdayFont, .kern: 0.2,
        ])
        numberLabel.text = DayStrip.number(day.date)
        applyColors()
        setNeedsLayout()
    }

    /// The mark's rectangle in a day of `bounds`: as high as weekday and number with their room, at most `markWidth`
    /// wide and 12 pt narrower than the day (its ring keeps clear of the neighbours), the mark, its ring and the dots in
    /// the middle of the day.
    static func markRect(in bounds: CGRect, style: Style = .week) -> CGRect {
        let height = style == .month
            ? markPadding + numberFont.lineHeight + markPadding
            : markPadding + weekdayFont.lineHeight + 2 + numberFont.lineHeight + markPadding
        let width = min(markWidth, max(bounds.width - 12, 30))
        let used = ringOutset + height + ringOutset + dotGap(style) + 5
        let top = max(0, (bounds.height - used) / 2) + ringOutset
        return CGRect(x: (bounds.width - width) / 2, y: top, width: width, height: height).integral
    }

    /// The middle of the number (its height) in a day of `height`: where the week's row and the month's row line up
    /// while the strip opens.
    static func numberCenter(height: CGFloat, style: Style) -> CGFloat {
        let mark = markRect(in: CGRect(x: 0, y: 0, width: markWidth + 12, height: height), style: style)
        let top = style == .month ? mark.minY + markPadding : mark.minY + markPadding + weekdayFont.lineHeight + 2
        return top + numberFont.lineHeight / 2
    }

    /// A rectangle with rounded corners as one path from the middle of its top edge, clockwise on screen: the ring of
    /// what is done fills from the top as the circle's did.
    static func markPath(_ rect: CGRect, radius: CGFloat) -> CGPath {
        let radius = min(radius, rect.width / 2, rect.height / 2)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.midX, y: rect.minY), radius: radius)
        path.closeSubpath()
        return path
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        content.frame = bounds
        let mark = Self.markRect(in: bounds, style: style)
        let weekdayHeight = Self.weekdayFont.lineHeight
        weekdayLabel.frame = CGRect(x: 0, y: mark.minY + Self.markPadding, width: bounds.width, height: weekdayHeight)
        let numberTop = style == .month ? mark.minY + Self.markPadding : weekdayLabel.frame.maxY + 2
        numberLabel.frame = CGRect(x: 0, y: numberTop, width: bounds.width, height: Self.numberFont.lineHeight)
        func outline(_ outset: CGFloat) -> CGPath {
            Self.markPath(mark.insetBy(dx: -outset, dy: -outset), radius: Self.markRadius + outset)
        }
        // Filled, the outline 1.5 pt inside its edge, the done ring and the drop's outline 3.5 pt outside (2.5 and 2 pt
        // wide), the drop's halo 5 pt wide around that.
        shownLayer.path = outline(0)
        todayLayer.path = outline(-0.75)
        todayLayer.lineWidth = 1.5
        targetLayer.path = outline(Self.ringOutset)
        targetLayer.lineWidth = 2
        haloLayer.path = outline(Self.ringOutset + 3)
        haloLayer.lineWidth = 5
        trackLayer.path = outline(Self.ringOutset)
        trackLayer.lineWidth = 2.5
        progressLayer.path = outline(Self.ringOutset)
        progressLayer.lineWidth = 2.5
        // The dots side by side, 3 pt apart, centered under the mark and its ring.
        let shownDots = dots.filter { !$0.isHidden }
        let rowWidth = CGFloat(shownDots.count) * 5 + CGFloat(max(shownDots.count - 1, 0)) * 3
        var x = (bounds.width - rowWidth) / 2
        let y = mark.maxY + Self.ringOutset + Self.dotGap(style)
        for dot in shownDots {
            dot.path = UIBezierPath(ovalIn: CGRect(x: x, y: y, width: 5, height: 5)).cgPath
            x += 8
        }
    }

    /// The colors for the current appearance (layers take resolved colors only).
    private func applyColors() {
        guard let day else { return }
        let traits = traitCollection
        func cg(_ color: UIColor, _ alpha: CGFloat = 1) -> CGColor {
            color.resolvedColor(with: traits).withAlphaComponent(color.resolvedColor(with: traits).cgColor.alpha * alpha).cgColor
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Navy on the filled mark (the sky's own text color, as on every sky fill: about 6:1, where white reached 2.3:1),
        // sky for today, else grey over black; a weekend day's number grey too, on nothing (no wash).
        let markText: UIColor? = isShown ? Self.onFill : isToday ? Self.skyText : nil
        weekdayLabel.textColor = markText ?? .secondaryLabel
        numberLabel.textColor = markText ?? (day.isWeekend ? .secondaryLabel : .label)

        haloLayer.isHidden = !isTargeted
        haloLayer.strokeColor = cg(Self.sky, 0.25)
        targetLayer.isHidden = !isTargeted
        targetLayer.strokeColor = cg(Self.sky)
        targetLayer.fillColor = cg(Self.sky, isShown ? 1 : 0.16)
        shownLayer.isHidden = !isShown
        shownLayer.fillColor = cg(Self.sky)
        todayLayer.isHidden = !isToday || isShown || isTargeted
        todayLayer.strokeColor = cg(Self.sky)
        let progress = day.progress
        trackLayer.isHidden = progress == nil || isTargeted
        trackLayer.strokeColor = cg(Self.task, 0.2)
        progressLayer.isHidden = progress == nil || isTargeted
        progressLayer.strokeColor = cg(Self.task)
        progressLayer.strokeEnd = CGFloat(progress?.fraction ?? 0)

        let kinds: [(Bool, CGColor)] = [
            (day.hasAppointments, cg(Self.navy, 0.7)), (day.hasDue, cg(Self.task)), (day.hasOverdue, cg(.systemRed)),
        ]
        for (dot, kind) in zip(dots, kinds) {
            dot.isHidden = !kind.0
            dot.fillColor = kind.1
        }
        CATransaction.commit()
    }
}

// MARK: - Diagnostics (Debug only)

/// One line per event of the strip in the device's log (subsystem of the app, category `strip`), Debug builds only:
/// numbers and days, no content (owner, 2026-11-30: the device showed what the simulator did not).
enum StripLog {
    #if DEBUG
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "de.letzgo.porridge", category: "strip")
    #endif

    /// A press on Today arrived (`way`: tab, title, sidebar, command, picker, link, bar).
    static func todayPressed(_ way: String, returns: Int) {
        #if DEBUG
        logger.notice("today press via \(way, privacy: .public), returns \(returns, privacy: .public)")
        #endif
    }

    /// The strip carried out the way back.
    static func returned(from: String, to: String, animated: Bool) {
        #if DEBUG
        logger.notice("return week \(from, privacy: .public) -> \(to, privacy: .public)\(animated ? " sliding" : " at once", privacy: .public)")
        #endif
    }

    /// The strip came to rest.
    static func rested(week: String, page: Int) {
        #if DEBUG
        logger.notice("rest week \(week, privacy: .public) page \(page, privacy: .public)")
        #endif
    }

    #if DEBUG
    static func frames(_ counter: DayStripFrameCounter) {
        logger.notice("frames \(counter.frames, privacy: .public), dropped \(counter.dropped, privacy: .public), worst \(String(format: "%.1f", counter.worst * 1000), privacy: .public) ms")
    }
    #endif
}
