import XCTest
@testable import Porridge

/// What waits for Today's week strip to rest (`DayStripMotion`): runs at once at rest, after the drag otherwise, each
/// key once; Today is held only while the strip moves and drawn again after.
@MainActor
final class DayStripMotionTests: XCTestCase {
    override func tearDown() {
        DayStripMotion.shared.ended()
        super.tearDown()
    }

    func testWorkRunsAtOnceAtRest() {
        var ran = 0
        DayStripMotion.shared.afterMotion("test") { ran += 1 }
        XCTAssertEqual(ran, 1)
        XCTAssertFalse(DayStripMotion.shared.holdsView())
    }

    func testWorkWaitsForTheDragAndRunsOncePerKey() {
        let motion = DayStripMotion.shared
        var calls: [String] = []
        motion.began { true }
        XCTAssertTrue(motion.isMoving)
        motion.afterMotion("a") { calls.append("a1") }
        motion.afterMotion("b") { calls.append("b") }
        motion.afterMotion("a") { calls.append("a2") }
        XCTAssertTrue(motion.holdsView())
        XCTAssertEqual(calls, [], "nothing while the strip moves")
        let settled = motion.settled
        let done = expectation(description: "after rest")
        motion.ended()
        XCTAssertFalse(motion.isMoving)
        DispatchQueue.main.async {
            XCTAssertEqual(calls, ["a2", "b"], "the last work of a key, in the order the keys came")
            XCTAssertEqual(motion.settled, settled + 1, "Today is drawn again")
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }

    func testARestWithNothingHeldDrawsNothingAgain() {
        let motion = DayStripMotion.shared
        let settled = motion.settled
        motion.began { true }
        motion.ended()
        let done = expectation(description: "next pass")
        DispatchQueue.main.async {
            XCTAssertEqual(motion.settled, settled)
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }

    func testAStripThatLeftEndsTheMotion() {
        let motion = DayStripMotion.shared
        var ran = false
        motion.began { false }
        motion.afterMotion("left") { ran = true }
        let done = expectation(description: "probe")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) {
            XCTAssertFalse(motion.isMoving)
            XCTAssertTrue(ran)
            done.fulfill()
        }
        wait(for: [done], timeout: 3)
    }

    /// Today's `==` may run on SwiftUI's render thread (a crash in the test session of 2026-12-01: it asserted the main
    /// actor): compared off the main thread it neither crashes nor loses a hold, and a press, another day or another
    /// entry chosen is never held.
    func testTodaysComparisonRunsOffTheMainThread() {
        let motion = DayStripMotion.shared
        func page(returns: Int = 0, day: Date? = nil, selection: UUID? = nil) -> HeldTodayPage {
            let today = TodayPage(notes: [], day: .constant(day), returns: returns, selection: .constant(selection),
                                  onRemove: { _ in }, onRecord: { _ in }, onNewNote: { _ in }, onNewTodo: { _ in })
            return HeldTodayPage(page: today, returns: returns, day: day, selection: selection)
        }
        let pages = (a: page(), b: page(), pressed: page(returns: 1), otherDay: page(day: Date(timeIntervalSince1970: 0)),
                     chosen: page(selection: UUID()))
        func compare() -> [Bool] {
            let done = expectation(description: "compared off the main thread")
            nonisolated(unsafe) var results: [Bool] = []
            DispatchQueue.global(qos: .userInteractive).async {
                XCTAssertFalse(Thread.isMainThread)
                let p = pages
                results = [p.a == p.b, p.a == p.pressed, p.a == p.otherDay, p.a == p.chosen]
                done.fulfill()
            }
            wait(for: [done], timeout: 2)
            return results
        }
        XCTAssertEqual(compare(), [false, false, false, false], "at rest Today is always drawn again")
        let settled = motion.settled
        motion.began { true }
        XCTAssertEqual(compare(), [true, false, false, false], "held while the strip moves, unless something was pressed or chosen")
        let drawn = expectation(description: "drawn after the rest")
        motion.ended()
        DispatchQueue.main.async {
            XCTAssertEqual(motion.settled, settled + 1, "the hold from the render thread draws Today again at rest")
            drawn.fulfill()
        }
        wait(for: [drawn], timeout: 2)
        XCTAssertEqual(compare(), [false, false, false, false])
    }
}
