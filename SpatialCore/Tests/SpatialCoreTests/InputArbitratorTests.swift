import XCTest
@testable import SpatialCore

final class InputArbitratorTests: XCTestCase {
    func testHandToTouchToHandNoJump() {
        let arb = InputArbitrator(initialPosition: Vec2(x: 100, y: 100))
        // Hand acquires: anchor glides, no jump at t=0.
        let p0 = arb.absoluteUpdate(.hand, raw: Vec2(x: 200, y: 100), now: 0)
        XCTAssertEqual(p0!.x, 100, accuracy: 1e-9) // still at old spot at acquire instant
        let p1 = arb.absoluteUpdate(.hand, raw: Vec2(x: 200, y: 100), now: 0.12)
        XCTAssertEqual(p1!.x, 200, accuracy: 1e-9) // fully caught up after decay

        // Touch preempts instantly and lands on the touch point after decay.
        let t0 = arb.absoluteUpdate(.touch, raw: Vec2(x: 50, y: 50), now: 0.2)
        XCTAssertEqual(arb.activeSource, .touch)
        XCTAssertEqual(t0!.x, 200, accuracy: 1e-9)
        let t1 = arb.absoluteUpdate(.touch, raw: Vec2(x: 50, y: 50), now: 0.4)
        XCTAssertEqual(t1, Vec2(x: 50, y: 50))

        // Hand (lower priority) must wait for idle timeout after touch release.
        arb.release(.touch)
        let h0 = arb.absoluteUpdate(.hand, raw: Vec2(x: 60, y: 60), now: 0.45)
        // After explicit release there is no owner, so hand may acquire;
        // anchor starts from the touch point (50,50) -> no jump.
        XCTAssertEqual(h0!.x, 50, accuracy: 1e-9)
    }

    func testLowerPriorityWaitsForIdle() {
        let arb = InputArbitrator(initialPosition: .zero)
        _ = arb.absoluteUpdate(.touch, raw: Vec2(x: 10, y: 10), now: 0)
        // Touch still active & recent: hand refused.
        XCTAssertNil(arb.absoluteUpdate(.hand, raw: Vec2(x: 20, y: 20), now: 0.2))
        XCTAssertEqual(arb.activeSource, .touch)
        // 500 ms idle: hand takes over.
        _ = arb.absoluteUpdate(.hand, raw: Vec2(x: 20, y: 20), now: 0.6)
        XCTAssertEqual(arb.activeSource, .hand)
    }

    func testHigherPriorityPreemptsInstantly() {
        let arb = InputArbitrator(initialPosition: .zero)
        _ = arb.absoluteUpdate(.hand, raw: Vec2(x: 10, y: 10), now: 0)
        _ = arb.absoluteUpdate(.gamepad, delta: Vec2(x: 5, y: 0), now: 0.01)
        XCTAssertEqual(arb.activeSource, .gamepad)
    }

    func testPressLockBlocksSwitchAndWatchdogForcesRelease() {
        let arb = InputArbitrator(initialPosition: .zero)
        _ = arb.absoluteUpdate(.hand, raw: Vec2(x: 10, y: 10), now: 0)
        XCTAssertTrue(arb.setPressed(true, from: .hand, now: 0.01))
        // Even touch (highest) is refused while a press is locked.
        XCTAssertNil(arb.absoluteUpdate(.touch, raw: Vec2(x: 99, y: 99), now: 0.05))
        // Non-owner cannot release.
        XCTAssertFalse(arb.setPressed(false, from: .touch, now: 0.06))
        // After the 3 s watchdog the press is forced open and touch wins.
        let p = arb.absoluteUpdate(.touch, raw: Vec2(x: 99, y: 99), now: 3.2)
        XCTAssertNotNil(p)
        XCTAssertEqual(arb.activeSource, .touch)
        XCTAssertFalse(arb.isPressed)
    }

    func testRelativeIntegratesFromCurrent() {
        let arb = InputArbitrator(initialPosition: Vec2(x: 100, y: 100))
        let p = arb.relativeUpdate(.gamepad, delta: Vec2(x: 3, y: -2), now: 0)
        XCTAssertEqual(p, Vec2(x: 103, y: 98))
    }
}
