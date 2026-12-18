import Foundation
import UIKit
import Network
import CoreMotion
import Vision
import AVFoundation
import GameController
import SpatialCore

/// Live numbers for the diagnostics drawer. Updated by the engines that
/// own the data; the drawer only reads.
@MainActor
public final class DiagnosticsMonitor: ObservableObject {
    @Published var uiFPS: Double = 0
    @Published var inferenceFPS: Double = 0
    @Published var inferenceMsAvg: Double = 0
    @Published var inferenceMsP95: Double = 0
    @Published var pinchRatio: Double?
    @Published var pinchEnter: Double = 0.30
    @Published var pinchExit: Double = 0.45
    @Published var activeSource: String = "—"
    @Published var thermal: String = "?"
    @Published var batteryLevel: Double = -1
    @Published var batteryState: String = "?"
    @Published var lowPowerMode = false
    @Published var cameraSize: String = "—"
    @Published var cameraStatus: String = "—"
    @Published var inferenceTargetFPS: Int = 20
    @Published var errors: [String] = []
    @Published var selfCheckResults: [String] = []

    private var frameCount = 0
    private var link: CADisplayLink?
    private var inferenceTimes: [Double] = [] // ms, last 120
    private var inferenceCounter = 0
    private var inferenceWindowStart = Date()

    func startUIFPSCounter() {
        guard link == nil else { return }
        let l = CADisplayLink(target: self, selector: #selector(tick))
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func tick() {
        frameCount += 1
        // Publish twice a second from the link itself.
        if let start = fpsWindowStart {
            let elapsed = CACurrentMediaTime() - start
            if elapsed >= 0.5 {
                uiFPS = Double(frameCount) / elapsed
                frameCount = 0
                fpsWindowStart = CACurrentMediaTime()
            }
        } else {
            fpsWindowStart = CACurrentMediaTime()
        }
    }
    private var fpsWindowStart: TimeInterval?

    func recordInference(durationMs: Double, targetFPS: Int) {
        inferenceTimes.append(durationMs)
        if inferenceTimes.count > 120 { inferenceTimes.removeFirst(inferenceTimes.count - 120) }
        inferenceCounter += 1
        inferenceTargetFPS = targetFPS
        let elapsed = Date().timeIntervalSince(inferenceWindowStart)
        if elapsed >= 0.5 {
            inferenceFPS = Double(inferenceCounter) / elapsed
            inferenceCounter = 0
            inferenceWindowStart = .now
            let sorted = inferenceTimes.sorted()
            inferenceMsAvg = sorted.reduce(0, +) / Double(max(1, sorted.count))
            let p95Index = min(sorted.count - 1, Int(Double(sorted.count) * 0.95))
            inferenceMsP95 = sorted[max(0, p95Index)]
        }
    }

    func logError(_ message: String) {
        errors.append("[\(Self.timeString())] \(message)")
        if errors.count > 30 { errors.removeFirst(errors.count - 30) }
    }

    static func timeString() -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: Date())
    }

    var thermalLabel: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "?"
        }
    }

    /// Launch self-check: camera, Vision on a test frame, motion,
    /// gamepad, network. Never blocks launch; results land in diagnostics.
    func runSelfCheck() async {
        var results: [String] = []
        // Camera
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            results.append("الكاميرا: مصرح بها ✓")
            cameraStatus = "authorized"
        case .notDetermined:
            results.append("الكاميرا: لم يُطلب الإذن بعد")
            cameraStatus = "notDetermined"
        case .denied, .restricted:
            results.append("الكاميرا: مرفوضة — فعّلها من الإعدادات ⚠️")
            cameraStatus = "denied"
        @unknown default:
            results.append("الكاميرا: حالة غير معروفة")
        }
        // Vision on a synthetic test frame
        results.append(await Self.visionSelfCheck())
        // Motion
        let motionOK = CMMotionManager().isDeviceMotionAvailable
        results.append(motionOK ? "الحركة: متاحة ✓" : "الحركة: غير متاحة (محاكي؟) — الرأس معطّل")
        // Headphones motion (optional)
        let hpOK = CMHeadphoneMotionManager().isAvailable
        results.append(hpOK ? "AirPods motion: متاحة ✓" : "AirPods motion: غير متاحة — يُستخدم CoreMotion فقط")
        // Gamepad
        let pads = GCController.controllers().count
        results.append(pads > 0 ? "ذراع التحكم: \(pads) متصل ✓" : "ذراع التحكم: غير متصل حالياً (سيعمل فور توصيله)")
        // Network (one-shot path check, 2s budget)
        results.append(await Self.networkSelfCheck())
        selfCheckResults = results
    }

    private static func visionSelfCheck() async -> String {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let colorSpace = CGColorSpaceCreateDeviceRGB()
                guard let ctx = CGContext(
                    data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 256,
                    space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ), let image = ctx.makeImage() else {
                    continuation.resume(returning: "Vision: فشل إنشاء إطار الاختبار ⚠️")
                    return
                }
                let request = VNDetectHumanHandPoseRequest()
                request.maximumHandCount = 2
                let handler = VNImageRequestHandler(cgImage: image, options: [:])
                do {
                    try handler.perform([request])
                    continuation.resume(returning: "Vision: يعمل على إطار اختبار ✓")
                } catch {
                    continuation.resume(returning: "Vision: خطأ — \(error.localizedDescription) ⚠️")
                }
            }
        }
    }

    private static func networkSelfCheck() async -> String {
        await withCheckedContinuation { continuation in
            let monitor = NWPathMonitor()
            let queue = DispatchQueue(label: "selfcheck.network")
            var resumed = false
            let fallback = DispatchWorkItem {
                if !resumed {
                    resumed = true
                    monitor.cancel()
                    continuation.resume(returning: "الشبكة: تعذّر التحقق خلال ثانيتين ⚠️")
                }
            }
            queue.asyncAfter(deadline: .now() + 2, execute: fallback)
            monitor.pathUpdateHandler = { path in
                if !resumed {
                    resumed = true
                    fallback.cancel()
                    monitor.cancel()
                    let ok = path.status == .satisfied
                    continuation.resume(returning: ok ? "الشبكة: متصلة ✓" : "الشبكة: غير متصلة ⚠️ (YouTube لن يعمل)")
                }
            }
            monitor.start(queue: queue)
        }
    }
}

/// Battery + Low Power Mode observer. Auto-enables Battery Saver on
/// Low Power Mode or thermal .serious (spec section 4).
@MainActor
public final class BatteryMonitor: ObservableObject {
    @Published private(set) var level: Double = -1
    @Published private(set) var state: UIDevice.BatteryState = .unknown
    @Published private(set) var isLowPower = false

    private weak var settings: AppSettings?
    private weak var diagnostics: DiagnosticsMonitor?

    func start(settings: AppSettings, diagnostics: DiagnosticsMonitor) {
        self.settings = settings
        self.diagnostics = diagnostics
        UIDevice.current.isBatteryMonitoringEnabled = true
        refresh()
        NotificationCenter.default.addObserver(
            self, selector: #selector(refresh),
            name: UIDevice.batteryLevelDidChangeNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(refresh),
            name: UIDevice.batteryStateDidChangeNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(powerModeChanged),
            name: NSNotification.Name.NSProcessInfoPowerStateDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(thermalChanged),
            name: ProcessInfo.thermalStateDidChangeNotification, object: nil
        )
        isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        applyAutoSaverIfNeeded()
    }

    @objc private func refresh() {
        level = Double(UIDevice.current.batteryLevel)
        state = UIDevice.current.batteryState
        diagnostics?.batteryLevel = level
        diagnostics?.batteryState = stateText
        diagnostics?.lowPowerMode = isLowPower
        diagnostics?.thermal = diagnostics?.thermalLabel ?? "?"
    }

    @objc private func powerModeChanged() {
        isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        applyAutoSaverIfNeeded()
        refresh()
    }

    @objc private func thermalChanged() {
        applyAutoSaverIfNeeded()
        refresh()
    }

    private func applyAutoSaverIfNeeded() {
        if isLowPower || ProcessInfo.processInfo.thermalState == .serious
            || ProcessInfo.processInfo.thermalState == .critical {
            settings?.applyBatterySaverForLowPowerOrThermal()
        }
    }

    var stateText: String {
        switch state {
        case .full: return "full"
        case .charging: return "charging"
        case .unplugged: return "unplugged"
        default: return "unknown"
        }
    }
}
