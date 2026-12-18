import Foundation
import GameController
import CoreMotion
import QuartzCore
import SpatialCore

/// GameController polling at display rate (CADisplayLink): left stick with
/// radial deadzone + exponential curve drives the cursor relatively,
/// A = press/click (hold = drag), B = back (exit Native Mode / close top).
@MainActor
public final class GamepadInput: ObservableObject {
    @Published public private(set) var isConnected = false
    @Published public private(set) var controllerName: String?

    private weak var cursor: HandCursorController?
    private weak var windowManager: WindowManager?
    private var link: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0
    private var aWasDown = false
    private var bWasDown = false
    private var enabled = true

    static let deadzone: Float = 0.15
    static let speedPointsPerSecond: Double = 650

    func start(cursor: HandCursorController, windowManager: WindowManager) {
        self.cursor = cursor
        self.windowManager = windowManager
        if link == nil {
            let l = CADisplayLink(target: self, selector: #selector(tick))
            l.add(to: .main, forMode: .common)
            link = l
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(controllerConnected),
            name: .GCControllerDidConnect, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(controllerDisconnected),
            name: .GCControllerDidDisconnect, object: nil
        )
        refreshConnected()
    }

    func setEnabled(_ enabled: Bool) {
        self.enabled = enabled
        if !enabled { aWasDown = false; bWasDown = false }
    }

    @objc private func controllerConnected() { refreshConnected() }
    @objc private func controllerDisconnected() { refreshConnected() }

    private func refreshConnected() {
        let pad = GCController.controllers().first
        isConnected = pad != nil
        controllerName = pad?.productCategory
    }

    @objc private func tick(link: CADisplayLink) {
        guard enabled, let cursor else { return }
        let dt = lastTimestamp == 0 ? 1.0 / 60.0 : max(0, link.timestamp - lastTimestamp)
        lastTimestamp = link.timestamp
        guard let pad = GCController.controllers().first else {
            if isConnected { refreshConnected() }
            return
        }
        if !isConnected { refreshConnected() }

        // Prefer extended gamepad (stick + buttons); fall back to micro.
        let stick: GCControllerDirectionPad?
        let aDown: Bool
        let bDown: Bool
        if let ext = pad.extendedGamepad {
            stick = ext.leftThumbstick
            aDown = ext.buttonA.isPressed
            bDown = ext.buttonB.isPressed
        } else if let micro = pad.microGamepad {
            stick = micro.dpad
            aDown = micro.buttonA?.isPressed ?? false
            bDown = micro.buttonX?.isPressed ?? false // micro pad: X acts as back
        } else {
            return
        }

        if let stick {
            let x = Double(stick.xAxis.value)
            let y = Double(stick.yAxis.value)
            let curved = Self.curve(x: x, y: y)
            if abs(curved.x) > 0.001 || abs(curved.y) > 0.001 {
                let delta = Vec2(
                    x: curved.x * Self.speedPointsPerSecond * dt,
                    y: -curved.y * Self.speedPointsPerSecond * dt // stick up = screen up
                )
                cursor.gamepadMoved(by: delta)
                if aWasDown { cursor.gamepadDragTick() }
            }
        }

        if aDown && !aWasDown {
            cursor.gamepadPressed()
        }
        if !aDown && aWasDown {
            cursor.gamepadReleased()
        }
        aWasDown = aDown

        if bDown && !bWasDown {
            // Back: exit Native Mode first, else close focused window.
            if let wm = windowManager, wm.youtubeNativeMode {
                wm.youtubeNativeMode = false
            } else if let wm = windowManager, let focused = wm.focusedID {
                wm.close(focused)
            }
        }
        bWasDown = bDown
    }

    /// Radial deadzone, then exponential response curve (1.6 power) so
    /// small stick movements stay precise and full deflection is fast.
    static func curve(x: Double, y: Double) -> Vec2 {
        let magnitude = (x * x + y * y).squareRoot()
        guard magnitude > Double(deadzone) else { return .zero }
        let scaled = (magnitude - Double(deadzone)) / (1 - Double(deadzone))
        let curvedMagnitude = pow(min(1.0, scaled), 1.6)
        let unit = magnitude == 0 ? Vec2.zero : Vec2(x: x / magnitude, y: y / magnitude)
        return unit * curvedMagnitude
    }
}

/// Head cursor from CoreMotion device motion (yaw/pitch deltas integrated
/// relatively), with recenter. AirPods head motion is used when available
/// (CMHeadphoneMotionManager); otherwise gracefully disabled — e.g. in
/// the Simulator there is no motion hardware at all.
@MainActor
public final class HeadInput: ObservableObject {
    @Published public private(set) var isAvailable = false
    @Published public private(set) var usingAirPods = false

    private let motion = CMMotionManager()
    private let headphones = CMHeadphoneMotionManager()
    private weak var cursor: HandCursorController?

    private var referenceYaw: Double?
    private var referencePitch: Double?
    private var lastYaw: Double?
    private var lastPitch: Double?
    private var enabled = true

    static let sensitivity: Double = 420 // points per radian

    func start(cursor: HandCursorController) {
        self.cursor = cursor
        isAvailable = motion.isDeviceMotionAvailable || headphones.isAvailable
        guard isAvailable else { return }

        if headphones.isAvailable {
            usingAirPods = true
            headphones.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
                guard let data, let self, self.enabled else { return }
                // CMHeadphoneMotionManager reports attitude with an
                // arbitrary but stable reference; deltas still work.
                let yaw = data.attitude.yaw
                let pitch = data.attitude.pitch
                Task { @MainActor in self.apply(yaw: yaw, pitch: pitch) }
            }
        } else {
            motion.deviceMotionUpdateInterval = 1.0 / 60.0
            motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
                guard let data, let self, self.enabled else { return }
                let yaw = data.attitude.yaw
                let pitch = data.attitude.pitch
                Task { @MainActor in self.apply(yaw: yaw, pitch: pitch) }
            }
        }
    }

    func setEnabled(_ enabled: Bool) {
        self.enabled = enabled
        if !enabled { lastYaw = nil; lastPitch = nil }
    }

    func stop() {
        motion.stopDeviceMotionUpdates()
        headphones.stopDeviceMotionUpdates()
    }

    /// Recenter: current attitude becomes neutral.
    func recenter() {
        referenceYaw = nil
        referencePitch = nil
        lastYaw = nil
        lastPitch = nil
    }

    private func apply(yaw: Double, pitch: Double) {
        guard enabled else { return }
        if referenceYaw == nil || referencePitch == nil {
            referenceYaw = yaw
            referencePitch = pitch
            lastYaw = yaw
            lastPitch = pitch
            return
        }
        guard var lastY = lastYaw, var lastP = lastPitch else {
            lastYaw = yaw; lastPitch = pitch; return
        }
        _ = referenceYaw; _ = referencePitch
        // Shortest-angle deltas (wrap at ±π).
        let dyaw = Self.angleDelta(from: lastY, to: yaw)
        let dpitch = Self.angleDelta(from: lastP, to: pitch)
        lastY = yaw; lastP = pitch
        lastYaw = lastY; lastPitch = lastP
        let delta = Vec2(x: dyaw * Self.sensitivity, y: -dpitch * Self.sensitivity)
        if abs(delta.x) > 0.01 || abs(delta.y) > 0.01 {
            cursor?.headMoved(by: delta)
        }
    }

    static func angleDelta(from: Double, to: Double) -> Double {
        var d = to - from
        while d > Double.pi { d -= 2 * Double.pi }
        while d < -Double.pi { d += 2 * Double.pi }
        return d
    }
}
