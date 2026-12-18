import Foundation

public enum PinchEvent: Equatable, Sendable {
    /// Confirmed pinch-down. `startedAt` is the timestamp of the *first*
    /// frame that crossed the enter threshold, so the caller can latch the
    /// cursor position from ~100 ms before confirmation (no drift-click).
    case began(startedAt: TimeInterval)
    case changed(ratio: Double)
    /// Pinch released. `duration` is seconds from first crossing to release.
    case ended(duration: TimeInterval)
}

/// Hysteresis + N-frame confirmation + debounce pinch detector.
///
/// - Below `enterThreshold` for `confirmFrames` consecutive frames -> began.
/// - In the hysteresis band (enter..exit) the state never changes.
/// - Above `exitThreshold` -> ended (immediately; release must be decisive).
/// - After an end, a new began is ignored for `debounce` seconds.
public final class PinchStateMachine: @unchecked Sendable {
    public let enterThreshold: Double
    public let exitThreshold: Double
    public let confirmFrames: Int
    public let debounce: TimeInterval

    public private(set) var isPinched = false
    public private(set) var currentRatio: Double?

    private var belowCount = 0
    private var firstBelowAt: TimeInterval?
    private var lastEndedAt: TimeInterval = -.infinity

    public init(
        enterThreshold: Double = 0.30,
        exitThreshold: Double = 0.45,
        confirmFrames: Int = 3,
        debounce: TimeInterval = 0.12
    ) {
        precondition(exitThreshold > enterThreshold, "exit must exceed enter (hysteresis)")
        self.enterThreshold = enterThreshold
        self.exitThreshold = exitThreshold
        self.confirmFrames = max(1, confirmFrames)
        self.debounce = max(0, debounce)
    }

    public func reset() {
        isPinched = false
        currentRatio = nil
        belowCount = 0
        firstBelowAt = nil
        lastEndedAt = -.infinity
    }

    /// Feed one inference frame. `ratio == nil` means "hand lost".
    public func update(ratio: Double?, now: TimeInterval) -> PinchEvent? {
        guard let ratio else {
            // Hand lost mid-pinch: end cleanly so nothing stays "held".
            if isPinched {
                isPinched = false
                lastEndedAt = now
                let started = firstBelowAt ?? now
                belowCount = 0
                firstBelowAt = nil
                currentRatio = nil
                return .ended(duration: now - started)
            }
            belowCount = 0
            firstBelowAt = nil
            currentRatio = nil
            return nil
        }
        currentRatio = ratio

        if isPinched {
            if ratio >= exitThreshold {
                isPinched = false
                lastEndedAt = now
                let started = firstBelowAt ?? now
                belowCount = 0
                firstBelowAt = nil
                return .ended(duration: now - started)
            }
            return .changed(ratio: ratio)
        }

        if ratio < enterThreshold {
            if now - lastEndedAt < debounce {
                return nil
            }
            if belowCount == 0 { firstBelowAt = now }
            belowCount += 1
            if belowCount >= confirmFrames {
                isPinched = true
                return .began(startedAt: firstBelowAt ?? now)
            }
            return nil
        }

        // At/above enter threshold while open: hysteresis band or fully open.
        // Never starts a pinch, and resets any partial confirmation.
        belowCount = 0
        firstBelowAt = nil
        return nil
    }
}

/// Pinch geometry in aspect-corrected pixels:
/// palm = |wrist - middleMCP|, ratio = |thumbTip - indexTip| / palm.
public enum HandGeometry {
    public static func palmLength(wrist: Vec2, middleMCP: Vec2) -> Double {
        wrist.distance(to: middleMCP)
    }

    /// Returns nil when the palm is degenerate (points coincident).
    public static func pinchRatio(
        thumbTip: Vec2, indexTip: Vec2, wrist: Vec2, middleMCP: Vec2
    ) -> Double? {
        let palm = palmLength(wrist: wrist, middleMCP: middleMCP)
        guard palm > 1e-6 else { return nil }
        return thumbTip.distance(to: indexTip) / palm
    }

    /// Open-palm test used for dock toggle: fingers extended means the
    /// fingertips sit far from the wrist relative to palm length.
    public static func isOpenPalm(
        fingertips: [Vec2], wrist: Vec2, middleMCP: Vec2, minimumRatio: Double = 1.55
    ) -> Bool {
        let palm = palmLength(wrist: wrist, middleMCP: middleMCP)
        guard palm > 1e-6, fingertips.count >= 4 else { return false }
        let extended = fingertips.filter { $0.distance(to: wrist) / palm >= minimumRatio }.count
        return extended >= 4
    }

    public static func isFist(
        fingertips: [Vec2], wrist: Vec2, middleMCP: Vec2, maximumRatio: Double = 1.05
    ) -> Bool {
        let palm = palmLength(wrist: wrist, middleMCP: middleMCP)
        guard palm > 1e-6, fingertips.count >= 4 else { return false }
        let folded = fingertips.filter { $0.distance(to: wrist) / palm <= maximumRatio }.count
        return folded >= 4
    }
}
