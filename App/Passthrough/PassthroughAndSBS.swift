import SwiftUI
import AVFoundation
import UIKit

/// Rear-camera passthrough via AVCaptureVideoPreviewLayer. When there is
/// no camera (Simulator, denied permission, engine failed to start) a dark
/// spatial grid is shown instead so the UI remains fully usable.
struct PassthroughView: View {
    var previewLayer: AVCaptureVideoPreviewLayer?
    var hasCamera: Bool
    @ObservedObject var settings: AppSettings

    var body: some View {
        Group {
            if hasCamera, let previewLayer {
                PreviewLayerView(previewLayer: previewLayer)
                    .ignoresSafeArea()
            } else {
                SpatialGridView()
                    .ignoresSafeArea()
            }
        }
        .brightness(settings.preset == .batterySaver ? -0.02 : 0)
    }
}

private struct PreviewLayerView: UIViewRepresentable {
    let previewLayer: AVCaptureVideoPreviewLayer
    func makeUIView(context: Context) -> PreviewHostView {
        let view = PreviewHostView()
        view.previewLayer = previewLayer
        previewLayer.frame = view.bounds
        view.layer.addSublayer(previewLayer)
        return view
    }
    func updateUIView(_ uiView: PreviewHostView, context: Context) {
        uiView.previewLayer = previewLayer
        if previewLayer.superlayer !== uiView.layer {
            previewLayer.removeFromSuperlayer()
            uiView.layer.addSublayer(previewLayer)
        }
    }
}

final class PreviewHostView: UIView {
    var previewLayer: AVCaptureVideoPreviewLayer? {
        didSet {
            oldValue?.removeFromSuperlayer()
            if let previewLayer {
                previewLayer.frame = bounds
                previewLayer.videoGravity = .resizeAspectFill
                layer.addSublayer(previewLayer)
            }
        }
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        previewLayer?.frame = bounds
    }
}

/// Dark spatial grid fallback (Canvas): perspective floor grid + horizon
/// glow. Static (no per-frame SwiftUI state) so it costs ~nothing.
struct SpatialGridView: View {
    var body: some View {
        Canvas { context, size in
            var g = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [
                    Color(red: 0.03, green: 0.04, blue: 0.09),
                    Color(red: 0.01, green: 0.01, blue: 0.03)
                ]),
                startPoint: CGPoint(x: 0, y: 0),
                endPoint: CGPoint(x: 0, y: size.height)
            )
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(red: 0.02, green: 0.02, blue: 0.05)))
            _ = g

            let horizonY = size.height * 0.42
            // Verticals fanning from a vanishing point.
            let vanishing = CGPoint(x: size.width / 2, y: horizonY)
            let step: CGFloat = 60
            var v = size.width / -2
            while v < size.width * 1.5 {
                let bottomX = size.width / 2 + v * 2.2
                var path = Path()
                path.move(to: vanishing)
                path.addLine(to: CGPoint(x: bottomX, y: size.height))
                context.stroke(path, with: .color(Color.cyan.opacity(0.16)), lineWidth: 1)
                v += step
            }
            // Horizontals with perspective spacing.
            var y = horizonY + 6
            var gap: CGFloat = 4
            while y < size.height {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
                context.stroke(path, with: .color(Color.cyan.opacity(0.20)), lineWidth: 1)
                y += gap
                gap *= 1.28
            }
            // Horizon glow.
            var horizon = Path()
            horizon.move(to: CGPoint(x: 0, y: horizonY))
            horizon.addLine(to: CGPoint(x: size.width, y: horizonY))
            context.stroke(horizon, with: .color(Color.cyan.opacity(0.45)), lineWidth: 1.5)
        }
        .overlay(
            Text("لا توجد كاميرا — شبكة مكانية")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.55))
                .padding(.top, 8),
            alignment: .top
        )
        .background(Color(red: 0.02, green: 0.02, blue: 0.05))
        .accessibilityLabel(Text("شبكة مكانية بديلة عند غياب الكاميرا"))
    }
}

/// Snapshot holder for SBS right-eye mirroring. The timer captures the
/// window hierarchy at ~10 Hz via drawHierarchy while SBS is on.
///
/// IMPORTANT (documented in README): there is exactly ONE live scene/YouTube
/// player. The right eye is a rendered snapshot mirrored from it — never a
/// second WKWebView/player. Cost: a full-screen drawHierarchy every 100 ms
/// (~3–5 ms on modern phones) plus the snapshot image memory. iOS may
/// render GPU video surfaces (the embedded YouTube <iframe>) as black in
/// drawHierarchy snapshots on some versions — in that case the right eye
/// shows still UI while the left eye plays live video.
@MainActor
final class SBSSnapshotter: ObservableObject {
    @Published private(set) var image: UIImage?
    private var timer: Timer?

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.captureTick() }
        }
        captureTick()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func captureTick() {
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first?.windows.first(where: { $0.isKeyWindow }),
              let root = window.subviews.first else { return }
        let size = root.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        let renderer = UIGraphicsImageRenderer(size: size)
        let img = renderer.image { _ in
            root.drawHierarchy(in: root.bounds, afterScreenUpdates: false)
        }
        image = img
    }
}

/// Side-by-side wrapper: left eye = live scene (scaled to half width),
/// right eye = mirrored snapshot with parallax offset. Sliders control
/// brightness (overlay), distance (eye gap/scale), parallax (snapshot shift).
struct SBSContainerView<Content: View>: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var snapshotter: SBSSnapshotter
    var fullSceneSize: CGSize
    @ViewBuilder var content: () -> Content

    var body: some View {
        GeometryReader { proxy in
            let half = proxy.size.width / 2
            let gap = CGFloat(settings.sbsDistance) * 24
            let scale = half / max(1, fullSceneSize.width)
            ZStack {
                // LEFT EYE: live scene
                content()
                    .frame(width: fullSceneSize.width, height: fullSceneSize.height)
                    .scaleEffect(scale)
                    .frame(width: half, height: proxy.size.height, alignment: .leading)
                    .clipped()
                    .offset(x: -gap / 2)

                // RIGHT EYE: mirrored snapshot with parallax
                Group {
                    if let image = snapshotter.image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: fullSceneSize.width, height: fullSceneSize.height)
                            .scaleEffect(scale)
                            .frame(width: half, height: proxy.size.height, alignment: .trailing)
                            .clipped()
                            .offset(x: gap / 2 + CGFloat(settings.sbsParallax - 0.5) * 40)
                    } else {
                        Color.black
                            .frame(width: half, height: proxy.size.height)
                    }
                }
                .position(x: proxy.size.width * 0.75, y: proxy.size.height / 2)
            }
            .brightness(Double(settings.sbsBrightness) * 0.25)
            .onAppear { snapshotter.start() }
            .onDisappear { snapshotter.stop() }
        }
    }
}
