import Foundation

/// One Euro Filter (Casiez et al.) for a scalar signal.
/// Low jitter when still (minCutoff), low lag when fast (beta * speed).
public final class OneEuroFilter: @unchecked Sendable {
    public var minCutoff: Double
    public var beta: Double
    public var dCutoff: Double

    private var lastValue: Double?
    private var lastDerivative: Double = 0
    private var lastTimestamp: TimeInterval?

    public init(minCutoff: Double = 1.0, beta: Double = 0.0, dCutoff: Double = 1.0) {
        self.minCutoff = max(0.01, minCutoff)
        self.beta = max(0, beta)
        self.dCutoff = max(0.01, dCutoff)
    }

    private func alpha(cutoff: Double, dt: Double) -> Double {
        let tau = 1.0 / (2.0 * Double.pi * cutoff)
        return 1.0 / (1.0 + tau / dt)
    }

    public func reset() {
        lastValue = nil
        lastDerivative = 0
        lastTimestamp = nil
    }

    /// - Parameter timestamp: seconds, monotonically increasing.
    public func filter(_ value: Double, timestamp: TimeInterval) -> Double {
        guard let previous = lastValue, let lastTime = lastTimestamp else {
            lastValue = value
            lastTimestamp = timestamp
            return value
        }
        let dt = timestamp - lastTime
        guard dt > 0 else {
            lastValue = value
            return value
        }
        let rawDerivative = (value - previous) / dt
        let dAlpha = alpha(cutoff: dCutoff, dt: dt)
        let deriv = dAlpha * rawDerivative + (1 - dAlpha) * lastDerivative
        let cutoff = minCutoff + beta * abs(deriv)
        let a = alpha(cutoff: cutoff, dt: dt)
        let filtered = a * value + (1 - a) * previous
        lastValue = filtered
        lastDerivative = deriv
        lastTimestamp = timestamp
        return filtered
    }
}

/// Two independent scalar filters for the tuned (x, y) cursor point.
public final class OneEuroFilter2D: @unchecked Sendable {
    public var filterX: OneEuroFilter
    public var filterY: OneEuroFilter

    public init(minCutoff: Double = 1.2, beta: Double = 0.015, dCutoff: Double = 1.0) {
        filterX = OneEuroFilter(minCutoff: minCutoff, beta: beta, dCutoff: dCutoff)
        filterY = OneEuroFilter(minCutoff: minCutoff, beta: beta, dCutoff: dCutoff)
    }

    public func reset() {
        filterX.reset()
        filterY.reset()
    }

    public func filter(_ point: Vec2, timestamp: TimeInterval) -> Vec2 {
        Vec2(
            x: filterX.filter(point.x, timestamp: timestamp),
            y: filterY.filter(point.y, timestamp: timestamp)
        )
    }
}
