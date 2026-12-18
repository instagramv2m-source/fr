import Foundation

/// Vision normalized coordinates: origin bottom-left, x right, y up,
/// expressed in the *sensor* image space (landscape buffer, e.g. 1280x720).
public enum DisplayOrientation: Equatable, Sendable {
    case landscape
    case landscapeFlipped
    case portrait
    case portraitUpsideDown
}

/// Maps Vision normalized points into a preview rect using aspect-fill.
///
/// Pipeline: (1) rotate the normalized point + frame size into display
/// space, (2) flip y (Vision is bottom-left, views are top-left),
/// (3) scale by max(viewW/frameW, viewH/frameH) and centre (aspect fill).
public enum CoordinateMapping {
    public static func oriented(
        point: Vec2, cameraSize: Vec2, orientation: DisplayOrientation
    ) -> (point: Vec2, size: Vec2) {
        switch orientation {
        case .landscape:
            return (point, cameraSize)
        case .landscapeFlipped:
            return (Vec2(x: 1 - point.x, y: 1 - point.y), cameraSize)
        case .portrait:
            // Sensor rotated 90 degrees counter-clockwise for display.
            return (Vec2(x: point.y, y: 1 - point.x), Vec2(x: cameraSize.y, y: cameraSize.x))
        case .portraitUpsideDown:
            return (Vec2(x: 1 - point.y, y: point.x), Vec2(x: cameraSize.y, y: cameraSize.x))
        }
    }

    /// Normalized Vision point -> point in a `viewSize` rect (points, top-left origin).
    public static func viewPoint(
        visionPoint: Vec2, cameraSize: Vec2, viewSize: Vec2, orientation: DisplayOrientation
    ) -> Vec2 {
        let (p, size) = oriented(point: visionPoint, cameraSize: cameraSize, orientation: orientation)
        let pixelX = p.x * size.x
        let pixelY = (1 - p.y) * size.y
        let scale = aspectFillScale(frameSize: size, viewSize: viewSize)
        let offsetX = (viewSize.x - size.x * scale) / 2
        let offsetY = (viewSize.y - size.y * scale) / 2
        return Vec2(x: pixelX * scale + offsetX, y: pixelY * scale + offsetY)
    }

    public static func aspectFillScale(frameSize: Vec2, viewSize: Vec2) -> Double {
        guard frameSize.x > 0, frameSize.y > 0, viewSize.x > 0, viewSize.y > 0 else { return 1 }
        return max(viewSize.x / frameSize.x, viewSize.y / frameSize.y)
    }

    /// Distance between two Vision points measured in aspect-corrected
    /// view points. This is the ONLY correct way to compare hand distances:
    /// raw normalized distances distort x vs y whenever aspect != 1.
    public static func viewDistance(
        _ a: Vec2, _ b: Vec2, cameraSize: Vec2, viewSize: Vec2, orientation: DisplayOrientation
    ) -> Double {
        let pa = viewPoint(visionPoint: a, cameraSize: cameraSize, viewSize: viewSize, orientation: orientation)
        let pb = viewPoint(visionPoint: b, cameraSize: cameraSize, viewSize: viewSize, orientation: orientation)
        return pa.distance(to: pb)
    }

    /// Normalized point in *display* space (0...1 both axes, origin bottom-left).
    /// Useful when the caller wants ratios independent of the actual view size.
    public static func displayNormalized(
        visionPoint: Vec2, orientation: DisplayOrientation
    ) -> Vec2 {
        switch orientation {
        case .landscape: return visionPoint
        case .landscapeFlipped: return Vec2(x: 1 - visionPoint.x, y: 1 - visionPoint.y)
        case .portrait: return Vec2(x: visionPoint.y, y: 1 - visionPoint.x)
        case .portraitUpsideDown: return Vec2(x: 1 - visionPoint.y, y: visionPoint.x)
        }
    }
}
