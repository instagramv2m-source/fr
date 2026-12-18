import Foundation

/// One window's target placement on the front arc ("رتب أمامي").
public struct ArcPlacement: Equatable, Sendable {
    /// Offset from the arc centre, in points.
    public var offset: Vec2
    /// Yaw in degrees (applied with rotation3DEffect, axis (0,1,0)).
    public var angleDegrees: Double
    /// Depth scale: focused window is largest/front, edges recede.
    public var scale: Double
    /// Signed steps from the focused window (0 = focused).
    public var stepsFromFocus: Int
    public var zIndex: Double

    public init(offset: Vec2, angleDegrees: Double, scale: Double, stepsFromFocus: Int, zIndex: Double) {
        self.offset = offset
        self.angleDegrees = angleDegrees
        self.scale = scale
        self.stepsFromFocus = stepsFromFocus
        self.zIndex = zIndex
    }
}

/// Pure arc math so it is unit-testable without SwiftUI.
public enum ArcLayout {
    /// - Parameters:
    ///   - count: number of windows.
    ///   - focusedIndex: index of the focused window (centre, front).
    ///   - radius: arc radius in points (caller derives from viewport size).
    ///   - anglePerStep: degrees between neighbouring windows.
    ///   - maxAngle: clamp so far windows don't turn edge-on.
    public static func placements(
        count: Int,
        focusedIndex: Int,
        radius: Double = 900,
        anglePerStep: Double = 16,
        maxAngle: Double = 48
    ) -> [ArcPlacement] {
        guard count > 0 else { return [] }
        let focus = min(max(focusedIndex, 0), count - 1)
        return (0..<count).map { i in
            let steps = i - focus
            let rawAngle = Double(steps) * anglePerStep
            let angle = min(max(rawAngle, -maxAngle), maxAngle)
            let radians = angle * Double.pi / 180.0
            // Point on a circle of `radius` centred behind the user:
            // x swings out, z recedes (expressed as a smaller scale +
            // a slight y-drop for far windows so depth reads visually).
            let x = radius * sin(radians)
            let recede = radius * (1 - cos(radians))
            let scale = 1.0 / (1.0 + Double(abs(steps)) * 0.16)
            let y = recede * 0.18
            return ArcPlacement(
                offset: Vec2(x: x, y: y),
                angleDegrees: -angle,
                scale: scale,
                stepsFromFocus: steps,
                zIndex: Double(count - abs(steps))
            )
        }
    }

    /// Default radius from a viewport: wide enough that a 16:9 window at
    /// centre plus two neighbours fit without overlap on phones.
    public static func radius(forViewportWidth width: Double) -> Double {
        max(500, width * 1.6)
    }
}
