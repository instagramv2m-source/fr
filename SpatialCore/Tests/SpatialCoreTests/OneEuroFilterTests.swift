import XCTest
@testable import SpatialCore

final class OneEuroFilterTests: XCTestCase {
    func testFirstSamplePassesThrough() {
        let f = OneEuroFilter()
        XCTAssertEqual(f.filter(5, timestamp: 0), 5, accuracy: 1e-9)
    }

    func testConstantSignalStaysConstant() {
        let f = OneEuroFilter(minCutoff: 1, beta: 0)
        var t = 0.0
        var last = 0.0
        for _ in 0..<60 {
            last = f.filter(10, timestamp: t)
            t += 1.0 / 60.0
        }
        XCTAssertEqual(last, 10, accuracy: 1e-6)
    }

    func testStepResponseConvergesWithoutOvershoot() {
        let f = OneEuroFilter(minCutoff: 1, beta: 0.02)
        _ = f.filter(0, timestamp: 0)
        var t = 0.0
        var last = 0.0
        for _ in 0..<240 {
            t += 1.0 / 60.0
            last = f.filter(100, timestamp: t)
            XCTAssertLessThanOrEqual(last, 100.0) // causal low-pass never overshoots a step
        }
        XCTAssertGreaterThan(last, 95)
    }

    func testJitterIsAttenuated() {
        let f = OneEuroFilter(minCutoff: 1, beta: 0)
        _ = f.filter(0, timestamp: 0)
        var t = 0.0
        var maxErr = 0.0
        for i in 0..<120 {
            t += 1.0 / 60.0
            let jitter = (i % 2 == 0) ? 1.0 : -1.0
            let out = f.filter(jitter, timestamp: t)
            maxErr = max(maxErr, abs(out))
            _ = out
        }
        XCTAssertLessThan(maxErr, 0.6)
    }

    func testNonMonotonicTimestampDoesNotExplode() {
        let f = OneEuroFilter()
        _ = f.filter(1, timestamp: 1.0)
        XCTAssertEqual(f.filter(2, timestamp: 1.0), 2, accuracy: 1e-9)
    }
}
