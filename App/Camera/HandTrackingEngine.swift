import Foundation
import CoreImage
import SpatialCore

/// One recognized hand, joints in *sensor* normalized coordinates
/// (origin bottom-left, as Vision reports them).
public struct HandObservation: Sendable {
    /// 21 points in the canonical Vision order:
    /// wrist, thumbCMC, thumbMCP, thumbIP, thumbTip,
    /// indexMCP, indexPIP, indexDIP, indexTip,
    /// middleMCP, middlePIP, middleDIP, middleTip,
    /// ringMCP, ringPIP, ringDIP, ringTip,
    /// littleMCP, littlePIP, littleDIP, littleTip
    public var points: [Vec2]
    public var confidences: [Float]

    public init(points: [Vec2], confidences: [Float]) {
        self.points = points
        self.confidences = confidences
    }

    public func point(_ index: Int) -> Vec2? {
        guard points.indices.contains(index) else { return nil }
        if confidences.indices.contains(index), confidences[index] < 0.25 { return nil }
        return points[index]
    }

    public var wrist: Vec2? { point(0) }
    public var thumbTip: Vec2? { point(4) }
    public var indexTip: Vec2? { point(8) }
    public var middleMCP: Vec2? { point(9) }
    public var fingertips: [Vec2] {
        [8, 12, 16, 20].compactMap { point($0) }
    }
    public var allPoints: [Vec2] { points }
}

/// One inference result. Timestamps are CACurrentMediaTime-based seconds
/// (same clock the filter/FSM/arbitrator use).
public struct HandFrame: Sendable {
    public var timestamp: TimeInterval
    public var hands: [HandObservation]
    /// Sensor frame size in pixels (e.g. 1280x720).
    public var cameraSize: Vec2
    public var inferenceDurationMs: Double

    public init(timestamp: TimeInterval, hands: [HandObservation], cameraSize: Vec2, inferenceDurationMs: Double) {
        self.timestamp = timestamp
        self.hands = hands
        self.cameraSize = cameraSize
        self.inferenceDurationMs = inferenceDurationMs
    }
}

public protocol HandTrackingEngine: AnyObject {
    /// Frames arrive on this stream; the consumer is decoupled from the
    /// camera queue and runs at display rate via interpolation.
    var frames: AsyncStream<HandFrame> { get }
    func start() throws
    func stop()
    var isRunning: Bool { get }
    /// Current adaptive target (15...24 fps, 15 in Battery Saver).
    var targetFPS: Int { get }
}
