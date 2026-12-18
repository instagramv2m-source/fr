import XCTest
@testable import SpatialCore

final class CoordinateMappingTests: XCTestCase {
    let cam = Vec2(x: 1280, y: 720)
    let view = Vec2(x: 800, y: 400) // landscape phone

    func testCentreMapsToCentreInEveryOrientation() {
        for o in [DisplayOrientation.landscape, .landscapeFlipped, .portrait, .portraitUpsideDown] {
            let p = CoordinateMapping.viewPoint(
                visionPoint: Vec2(x: 0.5, y: 0.5), cameraSize: cam, viewSize: view, orientation: o
            )
            XCTAssertEqual(p.x, 400, accuracy: 1e-6, "\(o)")
            XCTAssertEqual(p.y, 200, accuracy: 1e-6, "\(o)")
        }
    }

    func testLandscapeBottomLeftIsBottomLeftOfView() {
        // Vision origin bottom-left -> view (0, height) before aspect-fill crop.
        // With a 16:9-ish fill the x edges crop symmetrically; y must be at bottom.
        let p = CoordinateMapping.viewPoint(
            visionPoint: .zero, cameraSize: cam, viewSize: Vec2(x: 1280, y: 720), orientation: .landscape
        )
        XCTAssertEqual(p.x, 0, accuracy: 1e-6)
        XCTAssertEqual(p.y, 720, accuracy: 1e-6)
        let top = CoordinateMapping.viewPoint(
            visionPoint: Vec2(x: 1, y: 1), cameraSize: cam, viewSize: Vec2(x: 1280, y: 720), orientation: .landscape
        )
        XCTAssertEqual(top.x, 1280, accuracy: 1e-6)
        XCTAssertEqual(top.y, 0, accuracy: 1e-6)
    }

    func testPortraitRotation() {
        // Vision (1,0) in sensor space -> portrait display top-left area x=0,y(display up)=0
        // displayNormalized portrait: (y, 1-x) = (0, 0) -> top-left in view coords.
        let n = CoordinateMapping.displayNormalized(visionPoint: Vec2(x: 1, y: 0), orientation: .portrait)
        XCTAssertEqual(n, .zero)
        let n2 = CoordinateMapping.displayNormalized(visionPoint: .zero, orientation: .portrait)
        XCTAssertEqual(n2, Vec2(x: 0, y: 1))
    }

    func testAspectFillCropsHorizontallyOnTallView() {
        // 1280x720 frame into a square 720x720 view: scale by height,
        // x cropped symmetrically, centre preserved.
        let p = CoordinateMapping.viewPoint(
            visionPoint: Vec2(x: 0.5, y: 0.5), cameraSize: cam, viewSize: Vec2(x: 720, y: 720), orientation: .landscape
        )
        XCTAssertEqual(p.x, 360, accuracy: 1e-6)
        XCTAssertEqual(p.y, 360, accuracy: 1e-6)
        let left = CoordinateMapping.viewPoint(
            visionPoint: .zero, cameraSize: cam, viewSize: Vec2(x: 720, y: 720), orientation: .landscape
        )
        XCTAssertLessThan(left.x, 0) // cropped off-screen left, as aspect-fill dictates
    }

    func testViewDistanceUsesAspectCorrectedPixels() {
        // In landscape, a 0.1 move in x (128px of 1280) must be ~2x a 0.1 move
        // in y (72px of 720) BEFORE fill scaling; after fill both scale equally,
        // so the ratio stays ~128/72. Raw normalized distance would say 1:1.
        let dx = CoordinateMapping.viewDistance(
            Vec2(x: 0.5, y: 0.5), Vec2(x: 0.6, y: 0.5),
            cameraSize: cam, viewSize: Vec2(x: 1280, y: 720), orientation: .landscape
        )
        let dy = CoordinateMapping.viewDistance(
            Vec2(x: 0.5, y: 0.5), Vec2(x: 0.5, y: 0.6),
            cameraSize: cam, viewSize: Vec2(x: 1280, y: 720), orientation: .landscape
        )
        XCTAssertEqual(dx, 128, accuracy: 1e-6)
        XCTAssertEqual(dy, 72, accuracy: 1e-6)
    }

    func testArcLayoutFocusIsCentreFront() {
        let placements = ArcLayout.placements(count: 3, focusedIndex: 1)
        XCTAssertEqual(placements[1].stepsFromFocus, 0)
        XCTAssertEqual(placements[1].offset.x, 0, accuracy: 1e-9)
        XCTAssertEqual(placements[1].angleDegrees, 0, accuracy: 1e-9)
        XCTAssertGreaterThan(placements[1].scale, placements[0].scale)
        XCTAssertGreaterThan(placements[1].zIndex, placements[0].zIndex)
        XCTAssertLessThan(placements[0].offset.x, 0)
        XCTAssertGreaterThan(placements[2].offset.x, 0)
    }
}
