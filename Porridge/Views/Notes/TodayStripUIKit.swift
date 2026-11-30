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
final class DayStripUIView: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    /// A tap on a day.
    var onPick: (Date) -> Void = { _ in }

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
    private var laidOutSize = CGSize.zero
    /// The steps of the warm-up still to come, one per pass of the run loop with the strip at rest (`warmUp`); nil
    /// before it began.
    private var warmUpSteps: [WarmUpStep]?
    private let haptics = UISelectionFeedbackGenerator()
    /// "MON" by weekday (1: Sunday), as `DayStrip.weekday` writes it, kept for every week after (`weekdayText`).
    private var weekdayTexts: [Int: String] = [:]
    #if DEBUG
    private var frames: DayStripFrameCounter?
    #endif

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

    /// As high as a week (the same as with the circle before the day's mark became a rounded rectangle): the weekday,
    /// a 44 pt box, the dots, 6 pt above and below (the weekend's wash reaches that far), 6 pt under it. The mark with
    /// its ring of what is done sits in the middle of it (`DayStripDayView.layoutSubviews`).
    static var height: CGFloat {
        DayStripDayView.washMargin + DayStripDayView.weekdayFont.lineHeight + 3 + DayStripDayView.circleBox + 3 + 5
            + DayStripDayView.washMargin + 6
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
        if drawn { configureVisibleCells() }
        if new.returns != seenReturns {
            // A press on Today: always, whatever the strip thinks it shows and whatever it is doing.
            seenReturns = new.returns
            show(new.shown, command: true)
        } else if !calendar.isDate(old.shown, inSameDayAs: new.shown) {
            show(new.shown, command: false)
        }
        if old.reportsDropPlaces != new.reportsDropPlaces { updateDropPlaces() }
    }

    /// The week of `day` into sight: a week or two away sliding, further (or with Reduce Motion) at once. Five days
    /// stand around the day shown: they start again from it. `command`: a press on Today; a drag or a glide going on is
    /// stopped first, and the strip is put on the page even when it seems to be there.
    private func show(_ day: Date, command: Bool) {
        let target = DayStrip.weeks(from: anchor, to: day)
        guard !isNarrow, DayStrip.clampedPage(target) == target, laidOutSize.width > 0 else {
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
        guard laidOutSize.width > 0 else { return }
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

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = bounds.size
        guard size.width > 0, size.height > 0 else { return }
        collectionView.frame = bounds
        guard size != laidOutSize else { return }
        let narrow = size.width < DayStrip.fiveDayWidth
        let page = narrow != isNarrow ? 0 : restPage
        if narrow != isNarrow, let model {
            anchor = Calendar.current.startOfDay(for: model.shown)
        }
        isNarrow = narrow
        laidOutSize = size
        restPage = page
        layout.invalidateLayout()
        collectionView.reloadData()
        // Put on its week before the cells are made: only that week is built (not the first page's as well).
        collectionView.contentOffset = offset(for: page)
        collectionView.layoutIfNeeded()
        StripDiagnostics.shared.mark("strip_first_layout")
        warmUp()
    }

    /// What the first drags after a start did for the first time, done before with the strip at rest, one step per pass
    /// of the run loop (a few milliseconds each), never during a drag (owner, 2026-11-30, from the iPhone 17 Pro Max:
    /// "Direkt zum starten ist das Scrollen in der Wochenmitte noch Hackelig"; measured in the simulator).
    private enum WarmUpStep {
        /// The week before the one in sight, in the second cell: the first reuse of a week cell and the first week
        /// configured again (other days, labels, wash, dots) cost 5 to 43 ms in the first drag back.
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
        guard warmUpSteps == nil, laidOutSize.width > 0, window != nil else { return }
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
        DayStrip.pages.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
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

    // MARK: Coming to rest

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        // Nothing else on the main thread until it rests (`DayStripMotion`).
        DayStripMotion.shared.began { [weak self] in
            guard let self, self.window != nil else { return false }
            return self.collectionView.isTracking || self.collectionView.isDragging || self.collectionView.isDecelerating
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
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { cameToRest(byFinger: true) }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        cameToRest(byFinger: true)
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        cameToRest(byFinger: false)
    }

    /// The tick when a drag comes to rest on another week; nothing is reported outside (no one needs the week in sight).
    private func cameToRest(byFinger: Bool) {
        let page = currentPage
        if byFinger, page != restPage { haptics.selectionChanged() }
        restPage = page
        StripLog.rested(week: weekKey(page), page: page)
        #if DEBUG
        finishFrameCount()
        #endif
        StripDiagnostics.shared.dragRested()
        DayStripMotion.shared.ended()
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

    /// The day under a point of the strip (its own coordinates), for the drop on the iPhone's strip.
    func dayKey(at point: CGPoint) -> String? {
        let inCollection = convert(point, to: collectionView)
        for cell in collectionView.visibleCells {
            guard let cell = cell as? DayStripWeekCell else { continue }
            if let key = cell.dayKey(at: convert(point, to: cell)), cell.frame.contains(inCollection) { return key }
        }
        return nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // Taken away in the middle of a drag: what waited for it runs now.
        if window == nil { DayStripMotion.shared.ended() }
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
        return collectionView.visibleCells.flatMap { cell -> [DayDragState.Place] in
            guard let cell = cell as? DayStripWeekCell else { return [] }
            return cell.dayViews.compactMap { view in
                guard !view.isHidden, let key = view.key else { return nil }
                let frame = view.convert(view.bounds, to: window).intersection(convert(bounds, to: window))
                guard !frame.isNull, frame.width > 1 else { return nil }
                return DayDragState.Place(space: DayDropSpace.today, id: "strip-" + key, target: .day(key), frame: frame)
            }
        }
    }

    deinit {
        let key = "strip-\(ObjectIdentifier(self).hashValue)"
        Task { @MainActor in DayDragState.shared.placeProviders[key] = nil }
    }
}

/// The strip's scroll view: a touch on a day (a control) may still become a drag of the strip.
private final class DayStripCollectionView: UICollectionView {
    override func touchesShouldCancel(in view: UIView) -> Bool { true }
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
        let weekend = DayStrip.weekendShapes(days)
        for (index, view) in dayViews.enumerated() {
            guard index < days.count else {
                view.isHidden = true
                continue
            }
            view.isHidden = false
            let day = days[index]
            let key = Todos.dueKey(day.date)
            view.show(day, key: key, weekday: strip.weekdayText(day.date), isToday: TodayDay.isToday(day.date, now: now), isShown: key == shownKey,
                      weekend: weekend[index], isTargeted: key == targetedKey, now: now)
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

// MARK: - A day

/// One day of the strip: "MON" over its number, the dots under them, on the weekend a light wash shared with the weekend
/// day beside it. The day shown is a filled sky rectangle with rounded corners around weekday and number together, both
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
    /// The weekend's wash above the weekday and below the dots (owner, 2026-11-30: "Markierung Wochenende oben und
    /// unten minimal mehr Padding um Werte"; before 2 pt).
    static let washMargin: CGFloat = 6
    /// The mark around weekday and number: at most this wide, 6 pt of room above the weekday and below the number.
    static let markWidth: CGFloat = 44
    static let markPadding: CGFloat = 6
    static let markRadius: CGFloat = 12
    /// Today's ring of what is done (and the drop's outline) this far outside the mark.
    static let ringOutset: CGFloat = 3.5

    var onTap: () -> Void = {}
    var onStep: (Int) -> Void = { _ in }
    private(set) var key: String?

    private let wash = UIView()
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
    private var weekend: DayStrip.WeekendShape?

    private static let sky = UIColor(named: "BrandSky") ?? .systemTeal
    private static let skyText = UIColor(named: "BrandSkyText") ?? .systemTeal
    private static let onFill = UIColor(named: "BrandOnFill") ?? .black
    private static let navy = UIColor(named: "BrandNavy") ?? .systemIndigo
    private static let task = UIColor(named: "BrandTask") ?? .systemGreen

    override init(frame: CGRect) {
        super.init(frame: frame)
        wash.isUserInteractionEnabled = false
        wash.layer.cornerCurve = .continuous
        wash.layer.cornerRadius = 14
        addSubview(wash)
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

    /// Previous Week / Next Week, made when VoiceOver first asks.
    private lazy var stepActions = [
        UIAccessibilityCustomAction(name: String(localized: "Previous Week")) { [weak self] _ in self?.onStep(-1); return true },
        UIAccessibilityCustomAction(name: String(localized: "Next Week")) { [weak self] _ in self?.onStep(1); return true },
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
        didSet { content.alpha = isHighlighted ? 0.55 : 1 }
    }

    func show(_ day: DayStrip.Day, key: String, weekday: String, isToday: Bool, isShown: Bool, weekend: DayStrip.WeekendShape?,
              isTargeted: Bool, now: Date) {
        let changed = self.day != day || weekdayLabel.attributedText?.string != weekday || self.isToday != isToday || self.isShown != isShown || self.weekend != weekend
            || self.isTargeted != isTargeted || self.key != key
        self.key = key
        accessibilityIdentifier = "TodayStripDay-" + key
        self.now = now
        accessibilityTraits = isShown ? [.button, .selected] : .button
        guard changed else { return }
        self.day = day
        self.isToday = isToday
        self.isShown = isShown
        self.weekend = weekend
        self.isTargeted = isTargeted
        weekdayLabel.attributedText = NSAttributedString(string: weekday, attributes: [
            .font: Self.weekdayFont, .kern: 0.2,
        ])
        numberLabel.text = DayStrip.number(day.date)
        wash.isHidden = weekend == nil
        if let weekend {
            var corners: CACornerMask = []
            if !weekend.joinsPrevious { corners.formUnion([.layerMinXMinYCorner, .layerMinXMaxYCorner]) }
            if !weekend.joinsNext { corners.formUnion([.layerMaxXMinYCorner, .layerMaxXMaxYCorner]) }
            wash.layer.maskedCorners = corners
        }
        applyColors()
        setNeedsLayout()
    }

    /// The mark's rectangle in a day of `bounds`: as high as weekday and number with their room, at most `markWidth`
    /// wide and 12 pt narrower than the day (its ring keeps clear of the neighbours), the mark, its ring and the dots in
    /// the middle of the day.
    static func markRect(in bounds: CGRect) -> CGRect {
        let height = markPadding + weekdayFont.lineHeight + 2 + numberFont.lineHeight + markPadding
        let width = min(markWidth, max(bounds.width - 12, 30))
        let used = ringOutset + height + ringOutset + 3 + 5
        let top = max(0, (bounds.height - used) / 2) + ringOutset
        return CGRect(x: (bounds.width - width) / 2, y: top, width: width, height: height).integral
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
        wash.frame = bounds
        content.frame = bounds
        let mark = Self.markRect(in: bounds)
        let weekdayHeight = Self.weekdayFont.lineHeight
        weekdayLabel.frame = CGRect(x: 0, y: mark.minY + Self.markPadding, width: bounds.width, height: weekdayHeight)
        numberLabel.frame = CGRect(x: 0, y: weekdayLabel.frame.maxY + 2, width: bounds.width, height: Self.numberFont.lineHeight)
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
        let y = mark.maxY + Self.ringOutset + 3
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
        wash.backgroundColor = UIColor.label.resolvedColor(with: traits).withAlphaComponent(0.05)
        // Navy on the filled mark (the sky's own text color, as on every sky fill: about 6:1, where white reached 2.3:1),
        // sky for today, else grey over black (the weekend's number grey too).
        let markText: UIColor? = isShown ? Self.onFill : isToday ? Self.skyText : nil
        weekdayLabel.textColor = markText ?? .secondaryLabel
        numberLabel.textColor = markText ?? (weekend != nil ? .secondaryLabel : .label)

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
