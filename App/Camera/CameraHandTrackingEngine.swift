import Foundation
import AVFoundation
import Vision
import QuartzCore
import SpatialCore
import UIKit

/// Default hand engine: AVCaptureSession (back camera, 720p,
/// alwaysDiscardsLateVideoFrames) + VNDetectHumanHandPoseRequest on one
/// serial queue. Results stream out via AsyncStream; the UI never sees
/// per-frame SwiftUI state from here.
///
/// Adaptive inference: measures Vision duration and thermal state,
/// targets 15...24 fps (15 fps in Battery Saver / thermal .serious).
/// The cursor extrapolates <= 50 ms between inferences downstream.
///
/// MediaPipe note: the protocol above is the seam. MediaPipe Tasks iOS
/// (`MediaPipeTasks`-Pod / XCFramework + a bundled float16 HandLandmarker
/// model) can replace this class without touching consumers — but it
/// cannot be vendored in a pure XcodeGen/Apple-frameworks project, so the
/// shipped default is Vision's 21-joint, 2-hand request. See README
/// "MediaPipe (optional)" for the exact swap-in steps.
public final class CameraHandTrackingEngine: NSObject, HandTrackingEngine, AVCaptureVideoDataOutputSampleBufferDelegate {
    public let frames: AsyncStream<HandFrame>

    private let continuation: AsyncStream<HandFrame>.Continuation
    private let session = AVCaptureSession()
    private let cameraQueue = DispatchQueue(label: "spatial.camera", qos: .userInitiated)
    private let videoOutput = AVCaptureVideoDataOutput()
    private let handRequest: VNDetectHumanHandPoseRequest
    private let settingsProvider: () -> AppSettingsSnapshot

    public private(set) var isRunning = false
    public private(set) var targetFPS = 20
    public private(set) var previewLayer: AVCaptureVideoPreviewLayer?

    private var lastInferenceAt: TimeInterval = 0
    private var emaDurationMs: Double = 20
    private var frameCounter = 0

    public struct AppSettingsSnapshot: Sendable {
        public var batterySaver: Bool
        public var init(batterySaver: Bool) { self.batterySaver = batterySaver }
    }

    public init(settingsProvider: @escaping () -> AppSettingsSnapshot) {
        self.settingsProvider = settingsProvider
        let request = VNDetectHumanHandPoseRequest()
        request.maximumHandCount = 2
        handRequest = request
        var cont: AsyncStream<HandFrame>.Continuation!
        frames = AsyncStream { cont = $0 }
        continuation = cont
        super.init()
    }

    public func makePreviewLayer() -> AVCaptureVideoPreviewLayer {
        if let previewLayer { return previewLayer }
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        if let connection = layer.connection, connection.isVideoRotationSupported {
            connection.videoRotationAngle = 90 // landscape buffer -> upright in landscape UI
        }
        previewLayer = layer
        return layer
    }

    public func start() throws {
        guard !isRunning else { return }

        session.beginConfiguration()
        session.sessionPreset = .hd1280x720
        // Back camera, wide-angle preferred.
        var device: AVCaptureDevice?
        if #available(iOS 17.0, *) {
            let discovery = AVCaptureDevice.DiscoverySession(
                deviceTypes: [.builtInWideAngleCamera, .builtInUltraWideCamera],
                mediaType: .video, position: .back
            )
            device = discovery.devices.first
        }
        guard let device else {
            session.commitConfiguration()
            throw CameraError.noCamera
        }
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else {
            session.commitConfiguration()
            throw CameraError.cannotAddInput
        }
        session.addInput(input)

        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelBufferPixelFormatType_32BGRA
        ]
        videoOutput.alwaysDiscardsLateVideoFrames = true
        guard session.canAddOutput(videoOutput) else {
            session.commitConfiguration()
            throw CameraError.cannotAddOutput
        }
        session.addOutput(videoOutput)
        if let connection = videoOutput.connection(with: .video), connection.isVideoRotationSupported {
            connection.videoRotationAngle = 90
        }
        session.commitConfiguration()

        previewLayer?.session = session
        videoOutput.setSampleBufferDelegate(self, queue: cameraQueue)
        session.startRunning()
        isRunning = true
        observeSessionNotifications()
    }

    public func stop() {
        guard isRunning else { return }
        videoOutput.setSampleBufferDelegate(nil, queue: cameraQueue)
        if session.isRunning { session.stopRunning() }
        isRunning = false
    }

    private func observeSessionNotifications() {
        NotificationCenter.default.addObserver(
            forName: .AVCaptureSessionWasInterrupted, object: session, queue: .main
        ) { _ in
            // Surfaced to diagnostics by the owner via isRunning polling;
            // session auto-resumes on InterruptionEnded notification.
        }
        NotificationCenter.default.addObserver(
            forName: .AVCaptureSessionInterruptionEnded, object: session, queue: .main
        ) { [weak self] _ in
            guard let self, !self.session.isRunning else { return }
            self.cameraQueue.async { [weak self] in self?.session.startRunning() }
        }
    }

    // MARK: - Capture delegate (camera queue)

    public func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        let now = CACurrentMediaTime()
        adaptTargetFPS(now: now)
        let minInterval = 1.0 / Double(targetFPS)
        guard now - lastInferenceAt >= minInterval else { return }
        lastInferenceAt = now

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let cameraSize = Vec2(x: Double(width), y: Double(height))

        handRequest.maximumHandCount = 2
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .upRight, options: [:])
        let start = CACurrentMediaTime()
        do {
            try handler.perform([handRequest])
        } catch {
            return
        }
        let durationMs = (CACurrentMediaTime() - start) * 1000
        emaDurationMs = emaDurationMs * 0.8 + durationMs * 0.2

        let results = handRequest.results ?? []
        var hands: [HandObservation] = []
        hands.reserveCapacity(min(2, results.count))
        for result in results.prefix(2) {
            let pointsDict = result.recognizedPoints(forGroupKey: .all)
            var points: [Vec2] = []
            var confidences: [Float] = []
            for key in Self.jointKeys {
                if let p = pointsDict[key] {
                    points.append(Vec2(x: Double(p.x), y: Double(p.y)))
                    confidences.append(p.confidence)
                } else {
                    points.append(Vec2(x: -1, y: -1))
                    confidences.append(0)
                }
            }
            hands.append(HandObservation(points: points, confidences: confidences))
        }

        let frame = HandFrame(timestamp: now, hands: hands, cameraSize: cameraSize, inferenceDurationMs: durationMs)
        continuation.yield(frame)
        frameCounter += 1
    }

    private func adaptTargetFPS(now: TimeInterval) {
        let snapshot = settingsProvider()
        let thermal = ProcessInfo.processInfo.thermalState
        var target = 20
        if snapshot.batterySaver || thermal == .serious || thermal == .critical {
            target = 15
        } else if emaDurationMs > 45 {
            target = 15
        } else if emaDurationMs > 30 {
            target = 18
        } else if emaDurationMs < 16 {
            target = 24
        }
        targetFPS = target
    }

    /// Canonical Vision joint order -> HandObservation index mapping.
    static let jointKeys: [VNRecognizedPointKey] = [
        .wrist,
        .thumbCMC, .thumbMCP, .thumbIP, .thumbTip,
        .indexMCP, .indexPIP, .indexDIP, .indexTip,
        .middleMCP, .middlePIP, .middleDIP, .middleTip,
        .ringMCP, .ringPIP, .ringDIP, .ringTip,
        .littleMCP, .littlePIP, .littleDIP, .littleTip
    ]
}

enum CameraError: Error, LocalizedError {
    case noCamera, cannotAddInput, cannotAddOutput
    var errorDescription: String? {
        switch self {
        case .noCamera: return "لا توجد كاميرا خلفية على هذا الجهاز"
        case .cannotAddInput: return "تعذّر فتح الكاميرا"
        case .cannotAddOutput: return "تعذّر إعداد مخرجات الفيديو"
        }
    }
}
