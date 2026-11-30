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
}
