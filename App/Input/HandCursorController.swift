import Foundation
import SwiftUI
import UIKit
import SpatialCore
import QuartzCore

/// The one virtual cursor: owns the arbitrator, the One Euro filter, the
/// pinch FSM, dwell state, gesture sessions (window drag/resize, content
/// scroll, two-hand scale) and click dispatch routing.
///
/// Per-frame state NEVER goes through SwiftUI: HandCursorController feeds
/// a CADisplayLink-driven CALayer overlay (CursorOverlayView) through a
/// snapshot closure. @Published properties here change a few times per
/// second at most (pinch ratio text, active source label).
@MainActor
public final class HandCursorController: ObservableObject {
    // Weak/shared collaborators, wired by the app shell.
    public weak var windowManager: WindowManager?
    public weak var settings: AppSettings?
    public weak var diagnostics: DiagnosticsMonitor?
    public weak var youtube: YouTubePlayerController?
    public weak var browserRegistry: BrowserSessionRegistry?

    let arbitrator = InputArbitrator(initialPosition: Vec2(x: 400, y: 300))
    private let filter = OneEuroFilter2D()
    private var pinchFSM: PinchStateMachine

    @Published public private(set) var activeSourceLabel: String = "—"
    @Published public private(set) var lastPinchRatio: Double?
    @Published public private(set) var cursorVisible = true

    var sceneSize: CGSize = CGSize(width: 800, height: 400)

    // Filtered hand point (view coords) + velocity, for <=50ms extrapolation.
    private var lastFilteredTip: Vec2?
    private var lastFilteredAt: TimeInterval = 0
    private var velocity = Vec2.zero

    // Cursor position history (for the ~100ms pinch latch).
    private var history: [(time: TimeInterval, pos: Vec2)] = []

    // Skeleton in view coordinates (for the overlay, when enabled).
    private(set) var lastSkeletonViewPoints: [Vec2] = []
    private(set) var lastSkeletonEdges: [(Int, Int)] = Self.skeletonEdges

    // Dwell state.
    private var dwellAnchor: Vec2?
    private var dwellStartedAt: TimeInterval = 0

    // Sessions.
    enum Session {
        case none
        case windowDrag(id: UUID, grabOffset: CGPoint, startedAt: TimeInterval)
        case resize(id: UUID, corner: WindowManager.Corner)
        case contentDrag(windowID: UUID, lastPoint: CGPoint)
        case twoHandScale(windowID: UUID, startDistance: Double, startWidth: CGFloat)
        case fistGrab(id: UUID, grabOffset: CGPoint)
    }
    private var session: Session = .none

    // Gesture counters (open palm / fist / two-palm holds).
    private var openPalmSince: TimeInterval?
    private var twoPalmSince: TimeInterval?
    private var fistSince: TimeInterval?
    private var spreadStartDistance: Double?

    private var lastClickAt: TimeInterval = 0

    static let skeletonEdges: [(Int, Int)] = [
        (0, 1), (1, 2), (2, 3), (3, 4),
        (0, 5), (5, 6), (6, 7), (7, 8),
        (0, 9), (9, 10), (10, 11), (11, 12),
        (0, 13), (13, 14), (14, 15), (15, 16),
        (0, 17), (17, 18), (18, 19), (19, 20),
        (5, 9), (9, 13), (13, 17)
    ]

    public init() {
        pinchFSM = PinchStateMachine(enterThreshold: 0.30, exitThreshold: 0.45, confirmFrames: 3, debounce: 0.12)
    }

    func applySettings() {
        guard let settings else { return }
        filter.filterX.minCutoff = settings.minCutoff
        filter.filterY.minCutoff = settings.minCutoff
        filter.filterX.beta = settings.beta
        filter.filterY.beta = settings.beta
        filter.filterX.dCutoff = settings.dCutoff
        filter.filterY.dCutoff = settings.dCutoff
        pinchFSM = PinchStateMachine(
            enterThreshold: settings.effectivePinchEnter,
            exitThreshold: settings.effectivePinchExit,
            confirmFrames: 3, debounce: 0.12
        )
        diagnostics?.pinchEnter = settings.effectivePinchEnter
        diagnostics?.pinchExit = settings.effectivePinchExit
        diagnostics?.activeSource = activeSourceLabel
    }

    func updateSceneSize(_ size: CGSize) {
        sceneSize = size
        if arbitrator.position.x == 0 && arbitrator.position.y == 0 {
            _ = arbitrator.absoluteUpdate(.touch, raw: Vec2(x: Double(size.width / 2), y: Double(size.height / 2)), now: CACurrentMediaTime())
        }
    }

    // MARK: - Snapshot for the CADisplayLink overlay (no SwiftUI state)

    struct CursorSnapshot {
        var position: Vec2
        var isPinched: Bool
        var pinchProgress: Double // 0 open .. 1 fully pinched
        var dwellProgress: Double // 0...1, -1 when disabled/inactive
        var isDragging: Bool
        var visible: Bool
        var skeleton: [Vec2]
        var skeletonEdges: [(Int, Int)]
        var showSkeleton: Bool
    }

    private var dwellProgressCached: Double = -1

    func snapshot(now: TimeInterval) -> CursorSnapshot {
        // Extrapolate <= 50 ms past the last inference.
        var pos = Vec2(x: arbitrator.position.x, y: arbitrator.position.y)
        if let tip = lastFilteredTip, arbitrator.activeSource == .hand {
            let dt = min(max(0, now - lastFilteredAt), 0.05)
            let extrapolated = tip + velocity * dt
            let blend = dt > 0 ? 0.5 : 0
            pos = Vec2(x: pos.x * (1 - blend) + extrapolated.x * blend,
                       y: pos.y * (1 - blend) + extrapolated.y * blend)
        }
        let ratio = pinchFSM.currentRatio
        var progress = 0.0
        if let ratio, let s = settings {
            let enter = s.effectivePinchEnter, exit = s.effectivePinchExit
            progress = min(1, max(0, (exit - ratio) / max(0.001, exit - enter)))
        }
        let dragging: Bool
        switch session {
        case .none, .contentDrag: dragging = false
        default: dragging = true
        }
        let nativeHidden = windowManager?.youtubeNativeMode ?? false
        return CursorSnapshot(
            position: pos,
            isPinched: pinchFSM.isPinched,
            pinchProgress: progress,
            dwellProgress: dwellEnabledNow() ? dwellProgressCached : -1,
            isDragging: dragging,
            visible: (settings?.showCursor ?? true) && !nativeHidden && cursorVisible,
            skeleton: showSkeletonNow() ? lastSkeletonViewPoints : [],
            skeletonEdges: SkeletonEdgesCopy,
            showSkeleton: showSkeletonNow()
        )
    }

    private var SkeletonEdgesCopy: [(Int, Int)] { Self.skeletonEdges }
    private func dwellEnabledNow() -> Bool { settings?.dwellEnabled ?? false }
    private func showSkeletonNow() -> Bool { settings?.showSkeleton ?? false }

    // MARK: - Hand frames

    func feed(handFrame frame: HandFrame) {
        guard let settings, settings.handEnabled else { return }
        let now = frame.timestamp
        diagnostics?.recordInference(durationMs: frame.inferenceDurationMs, targetFPS: Int(round(1000.0 / max(1, frame.inferenceDurationMs))))
        diagnostics?.cameraSize = "\(Int(frame.cameraSize.x))x\(Int(frame.cameraSize.y))"

        let orientation: DisplayOrientation = .landscape // app is landscape-only
        func toView(_ p: Vec2) -> Vec2 {
            CoordinateMapping.viewPoint(
                visionPoint: p, cameraSize: frame.cameraSize,
                viewSize: Vec2(x: Double(sceneSize.width), y: Double(sceneSize.height)),
                orientation: orientation
            )
        }

        guard let primary = frame.hands.first,
              let indexTipN = primary.indexTip,
              let thumbTipN = primary.thumbTip,
              let wristN = primary.wrist,
              let middleMCPN = primary.middleMCP else {
            handleHandLost(now: now)
            return
        }

        // Aspect-corrected pinch ratio (view pixels, not raw normalized).
        let thumbV = toView(thumbTipN), indexV = toView(indexTipN)
        let wristV = toView(wristN), mcpV = toView(middleMCPN)
        let ratio = HandGeometry.pinchRatio(thumbTip: thumbV, indexTip: indexV, wrist: wristV, middleMCP: mcpV)
        lastPinchRatio = ratio
        diagnostics?.pinchRatio = ratio

        // Filtered tip.
        let dt = max(0.001, now - lastFilteredAt)
        let prevTip = lastFilteredTip
        let filtered = filter.filter(indexV, timestamp: now)
        if let prevTip {
            let instV = (filtered - prevTip) * (1.0 / dt)
            velocity = Vec2(x: velocity.x * 0.6 + instV.x * 0.4, y: velocity.y * 0.6 + instV.y * 0.4)
        }
        lastFilteredTip = filtered
        lastFilteredAt = now

        // Skeleton (view coords).
        lastSkeletonViewPoints = primary.allPoints.map { p in
            p.x < 0 ? Vec2(x: -1000, y: -1000) : toView(p)
        }

        // Drive the arbitrator with the absolute hand tip.
        if let pos = arbitrator.absoluteUpdate(.hand, raw: filtered, now: now) {
            recordHistory(pos: pos, now: now)
            activeSourceLabel = "hand"
            diagnostics?.activeSource = "hand"
            updateDwell(at: pos, now: now)
        } else {
            // Lower priority than current owner and owner still active: hand waits.
            return
        }

        // Two-hand gestures take precedence over single-hand pinch.
        if frame.hands.count >= 2 {
            handleTwoHands(frame.hands, toView: toView, now: now)
            // Still feed pinch FSM so state stays consistent.
            _ = pinchFSM.update(ratio: ratio, now: now)
            return
        }

        // Open palm / fist holds.
        let fingertipsV = primary.fingertips.map(toView)
        let open = HandGeometry.isOpenPalm(fingertips: fingertipsV, wrist: wristV, middleMCP: mcpV)
        let fist = HandGeometry.isFist(fingertips: fingertipsV, wrist: wristV, middleMCP: mcpV)
        handleOpenPalm(open: open, now: now)
        handleFist(fist: fist, at: filtered, now: now)

        // Pinch FSM.
        switch pinchFSM.update(ratio: ratio, now: now) {
        case .began(let startedAt):
            let latched = latchedPosition(atOrBefore: startedAt)
            beginPress(at: latched, now: now, source: .hand)
            if arbitrator.setPressed(true, from: .hand, now: now) {
                lastFilteredTip = filtered
            }
        case .changed:
            continueDrag(at: Vec2(x: arbitrator.position.x, y: arbitrator.position.y), now: now)
        case .ended(let duration):
            let endPos = Vec2(x: arbitrator.position.x, y: arbitrator.position.y)
            endPress(at: endPos, duration: duration, now: now, source: .hand)
        case nil:
            break
        }
    }

    private func handleHandLost(now: TimeInterval) {
        lastFilteredTip = nil
        lastSkeletonViewPoints = []
        openPalmSince = nil
        twoPalmSince = nil
        fistSince = nil
        spreadStartDistance = nil
        if pinchFSM.isPinched {
            _ = pinchFSM.update(ratio: nil, now: now)
        }
        if arbitrator.activeSource == .hand {
            arbitrator.release(.hand)
            activeSourceLabel = "—"
            diagnostics?.activeSource = "—"
        }
        cancelSession()
    }

    private func handleOpenPalm(open: Bool, now: TimeInterval) {
        guard open else { openPalmSince = nil; return }
        if openPalmSince == nil { openPalmSince = now }
        if let since = openPalmSince, now - since >= 0.6 {
            settings?.showDock.toggle()
            openPalmSince = now + 10 // require re-hold to toggle again
            tickHaptic()
        }
    }

    private func handleFist(fist: Bool, at tip: Vec2, now: TimeInterval) {
        guard fist, !pinchFSM.isPinched else { fistSince = nil; return }
        if fistSince == nil { fistSince = now }
        guard let since = fistSince, now - since >= 0.25 else { return }
        guard case .none = session, let wm = windowManager else { return }
        let point = CGPoint(x: tip.x, y: tip.y)
        guard let record = wm.window(at: point) else { return }
        let f = wm.displayedFrame(of: record)
        let grab = CGPoint(x: point.x - f.origin.x, y: point.y - f.origin.y)
        session = .fistGrab(id: record.id, grabOffset: grab)
        wm.isPointerIsolated = true
        wm.focus(record.id)
    }

    private func handleTwoHands(_ hands: [HandObservation], toView: (Vec2) -> Vec2, now: TimeInterval) {
        guard hands.count >= 2,
              let w1 = hands[0].wrist, let w2 = hands[1].wrist else { return }
        let distance = toView(w1).distance(to: toView(w2))

        let bothOpen = hands.allSatisfy { h in
            guard let wr = h.wrist, let mcp = h.middleMCP else { return false }
            return HandGeometry.isOpenPalm(
                fingertips: h.fingertips.map(toView), wrist: toView(wr), middleMCP: toView(mcp)
            )
        }
        if bothOpen {
            if twoPalmSince == nil { twoPalmSince = now }
            if let since = twoPalmSince, now - since >= 1.0, let wm = windowManager {
                wm.resetLayout(in: sceneSize)
                twoPalmSince = now + 10
                spreadStartDistance = nil
                tickHaptic()
                return
            }
        } else {
            twoPalmSince = nil
        }

        // Spread = scale focused window.
        switch session {
        case .twoHandScale(let id, let startDistance, let startWidth):
            guard let wm = windowManager, startDistance > 1 else { return }
            let factor = CGFloat(distance / startDistance)
            let target = startWidth * factor
            if target > 1 {
                let current = wm.windows.first(where: { $0.id == id })?.frame.width ?? startWidth
                wm.scaleWindow(id, by: target / current)
            }
        default:
            if spreadStartDistance == nil { spreadStartDistance = distance }
            if let start = spreadStartDistance, distance > start + 40,
               let wm = windowManager, let focused = wm.focusedID,
               let record = wm.windows.first(where: { $0.id == focused }) {
                session = .twoHandScale(windowID: focused, startDistance: start, startWidth: record.frame.width)
                wm.isPointerIsolated = true
            }
        }
    }

    // MARK: - Press / drag sessions + click dispatch

    private func beginPress(at pos: Vec2, now: TimeInterval, source: InputSource) {
        guard let wm = windowManager else { return }
        let point = CGPoint(x: pos.x, y: pos.y)
        // 1) Registered virtual targets (dock, chrome buttons, launcher tiles).
        //    Targets are only consulted on press *end* as a click if no drag
        //    session started; beginPress records a pending target click.
        if let record = wm.window(at: point) {
            wm.focus(record.id)
            if let corner = wm.resizeCorner(of: record, at: point), !wm.isArcActive(record) {
                session = .resize(id: record.id, corner: corner)
                wm.isPointerIsolated = true
                return
            }
            if wm.isOnDragBar(of: record, at: point) {
                let f = wm.displayedFrame(of: record)
                let grab = CGPoint(x: point.x - record.frame.origin.x, y: point.y - record.frame.origin.y)
                _ = f
                session = .windowDrag(id: record.id, grabOffset: grab, startedAt: now)
                wm.isPointerIsolated = true
                return
            }
            // Content press.
            session = .contentDrag(windowID: record.id, lastPoint: point)
            contentDragStart[record.id] = point
            return
        }
        session = .none
    }

    private func continueDrag(at pos: Vec2, now: TimeInterval) {
        guard let wm = windowManager else { return }
        let point = CGPoint(x: pos.x, y: pos.y)
        switch session {
        case .windowDrag(let id, let grab, _):
            wm.moveWindow(id, to: CGPoint(x: point.x - grab.x, y: point.y - grab.y), sceneSize: sceneSize)
        case .fistGrab(let id, let grab):
            wm.moveWindow(id, to: CGPoint(x: point.x - grab.x, y: point.y - grab.y), sceneSize: sceneSize)
        case .resize(let id, let corner):
            wm.resizeWindow(id, corner: corner, to: point, sceneSize: sceneSize)
            wm.persistSoon()
        case .contentDrag(let windowID, let last):
            let dx = point.x - last.x, dy = point.y - last.y
            session = .contentDrag(windowID: windowID, lastPoint: point)
            if let record = wm.windows.first(where: { $0.id == windowID }),
               record.kind == .browser, abs(dx) + abs(dy) > 2 {
                browserRegistry?.scrollBrowser(windowID: windowID, by: CGPoint(x: dx, y: dy))
            }
        case .twoHandScale, .none:
            break
        }
    }

    private func endPress(at pos: Vec2, duration: TimeInterval, now: TimeInterval, source: InputSource) {
        defer { cancelSession() }
        _ = arbitrator.setPressed(false, from: source, now: now)
        guard let wm = windowManager else { return }
        let point = CGPoint(x: pos.x, y: pos.y)
        switch session {
        case .contentDrag(let windowID, _):
            let moved = dragDistanceForClickCheck(windowID: windowID, at: pos)
            // Short press with little movement = click.
            if duration < 0.35 && moved < 24 {
                dispatchClick(at: point, windowID: windowID)
            }
        case .windowDrag, .resize, .fistGrab, .twoHandScale:
            wm.persistSoon()
        case .none:
            // Press began outside any window: a click on a virtual target
            // (dock/launcher/chrome) is still valid.
            if duration < 0.35 {
                dispatchClick(at: point, windowID: nil)
            }
        }
    }

    private var contentDragStart: [UUID: CGPoint] = [:]
    private func dragDistanceForClickCheck(windowID: UUID, at pos: Vec2) -> Double {
        guard let start = contentDragStart[windowID] else { return 0 }
        return hypot(pos.x - Double(start.x), pos.y - Double(start.y))
    }

    /// Virtual click routing: registered targets first, then window content.
    func dispatchClick(at point: CGPoint, windowID: UUID?) {
        // Debounce accidental double-dispatch from dwell+pinch in same frame.
        let now = CACurrentMediaTime()
        if now - lastClickAt < 0.08 { return }
        lastClickAt = now

        if let action = VirtualTargetRegistry.shared.hitAction(at: point) {
            action()
            tickHaptic()
            return
        }
        guard let wm = windowManager,
              let record = windowID.flatMap({ id in wm.windows.first(where: { $0.id == id }) })
                  ?? wm.window(at: point) else { return }
        wm.focus(record.id)
        switch record.kind {
        case .youtube:
            // Inside a YouTube window a click maps to player API calls
            // (iOS cannot inject touches into the web content reliably).
            youtube?.togglePlayPause()
            tickHaptic()
        case .browser:
            if !wm.isArcActive(record) {
                let local = CGPoint(x: point.x - record.frame.origin.x, y: point.y - record.frame.origin.y)
                browserRegistry?.clickBrowser(windowID: record.id, at: local)
            }
            tickHaptic()
        case .notes, .launcher:
            // Focus only — launcher/dock controls are virtual targets above.
            tickHaptic(light: true)
        }
    }

    /// Magnetic snap candidate: smallest registered target frame containing
    /// an expanded point, used to bias the cursor during pinch. Frames come
    /// from the registry via PreferenceKey in views; here we approximate by
    /// checking target hits at press time (dispatch already prefers the
    /// smallest containing target).
    func magneticSnapTarget(at point: CGPoint) -> CGRect? {
        VirtualTargetRegistry.shared.hitAction(at: point) != nil ? nil : nil
    }

    private func cancelSession() {
        // Record content-drag start cleanup.
        contentDragStart.removeAll()
        session = .none
        spreadStartDistance = nil
        windowManager?.isPointerIsolated = false
        windowManager?.persistSoon()
    }

    // MARK: - Touch / gamepad / head entry points

    func touchMoved(to point: CGPoint, now: TimeInterval = CACurrentMediaTime()) {
        let raw = Vec2(x: Double(point.x), y: Double(point.y))
        if let pos = arbitrator.absoluteUpdate(.touch, raw: raw, now: now) {
            recordHistory(pos: pos, now: now)
            activeSourceLabel = "touch"
            diagnostics?.activeSource = "touch"
            updateDwell(at: pos, now: now)
        }
    }

    func touchPressed(at point: CGPoint, now: TimeInterval = CACurrentMediaTime()) {
        touchMoved(to: point, now: now)
        if arbitrator.setPressed(true, from: .touch, now: now) {
            beginPress(at: Vec2(x: Double(point.x), y: Double(point.y)), now: now, source: .touch)
            if let case .contentDrag(let id, _) = session {
                contentDragStart[id] = point
            }
        }
    }

    func touchReleased(at point: CGPoint, duration: TimeInterval, now: TimeInterval = CACurrentMediaTime()) {
        let pos = Vec2(x: Double(point.x), y: Double(point.y))
        if pinchFSM.isPinched { _ = pinchFSM.update(ratio: ratioFromTouch(), now: now) }
        endPress(at: pos, duration: duration, now: now, source: .touch)
    }

    private func ratioFromTouch() -> Double? { nil }

    func gamepadMoved(by delta: Vec2, now: TimeInterval = CACurrentMediaTime()) {
        if let pos = arbitrator.relativeUpdate(.gamepad, delta: delta, now: now) {
            recordHistory(pos: pos, now: now)
            activeSourceLabel = "gamepad"
            diagnostics?.activeSource = "gamepad"
            updateDwell(at: pos, now: now)
        }
    }

    func gamepadPressed(now: TimeInterval = CACurrentMediaTime()) {
        let pos = CGPoint(x: arbitrator.position.x, y: arbitrator.position.y)
        if arbitrator.setPressed(true, from: .gamepad, now: now) {
            beginPress(at: Vec2(x: Double(pos.x), y: Double(pos.y)), now: now, source: .gamepad)
            if let case .contentDrag(let id, _) = session { contentDragStart[id] = pos }
        }
    }

    func gamepadReleased(now: TimeInterval = CACurrentMediaTime()) {
        let pos = Vec2(x: arbitrator.position.x, y: arbitrator.position.y)
        endPress(at: pos, duration: 0.1, now: now, source: .gamepad)
    }

    func gamepadDragTick(now: TimeInterval = CACurrentMediaTime()) {
        continueDrag(at: Vec2(x: arbitrator.position.x, y: arbitrator.position.y), now: now)
    }

    func headMoved(by delta: Vec2, now: TimeInterval = CACurrentMediaTime()) {
        if let pos = arbitrator.relativeUpdate(.head, delta: delta, now: now) {
            recordHistory(pos: pos, now: now)
            activeSourceLabel = "head"
            diagnostics?.activeSource = "head"
            updateDwell(at: pos, now: now)
        }
    }

    // MARK: - Dwell

    private func updateDwell(at pos: Vec2, now: TimeInterval) {
        guard let settings, settings.dwellEnabled, !pinchFSM.isPinched else {
            dwellProgressCached = -1
            dwellAnchor = nil
            return
        }
        // Only dwell from sources that imply intent to stay (hand/head/gamepad
        // idle/touch): any source may dwell; real touch presses arrive first.
        if dwellAnchor == nil || dwellAnchor!.distance(to: pos) > 24 {
            dwellAnchor = pos
            dwellStartedAt = now
            dwellProgressCached = 0
            return
        }
        let interval = max(0.3, settings.dwellInterval)
        let p = min(1.0, (now - dwellStartedAt) / interval)
        dwellProgressCached = p
        if p >= 1.0 {
            dwellAnchor = nil
            dwellProgressCached = -1
            dispatchClick(at: CGPoint(x: pos.x, y: pos.y), windowID: nil)
        }
    }

    func resetDwell() {
        dwellAnchor = nil
        dwellProgressCached = -1
    }

    // MARK: - History / latch

    private func recordHistory(pos: Vec2, now: TimeInterval) {
        history.append((time: now, pos: pos))
        let cutoff = now - 0.25
        history.removeAll { $0.time < cutoff }
        if history.count > 120 { history.removeFirst(history.count - 120) }
    }

    private func latchedPosition(atOrBefore time: TimeInterval) -> Vec2 {
        if let best = history.last(where: { $0.time <= time + 0.001 }) {
            return best.pos
        }
        if let first = history.first { return first.pos }
        return Vec2(x: arbitrator.position.x, y: arbitrator.position.y)
    }

    private func tickHaptic(light: Bool = false) {
        let generator = light ? UIImpactFeedbackGenerator(style: .light) : UIImpactFeedbackGenerator(style: .medium)
        generator.prepare()
        generator.impactOccurred()
    }

    func snapCursorToCentre() {
        arbitrator.reset(position: Vec2(x: Double(sceneSize.width / 2), y: Double(sceneSize.height / 2)))
    }

    func cursorPosition() -> Vec2 { Vec2(x: arbitrator.position.x, y: arbitrator.position.y) }
}
