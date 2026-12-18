import UIKit
import QuartzCore

/// View-space cursor rendered entirely in CALayer, refreshed by a
/// CADisplayLink at display rate (60/120 Hz). No per-frame SwiftUI state.
final class CursorRootView: UIView {
    weak var controller: HandCursorController?

    private let skeletonLayer = CAShapeLayer()
    private let dwellLayer = CAShapeLayer()
    private let pinchRingLayer = CAShapeLayer()
    private let dotLayer = CAShapeLayer()
    private let coreLayer = CAShapeLayer()
    private let dragLayer = CAShapeLayer()
    private var link: CADisplayLink?
    private var lastDraw: CFTimeInterval = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        for layer in [skeletonLayer, dwellLayer, pinchRingLayer, dotLayer, coreLayer, dragLayer] {
            layer.fillColor = UIColor.clear.cgColor
            self.layer.addSublayer(layer)
        }
        skeletonLayer.strokeColor = UIColor.systemTeal.withAlphaComponent(0.85).cgColor
        skeletonLayer.lineWidth = 2
        skeletonLayer.lineJoin = .round
        dwellLayer.strokeColor = UIColor.systemOrange.cgColor
        dwellLayer.lineWidth = 3
        pinchRingLayer.strokeColor = UIColor.white.withAlphaComponent(0.95).cgColor
        pinchRingLayer.lineWidth = 2.5
        dotLayer.fillColor = UIColor.white.cgColor
        dotLayer.strokeColor = UIColor.black.withAlphaComponent(0.35).cgColor
        dotLayer.lineWidth = 1
        coreLayer.fillColor = UIColor.systemBlue.cgColor
        dragLayer.strokeColor = UIColor.systemBlue.withAlphaComponent(0.9).cgColor
        dragLayer.lineWidth = 2

        let l = CADisplayLink(target: self, selector: #selector(tick))
        l.add(to: .main, forMode: .common)
        link = l
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit { link?.invalidate() }

    @objc private func tick(link: CADisplayLink) {
        guard let controller else { return }
        let now = CACurrentMediaTime()
        // Only redraw when we have a new display timestamp.
        if link.timestamp == lastDraw { return }
        lastDraw = link.timestamp
        let snap = controller.snapshot(now: now)
        draw(snap)
    }

    private func draw(_ snap: HandCursorController.CursorSnapshot) {
        let hidden = !snap.visible
        isHidden = hidden
        if hidden {
            skeletonLayer.path = nil
            dwellLayer.path = nil
            pinchRingLayer.path = nil
            dotLayer.path = nil
            coreLayer.path = nil
            dragLayer.path = nil
            return
        }
        let center = CGPoint(x: snap.position.x, y: snap.position.y)

        // Skeleton
        if snap.showSkeleton, snap.skeleton.count == 21 {
            let path = CGMutablePath()
            for (a, b) in snap.skeletonEdges where snap.skeleton.indices.contains(a) && snap.skeleton.indices.contains(b) {
                let pa = snap.skeleton[a], pb = snap.skeleton[b]
                if pa.x < -999 || pb.x < -999 { continue }
                path.move(to: CGPoint(x: pa.x, y: pa.y))
                path.addLine(to: CGPoint(x: pb.x, y: pb.y))
            }
            skeletonLayer.path = path
        } else {
            skeletonLayer.path = nil
        }

        // Dwell ring (orange arc filling over time)
        if snap.dwellProgress >= 0 {
            let rect = CGRect(x: center.x - 22, y: center.y - 22, width: 44, height: 44)
            let path = CGMutablePath()
            path.addArc(center: center, radius: 22, startAngle: -CGFloat.pi / 2,
                        endAngle: -CGFloat.pi / 2 + CGFloat(snap.dwellProgress) * 2 * CGFloat.pi, clockwise: false)
            dwellLayer.path = path
            dwellLayer.bounds = rect
            dwellLayer.position = center
        } else {
            dwellLayer.path = nil
        }

        // Pinch-progress ring (white): radius shrinks as pinch closes.
        let pinchRadius: CGFloat = snap.isPinched ? 10 : (16 - CGFloat(snap.pinchProgress) * 6)
        let pinchPath = CGMutablePath()
        pinchPath.addArc(center: center, radius: pinchRadius, startAngle: 0, endAngle: 2 * CGFloat.pi, clockwise: true)
        pinchRingLayer.path = pinchPath
        pinchRingLayer.position = .zero

        // Outer dot (white ring) + blue core
        let dotPath = CGMutablePath()
        dotPath.addArc(center: center, radius: snap.isDragging ? 13 : 8, startAngle: 0, endAngle: 2 * CGFloat.pi, clockwise: true)
        dotLayer.path = dotPath
        let corePath = CGMutablePath()
        corePath.addArc(center: center, radius: snap.isPinched ? 3.5 : 4.5, startAngle: 0, endAngle: 2 * CGFloat.pi, clockwise: true)
        coreLayer.path = corePath

        if snap.isDragging {
            let dragPath = CGMutablePath()
            dragPath.addArc(center: center, radius: 18, startAngle: 0, endAngle: 2 * CGFloat.pi, clockwise: true)
            dragLayer.path = dragPath
        } else {
            dragLayer.path = nil
        }
    }
}

struct CursorOverlayView: UIViewRepresentable {
    var controller: HandCursorController

    func makeUIView(context: Context) -> CursorRootView {
        let view = CursorRootView(frame: .zero)
        view.controller = controller
        return view
    }

    func updateUIView(_ uiView: CursorRootView, context: Context) {
        uiView.controller = controller
        uiView.frame = uiView.superview?.bounds ?? .zero
    }
}
