import XCTest
@testable import SpatialCore

final class PinchStateMachineTests: XCTestCase {
    func testConfirmedPinchEmitsBeganWithFirstCrossingTime() {
        let fsm = PinchStateMachine(confirmFrames: 3)
        XCTAssertNil(fsm.update(ratio: 0.9, now: 0.0))
        XCTAssertNil(fsm.update(ratio: 0.2, now: 0.016))
        XCTAssertNil(fsm.update(ratio: 0.2, now: 0.033))
        guard case .began(let startedAt)? = fsm.update(ratio: 0.2, now: 0.05) else {
            return XCTFail("expected began")
        }
        XCTAssertEqual(startedAt, 0.016, accuracy: 1e-9) // latch point ~100ms window source
    }

    func testTwoFrameBlipDoesNotClick() {
        let fsm = PinchStateMachine(confirmFrames: 3)
        _ = fsm.update(ratio: 0.1, now: 0)
        _ = fsm.update(ratio: 0.1, now: 0.016)
        XCTAssertNil(fsm.update(ratio: 0.9, now: 0.033))
        XCTAssertFalse(fsm.isPinched)
    }

    func testHysteresisBandHoldsPinch() {
        let fsm = PinchStateMachine(confirmFrames: 1, enterThreshold: 0.30, exitThreshold: 0.45)
        _ = fsm.update(ratio: 0.1, now: 0)
        XCTAssertTrue(fsm.isPinched)
        // 0.40 is inside the band: no release.
        guard case .changed = fsm.update(ratio: 0.40, now: 0.05) else {
            return XCTFail("expected changed inside hysteresis band")
        }
        guard case .ended = fsm.update(ratio: 0.5, now: 0.1) else {
            return XCTFail("expected ended above exit threshold")
        }
    }

    func testNoisySignalProducesSingleClickNotDouble() {
        let fsm = PinchStateMachine(confirmFrames: 3, debounce: 0.12)
        var beganCount = 0
        var endedCount = 0
        var t = 0.0
        // Pinch, hover around the enter threshold, release decisively,
        // then immediately re-cross: debounce must swallow the re-cross.
        let ratios: [Double] = [0.9, 0.2, 0.28, 0.2, 0.29, 0.35, 0.9, 0.2, 0.2, 0.2, 0.9]
        for r in ratios {
            t += 0.016
            switch fsm.update(ratio: r, now: t) {
            case .began: beganCount += 1
            case .ended: endedCount += 1
            default: break
            }
        }
        XCTAssertEqual(beganCount, 1)
        XCTAssertEqual(endedCount, 1)
    }

    func testHandLossEndsPinchCleanly() {
        let fsm = PinchStateMachine(confirmFrames: 1)
        _ = fsm.update(ratio: 0.1, now: 0)
        XCTAssertTrue(fsm.isPinched)
        guard case .ended(let d) = fsm.update(ratio: nil, now: 0.2) else {
            return XCTFail("expected ended on hand loss")
        }
        XCTAssertEqual(d, 0.2, accuracy: 1e-9)
        XCTAssertFalse(fsm.isPinched)
    }

    func testGeometry() {
        let wrist = Vec2(x: 0, y: 0)
        let mcp = Vec2(x: 0, y: 100)
        let ratio = HandGeometry.pinchRatio(
            thumbTip: Vec2(x: 15, y: 90), indexTip: Vec2(x: 45, y: 90),
            wrist: wrist, middleMCP: mcp
        )
        XCTAssertEqual(ratio ?? -1, 0.30, accuracy: 1e-9)
        XCTAssertNil(HandGeometry.pinchRatio(
            thumbTip: .zero, indexTip: .zero, wrist: .zero, middleMCP: .zero
        ))
    }
}
