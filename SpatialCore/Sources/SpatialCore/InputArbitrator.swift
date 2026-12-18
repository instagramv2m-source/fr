import Foundation

/// Cursor owner. Lower raw value = higher priority.
public enum InputSource: Int, Equatable, Sendable, CaseIterable {
    case touch = 0
    case gamepad = 1
    case hand = 2
    case head = 3

    /// Seconds the active source must be idle before this (lower-priority)
    /// source may take over. Higher-priority sources never wait.
    public var idleTimeout: TimeInterval {
        switch self {
        case .touch, .gamepad: return 0
        case .hand: return 0.5
        case .head: return 0.8
        }
    }
}

/// One cursor, zero conflicts.
///
/// Rules (spec section 3):
/// - Priority touch > gamepad > hand > head. Higher preempts instantly.
/// - Lower waits for the active source to be idle for its idleTimeout.
/// - Whoever holds a press is locked; switches are refused while pressed,
///   except after a 3 s watchdog forces the press open.
/// - Absolute sources (touch/hand/head) acquire with an offset anchor that
///   decays over ~120 ms, so acquisition never jumps. Relative sources
///   (gamepad stick, touchpad deltas) integrate from the current position.
/// - After a direct touch the cursor sits at the touch point, so every
///   later source resumes from there (anchor = current - raw).
public final class InputArbitrator: @unchecked Sendable {
    public private(set) var position: Vec2
    public private(set) var activeSource: InputSource?
    public private(set) var isPressed = false

    /// Seconds an absolute source glides from the old position onto its raw
    /// position after acquisition.
    public let anchorDecay: TimeInterval = 0.12
    /// Seconds a press may be held before the watchdog forces release.
    public let pressWatchdog: TimeInterval = 3.0

    private var pressStartedAt: TimeInterval = 0
    private var lastActiveUpdateAt: TimeInterval = -.infinity
    private var anchorOffset: Vec2 = .zero
    private var anchorStart: TimeInterval = 0
    private var anchorActive = false

    public init(initialPosition: Vec2 = .zero) {
        position = initialPosition
    }

    public var pinchProgress: Double = 0 // set by caller for UI ring; unused for arbitration

    private func pressLocked(now: TimeInterval) -> Bool {
        guard isPressed else { return false }
        if now - pressStartedAt >= pressWatchdog {
            isPressed = false // watchdog forces the press open
            return false
        }
        return true
    }

    /// May `source` own the cursor at `now`?
    public func canAcquire(_ source: InputSource, now: TimeInterval) -> Bool {
        if pressLocked(now: now) {
            return activeSource == source
        }
        guard let active = activeSource else { return true }
        if active == source { return true }
        if source.rawValue < active.rawValue { return true } // higher priority: instant
        return now - lastActiveUpdateAt >= source.idleTimeout
    }

    /// Absolute update (touch point, hand tip, head ray -> point).
    /// Returns the new cursor position, or nil if refused.
    @discardableResult
    public func absoluteUpdate(_ source: InputSource, raw: Vec2, now: TimeInterval) -> Vec2? {
        _ = pressLocked(now: now)
        guard canAcquire(source, now: now) else { return nil }
        if activeSource != source {
            activeSource = source
            anchorOffset = position - raw
            anchorStart = now
            anchorActive = true
        }
        lastActiveUpdateAt = now
        if anchorActive {
            let elapsed = now - anchorStart
            if elapsed >= anchorDecay {
                anchorActive = false
                position = raw
            } else {
                let factor = 1.0 - (elapsed / anchorDecay)
                position = raw + anchorOffset * factor
            }
        } else {
            position = raw
        }
        return position
    }

    /// Relative update (gamepad stick delta, trackpad delta).
    @discardableResult
    public func relativeUpdate(_ source: InputSource, delta: Vec2, now: TimeInterval) -> Vec2? {
        _ = pressLocked(now: now)
        guard canAcquire(source, now: now) else { return nil }
        if activeSource != source {
            activeSource = source
            anchorActive = false
        }
        lastActiveUpdateAt = now
        position = position + delta
        return position
    }

    /// Press/release from the owning source. Returns false if refused
    /// (not the owner, or already pressed by someone else).
    @discardableResult
    public func setPressed(_ pressed: Bool, from source: InputSource, now: TimeInterval) -> Bool {
        if pressed {
            guard activeSource == source, !isPressed else { return false }
            isPressed = true
            pressStartedAt = now
            lastActiveUpdateAt = now
            return true
        }
        guard activeSource == source, isPressed else { return false }
        isPressed = false
        return true
    }

    /// Voluntarily give up ownership (e.g. hand lost, gamepad disconnected).
    public func release(_ source: InputSource) {
        guard activeSource == source else { return }
        activeSource = nil
        isPressed = false
        anchorActive = false
    }

    public func reset(position newPosition: Vec2) {
        position = newPosition
        activeSource = nil
        isPressed = false
        anchorActive = false
        lastActiveUpdateAt = -.infinity
    }
}
