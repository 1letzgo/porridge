import Foundation
import Observation
import Synchronization

/// Whether Today's week strip is being dragged or still gliding (iPhone, iPad; on the Mac it never moves), and the work
/// that waits for it to stand still: nothing in SwiftUI is drawn again and no reading of the calendar, no planning of
/// reminders and no scan of shared bowls runs on the main thread while it moves; all of it follows once it came to rest,
/// in the next pass of the run loop (owner, 2026-11-30, from the iPhone 17 Pro Max: "Das erste Scrollen der wochenliste
/// direkt nach appstart ist immer noch langsam": right after a start the sync, the calendar and Today's first rounds
/// all ran in the frames of the first drag).
@MainActor
@Observable
final class DayStripMotion {
    static let shared = DayStripMotion()

    /// The strip is dragged or glides.
    @ObservationIgnored private(set) var isMoving = false
    /// Changes when the strip came to rest after a drawing of Today was held back (`holdsView`), so Today is drawn then.
    private(set) var settled = 0

    @ObservationIgnored private var waiting: [String: @MainActor () -> Void] = [:]
    @ObservationIgnored private var order: [String] = []
    /// Asks the strip whether it still moves (a drag whose end never reached it: the strip left the window).
    @ObservationIgnored private var probe: (() -> Bool)?
    @ObservationIgnored private var probeScheduled = false

    private init() {}

    /// A drag of the strip began. `stillMoving` is asked now and then, in case the end never comes.
    func began(stillMoving: @escaping () -> Bool) {
        probe = stillMoving
        guard !isMoving else { return }
        isMoving = true
        StripHold.shared.began()
        scheduleProbe()
    }

    /// The strip stands on a page again: what waited runs in the next pass of the run loop, then Today is drawn if it
    /// was held back.
    func ended() {
        guard isMoving else { return }
        isMoving = false
        probe = nil
        let work = order.compactMap { waiting[$0] }
        waiting = [:]
        order = []
        let drawsAgain = StripHold.shared.ended()
        if drawsAgain { StripDiagnostics.shared.held("today-view") }
        guard !work.isEmpty || drawsAgain else { return }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                for item in work { item() }
                if drawsAgain { DayStripMotion.shared.settled &+= 1 }
            }
        }
    }

    /// Runs `work` now, or once the strip came to rest; work of the same `key` waiting already runs only once (the last
    /// one given).
    func afterMotion(_ key: String, _ work: @escaping @MainActor () -> Void) {
        guard isMoving else { return work() }
        if waiting[key] == nil { order.append(key) }
        waiting[key] = work
        StripDiagnostics.shared.held(key)
    }

    /// Waits until the strip is at rest (at once when it is).
    func waitForRest() async {
        guard isMoving else { return }
        let key = "wait-" + UUID().uuidString
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            afterMotion(key) { continuation.resume() }
        }
    }

    /// For Today's `==`: true while the strip moves (Today is not drawn again then; it is once the strip rests). Safe on
    /// any thread (`StripHold`).
    nonisolated func holdsView() -> Bool {
        StripHold.shared.holdsView()
    }

    private func scheduleProbe() {
        guard !probeScheduled else { return }
        probeScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            MainActor.assumeIsolated {
                let motion = DayStripMotion.shared
                motion.probeScheduled = false
                guard motion.isMoving else { return }
                if motion.probe?() ?? false { motion.scheduleProbe() } else { motion.ended() }
            }
        }
    }
}

/// Whether Today's drawing is held, for Today's `==` (`HeldTodayPage`): SwiftUI may compare views off the main thread
/// (asynchronous rendering), so this is not on the main actor but behind a lock. The strip's start and rest
/// (`DayStripMotion`, main thread) set it; a hold counts only while the strip moves, and its rest takes the hold back
/// in the same step, so a comparison after the rest is never held and none during the motion is forgotten (a crash in
/// the test session of 2026-12-01: `MainActor.assumeIsolated` in `TodayPage.==` on SwiftUI's render thread).
final class StripHold: Sendable {
    static let shared = StripHold()

    private struct State {
        var isMoving = false
        var held = false
    }

    private let state = Mutex(State())

    /// The strip began to move.
    func began() {
        state.withLock { $0.isMoving = true }
    }

    /// The strip came to rest: whether a drawing of Today was held meanwhile (then it is drawn now).
    func ended() -> Bool {
        state.withLock { state in
            let held = state.held
            state = State()
            return held
        }
    }

    /// True (and remembered) while the strip moves; on any thread.
    func holdsView() -> Bool {
        state.withLock { state in
            guard state.isMoving else { return false }
            state.held = true
            return true
        }
    }
}
