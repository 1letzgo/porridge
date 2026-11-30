import CoreData
import Foundation
import QuartzCore
import SwiftData
#if os(iOS)
import UIKit
#endif

/// A small record of the first seconds after a start and the first drags of Today's week strip, in every build (Release
/// too), written once to `Library/Caches/strip-diagnostics.txt` in the app's container (overwritten at each start, a few
/// KB), never while the strip moves (owner, 2026-11-30, from the iPhone 17 Pro Max: "Das erste Scrollen der wochenliste
/// direkt nach appstart ist immer noch langsam"; the simulator measured nothing of it). Numbers and fixed names only:
/// nothing of any entry, appointment or calendar. No interface: the file is fetched from the device
/// (`devicectl device copy from --domain-type appDataContainer --domain-identifier de.letzgo.porridge --source
/// Library/Caches/strip-diagnostics.txt`). iPhone and iPad; the Mac never begins it.
///
/// It records until 15 s after the start (up to 60 s while no drag of the strip came yet) or until three drags came to
/// rest: when the strip was first laid out and warmed up, when the first drag began, each drag's frames (dropped, worst)
/// and the time from the touch to the drag and to the first movement, what ran on the main thread (Today's plans, the
/// strip's index and updates, calendar readings, saves and imports of the store, the bodies of the root and of Today,
/// the fetches of the stock, the search index, the widgets, the scan of shared bowls, the reminders' planning), each step
/// of the start (`step`: `PorridgeApp.init`, its first task, `StoreMaintenance.atLaunch`) and every stretch of more than
/// 20 ms in which the main thread did not get back to waiting (a run loop observer); a watchdog on a queue of its own
/// notes each stretch of more than 80 ms with the name of the last timed work begun (`HangWatch`).
@MainActor
final class StripDiagnostics {
    static let shared = StripDiagnostics()

    /// Work on the main thread that is timed.
    enum Work: String, CaseIterable {
        case todayPlan = "today_plan_build"
        case todayStripIndex = "today_strip_index"
        case stripUpdate = "strip_update_uiview"
        case calendarRead = "calendar_read_main"
        case calendarRefresh = "calendar_refresh"
        case calendarWindowApply = "calendar_window_apply"
        /// The body of the app's root (`NotesView`) and of Today (`TodayPage`), each pass (its own part, not its pages).
        case notesViewBody = "notes_view_body"
        case todayPageBody = "today_page_body"
        /// A fetch of the entries, bowls and chats (`NoteStock.reload`).
        case stockReload = "store_reload_fetch"
        /// The search index following the entries (`NoteIndex.refresh`), from its start to its end (awaited, so other
        /// work runs in between: wall time).
        case noteIndexRefresh = "note_index_refresh_wall"
        /// The widgets' copy written (`WidgetSync.publish`) and their actions taken in (`WidgetSync.applyPending`).
        case widgetSyncPublish = "widget_sync_publish"
        case widgetSyncApply = "widget_sync_apply_pending"
        /// The scan of shared bowls (`BowlSharing.scan`).
        case bowlSharingScan = "bowl_sharing_scan"
        /// The reminders of to-dos: the check whether to plan again, and the pass (awaited: wall time).
        case reminderSignature = "todo_reminder_signature"
        case reminderPass = "todo_reminder_pass_wall"
    }

    /// Things that happen and are counted (with when they came first and last).
    enum Event: String, CaseIterable {
        case modelSave = "model_context_save"
        case remoteChange = "store_remote_change"
        case calendarChanged = "calendar_changed_notification"
        case calendarWindowRead = "calendar_window_read_background"
    }

    private struct Timing {
        var count = 0
        var total: Double = 0
        var longest: Double = 0
        var duringDrag = 0
    }

    private struct Drag {
        var touchedAt: Double?
        var beganAt: Double = 0
        var movedAt: Double?
        var restedAt: Double?
        var frames = 0
        var dropped = 0
        var worst: Double = 0
        var hangs = 0
        var held = 0
    }

    private struct Hang {
        var at: Double
        var length: Double
        var drag: Int?
    }

    private(set) var isActive = false
    private var isFinished = false
    /// Uptime at `begin`, and how long the process had run by then (seconds).
    private var startUptime: Double = 0
    private var processAge: Double = 0
    private var timings: [Work: Timing] = [:]
    private var events: [Event: (count: Int, first: Double, last: Double, total: Double)] = [:]
    private var heldCounts: [String: Int] = [:]
    private var marks: [(String, Double)] = []
    private var drags: [Drag] = []
    private var dragging: Drag?
    private var touchedAt: Double?
    private var hangs: [Hang] = []
    private var hangCount = 0
    private var hangTotal: Double = 0
    private var hangLongest: Double = 0
    private var busySince: Double?
    private var observer: CFRunLoopObserver?
    private var notifications: [NSObjectProtocol] = []
    private var counts: [String: Int] = [:]
    /// The steps of the start (`step`), in their order: name, began, length.
    private var steps: [(String, Double, Double)] = []
    /// The watchdog of the main thread (`HangWatch`).
    private let watch = HangWatch()
    #if os(iOS)
    private var frameCounter: DayStripFrameCounter?
    #endif

    static let maxDrags = 3
    static let window: Double = 15
    static let longestWindow: Double = 60
    static let hangThreshold: Double = 0.020
    static let fileName = "strip-diagnostics.txt"

    private let queue = DispatchQueue(label: "strip-diagnostics", qos: .utility)

    private init() {}

    static var fileURL: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent(fileName)
    }

    private var now: Double { CACurrentMediaTime() }

    /// Milliseconds since the process started.
    private func ms(_ uptime: Double) -> Int { Int(((uptime - startUptime) + processAge) * 1000) }
    private func ms(length: Double) -> String { String(format: "%.1f", length * 1000) }

    // MARK: Start and end

    /// At launch, as early as possible (`PorridgeApp.init`).
    func begin() {
        guard !isActive, !isFinished else { return }
        isActive = true
        startUptime = now
        processAge = Self.processAge()
        if let url = Self.fileURL { queue.async { try? FileManager.default.removeItem(at: url) } }
        installHangObserver()
        let center = NotificationCenter.default
        notifications.append(center.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { StripDiagnostics.shared.event(.modelSave) }
        })
        notifications.append(AppContainer.records.observeRemoteChanges {
            MainActor.assumeIsolated { StripDiagnostics.shared.event(.remoteChange) }
        })
        notifications.append(center.addObserver(forName: CalendarAccess.changedNotification, object: CalendarAccess.eventStore, queue: .main) { _ in
            MainActor.assumeIsolated { StripDiagnostics.shared.event(.calendarChanged) }
        })
        #if os(iOS)
        notifications.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { StripDiagnostics.shared.finish(reason: "background") }
        })
        #endif
        scheduleDeadline(after: Self.window)
    }

    private func scheduleDeadline(after seconds: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            MainActor.assumeIsolated { StripDiagnostics.shared.deadlinePassed() }
        }
    }

    private func deadlinePassed() {
        guard isActive else { return }
        let age = now - startUptime
        if drags.isEmpty, dragging == nil, age < Self.longestWindow {
            // No drag yet: wait for the first one, a while longer.
            return scheduleDeadline(after: min(5, Self.longestWindow - age))
        }
        if dragging != nil { return } // finished when it came to rest
        finishAtRest(reason: drags.isEmpty ? "no-drag" : "time")
    }

    /// `finish`, once the strip stands still (never during a drag, also not one after the three recorded).
    private func finishAtRest(reason: String) {
        DayStripMotion.shared.afterMotion("diagnostics-finish") { StripDiagnostics.shared.finish(reason: reason) }
    }

    /// Stops recording and writes the file (off the main thread).
    func finish(reason: String) {
        guard isActive else { return }
        isActive = false
        isFinished = true
        if let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
        observer = nil
        watch.stop()
        notifications.forEach(NotificationCenter.default.removeObserver)
        notifications = []
        #if os(iOS)
        frameCounter?.stop()
        frameCounter = nil
        #endif
        let text = report(reason: reason)
        guard let url = Self.fileURL else { return }
        queue.async { try? Data(text.utf8).write(to: url, options: .atomic) }
    }

    // MARK: Recording

    /// Times `work` on the main thread.
    func measure<T>(_ work: Work, _ body: () throws -> T) rethrows -> T {
        guard isActive else { return try body() }
        let began = now
        watch.crumb(work.rawValue)
        defer { record(work, length: now - began) }
        return try body()
    }

    /// Times awaited work (wall time: other work runs while it waits).
    func measure<T>(_ work: Work, _ body: () async throws -> T) async rethrows -> T {
        guard isActive else { return try await body() }
        let began = now
        watch.crumb(work.rawValue)
        defer { record(work, length: now - began) }
        return try await body()
    }

    /// Times one step of the start (`PorridgeApp.init`, its first task, `StoreMaintenance.atLaunch`): a fixed name.
    func step<T>(_ name: String, _ body: () throws -> T) rethrows -> T {
        guard isActive else { return try body() }
        let began = now
        watch.crumb(name)
        defer { steps.append((name, began, now - began)) }
        return try body()
    }

    /// An awaited step of the start (wall time).
    func step<T>(_ name: String, _ body: () async throws -> T) async rethrows -> T {
        guard isActive else { return try await body() }
        let began = now
        watch.crumb(name)
        defer { steps.append((name, began, now - began)) }
        return try await body()
    }

    func record(_ work: Work, length: Double) {
        guard isActive else { return }
        var timing = timings[work] ?? Timing()
        timing.count += 1
        timing.total += length
        timing.longest = max(timing.longest, length)
        if dragging != nil { timing.duringDrag += 1 }
        timings[work] = timing
    }

    func event(_ event: Event, length: Double = 0) {
        guard isActive else { return }
        let at = now
        if var known = events[event] {
            known.count += 1
            known.last = at
            known.total += length
            events[event] = known
        } else {
            events[event] = (1, at, at, length)
        }
    }

    /// Something waited for the strip to rest (`DayStripMotion`).
    func held(_ key: String) {
        guard isActive else { return }
        let name = key.hasPrefix("wait-") ? "wait" : key
        heldCounts[name, default: 0] += 1
        dragging?.held += 1
    }

    /// A moment of the strip ("strip_first_layout", "strip_warmup_done"), the first time only.
    func mark(_ name: String) {
        guard isActive, !marks.contains(where: { $0.0 == name }) else { return }
        marks.append((name, now))
    }

    /// A number worth knowing (how many entries Today had, how many appointments the window holds), the last one given.
    func count(_ name: String, _ value: Int) {
        guard isActive else { return }
        counts[name] = value
    }

    // MARK: Drags of the strip

    func touched(at uptime: Double) {
        guard isActive else { return }
        touchedAt = uptime
    }

    func dragBegan() {
        guard isActive, dragging == nil, drags.count < Self.maxDrags else { return }
        mark("first_drag_began")
        dragging = Drag(touchedAt: touchedAt, beganAt: now)
        touchedAt = nil
        #if os(iOS)
        frameCounter = DayStripFrameCounter()
        #endif
    }

    func dragMoved() {
        guard isActive, dragging != nil, dragging?.movedAt == nil else { return }
        dragging?.movedAt = now
    }

    func dragRested() {
        guard isActive, var drag = dragging else { return }
        drag.restedAt = now
        #if os(iOS)
        if let frameCounter {
            frameCounter.stop()
            drag.frames = frameCounter.frames
            drag.dropped = frameCounter.dropped
            drag.worst = frameCounter.worst
        }
        frameCounter = nil
        #endif
        dragging = nil
        drags.append(drag)
        if drags.count >= Self.maxDrags || now - startUptime >= Self.window {
            // Written in a later pass, with the strip at rest.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                MainActor.assumeIsolated {
                    let diagnostics = StripDiagnostics.shared
                    if diagnostics.dragging == nil { diagnostics.finishAtRest(reason: diagnostics.drags.count >= Self.maxDrags ? "drags" : "time") }
                }
            }
        }
    }

    // MARK: The main thread

    private func installHangObserver() {
        let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
        let observer = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, activities, true, 0) { _, activity in
            MainActor.assumeIsolated { StripDiagnostics.shared.runLoop(activity) }
        }
        if let observer { CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes) }
        self.observer = observer
        // Busy from the start until the run loop first waits.
        busySince = now
        watch.busy(since: now)
        watch.start()
    }

    private func runLoop(_ activity: CFRunLoopActivity) {
        guard isActive else { return }
        if activity == .afterWaiting {
            busySince = now
            watch.busy(since: busySince)
        } else if activity == .beforeWaiting, let since = busySince {
            busySince = nil
            watch.busy(since: nil)
            let length = now - since
            guard length > Self.hangThreshold else { return }
            hangCount += 1
            hangTotal += length
            hangLongest = max(hangLongest, length)
            if dragging != nil { dragging?.hangs += 1 }
            if hangs.count < 40 { hangs.append(Hang(at: since, length: length, drag: dragging != nil ? drags.count + 1 : nil)) }
        }
    }

    // MARK: The file

    private func report(reason: String) -> String {
        var lines: [String] = []
        lines.append("porridge strip diagnostics 1")
        #if DEBUG
        lines.append("build Debug")
        #else
        lines.append("build Release")
        #endif
        let info = Bundle.main.infoDictionary
        lines.append("version \(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))")
        lines.append("device \(Self.machine()) os \(ProcessInfo.processInfo.operatingSystemVersionString)")
        lines.append("ended \(reason) at_ms \(ms(now))")
        lines.append("process_age_at_begin_ms \(Int(processAge * 1000))")
        lines.append("")
        lines.append("# moments, ms since the process started")
        for (name, at) in marks { lines.append("\(name) \(ms(at))") }
        lines.append("")
        lines.append("# counts")
        for name in counts.keys.sorted() { lines.append("\(name) \(counts[name] ?? 0)") }
        lines.append("")
        lines.append("# drags: began_ms touch_to_drag_ms touch_to_move_ms drag_to_move_ms length_ms frames dropped worst_ms hangs held")
        for (number, drag) in drags.enumerated() {
            let touchToDrag = drag.touchedAt.map { ms(length: drag.beganAt - $0) } ?? "-"
            let touchToMove = zip2(drag.touchedAt, drag.movedAt).map { ms(length: $1 - $0) } ?? "-"
            let dragToMove = drag.movedAt.map { ms(length: $0 - drag.beganAt) } ?? "-"
            let length = drag.restedAt.map { ms(length: $0 - drag.beganAt) } ?? "-"
            lines.append("drag\(number + 1) \(ms(drag.beganAt)) \(touchToDrag) \(touchToMove) \(dragToMove) \(length) \(drag.frames) \(drag.dropped) \(ms(length: drag.worst)) \(drag.hangs) \(drag.held)")
        }
        lines.append("")
        lines.append("# main thread work: name count total_ms max_ms during_drag")
        for work in Work.allCases {
            let timing = timings[work] ?? Timing()
            lines.append("\(work.rawValue) \(timing.count) \(ms(length: timing.total)) \(ms(length: timing.longest)) \(timing.duringDrag)")
        }
        lines.append("")
        lines.append("# steps of the start: name began_ms length_ms")
        for (name, began, length) in steps { lines.append("step \(name) \(ms(began)) \(ms(length: length))") }
        lines.append("")
        lines.append("# events: name count first_ms last_ms total_ms")
        for event in Event.allCases {
            if let known = events[event] {
                lines.append("\(event.rawValue) \(known.count) \(ms(known.first)) \(ms(known.last)) \(ms(length: known.total))")
            } else {
                lines.append("\(event.rawValue) 0 - - 0")
            }
        }
        lines.append("")
        lines.append("# held until the strip rested: name count")
        for name in heldCounts.keys.sorted() { lines.append("\(name) \(heldCounts[name] ?? 0)") }
        lines.append("")
        lines.append("# main thread busy > 20 ms: count total_ms max_ms")
        lines.append("hangs \(hangCount) \(ms(length: hangTotal)) \(ms(length: hangLongest))")
        lines.append("# each (first 40): began_ms length_ms drag (the drag under way when it ended, - none)")
        for hang in hangs { lines.append("hang \(ms(hang.at)) \(ms(length: hang.length)) \(hang.drag.map(String.init) ?? "-")") }
        lines.append("")
        lines.append("# main thread busy > 80 ms seen by the watchdog (first 40): began_ms seen_after_ms last_begun (the last timed work or step begun before it was seen)")
        for stall in watch.stalls() { lines.append("stall \(ms(stall.since)) \(ms(length: stall.seenAfter)) \(stall.crumb)") }
        return lines.joined(separator: "\n") + "\n"
    }

    private func zip2(_ a: Double?, _ b: Double?) -> (Double, Double)? {
        guard let a, let b else { return nil }
        return (a, b)
    }

    /// How long the process had run (seconds), from its start time.
    private static func processAge() -> Double {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0 else { return 0 }
        let started = info.kp_proc.p_un.__p_starttime
        let start = Double(started.tv_sec) + Double(started.tv_usec) / 1_000_000
        return max(0, Date().timeIntervalSince1970 - start)
    }

    /// The hardware model ("iPhone18,2").
    private static func machine() -> String {
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: &system.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}

/// A watchdog of the main thread for the diagnostics: a timer on a queue of its own looks every 20 ms whether the main
/// thread has been busy (not back to waiting) for more than 80 ms, and notes when that stretch began and the name of the
/// last timed work begun (a "breadcrumb"), once per stretch. No stacks are read.
final class HangWatch: @unchecked Sendable {
    struct Stall {
        let since: Double
        let seenAfter: Double
        let crumb: String
    }

    static let threshold: Double = 0.080
    static let maxStalls = 40

    private let lock = NSLock()
    private var busySince: Double?
    private var reported = false
    private var lastCrumb = "-"
    private var found: [Stall] = []
    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "strip-diagnostics-watch", qos: .userInitiated)

    func start() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .milliseconds(20), repeating: .milliseconds(20), leeway: .milliseconds(5))
        timer.setEventHandler { [weak self] in self?.look() }
        lock.withLock { self.timer = timer }
        timer.resume()
    }

    func stop() {
        lock.withLock {
            timer?.cancel()
            timer = nil
        }
    }

    /// The main thread is busy since then; nil: it waits again.
    func busy(since: Double?) {
        lock.withLock {
            busySince = since
            reported = false
        }
    }

    func crumb(_ name: String) {
        lock.withLock { lastCrumb = name }
    }

    func stalls() -> [Stall] {
        lock.withLock { found }
    }

    private func look() {
        let now = CACurrentMediaTime()
        lock.withLock {
            guard let since = busySince, !reported, now - since > Self.threshold, found.count < Self.maxStalls else { return }
            reported = true
            found.append(Stall(since: since, seenAfter: now - since, crumb: lastCrumb))
        }
    }
}

#if os(iOS)
/// Counts the frames of a drag of the strip and those that came late (a `CADisplayLink`; for the diagnostics in every
/// build, and the strip's log in Debug builds).
final class DayStripFrameCounter: NSObject {
    private(set) var frames = 0
    private(set) var dropped = 0
    /// The longest time between two frames, in seconds.
    private(set) var worst: CFTimeInterval = 0
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0

    override init() {
        super.init()
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        let expected = link.targetTimestamp - link.timestamp
        if last > 0, expected > 0 {
            let gap = link.timestamp - last
            worst = max(worst, gap)
            dropped += max(0, Int((gap / expected).rounded()) - 1)
        }
        last = link.timestamp
        frames += 1
    }

    func stop() {
        link?.invalidate()
        link = nil
    }
}
#endif
