import SwiftUI
import AVFoundation
import SpatialCore

struct ContentView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var windowManager: WindowManager
    @ObservedObject var cursor: HandCursorController
    @ObservedObject var youtube: YouTubePlayerController
    @ObservedObject var diagnostics: DiagnosticsMonitor
    @ObservedObject var battery: BatteryMonitor
    @ObservedObject var gamepad: GamepadInput
    @ObservedObject var head: HeadInput
    @ObservedObject var browserRegistry: BrowserSessionRegistry
    @ObservedObject var sbsSnapshotter: SBSSnapshotter

    @State private var engine: CameraHandTrackingEngine?
    @State private var previewLayer: AVCaptureVideoPreviewLayer?
    @State private var hasCamera = false
    @State private var cameraDenied = false
    @State private var sceneSize: CGSize = .zero
    @State private var handTask: Task<Void, Never>?
    @State private var touchStartedAt = Date()
    @State private var touchIsDown = false
    @State private var showCameraSettingsHint = false

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            Group {
                if settings.sbsEnabled {
                    SBSContainerView(settings: settings, snapshotter: sbsSnapshotter, fullSceneSize: size) {
                        sceneContent(size: size)
                    }
                } else {
                    sceneContent(size: size)
                }
            }
            .onAppear {
                sceneSize = size
                cursor.updateSceneSize(size)
                windowManager.ensureDefaultLayout(in: size)
                startCameraIfPermitted(size: size)
            }
            .onChange(of: size) { _, newSize in
                sceneSize = newSize
                cursor.updateSceneSize(newSize)
            }
        }
        .environment(\.locale, settings.locale)
        .environment(\.layoutDirection, settings.layoutDirection)
        .ignoresSafeArea()
        .onKeyPress(keys: [.escape, .upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
            handleKey(press)
        }
        .onKeyPress { press in
            // Character keys (Space / M / F). Guarded so typing in
            // Notes/Launcher is never hijacked.
            guard !windowManager.isTextEditing else { return .ignored }
            let ch = press.key.character.lowercased()
            if ch == " " {
                youtube.togglePlayPause()
                return .handled
            }
            if ch == "m" {
                youtube.toggleMute()
                return .handled
            }
            if ch == "f" {
                toggleNativeMode()
                return .handled
            }
            return .ignored
        }
    }

    private func sceneContent(size: CGSize) -> some View {
        ZStack {
            PassthroughView(previewLayer: previewLayer, hasCamera: hasCamera && settings.cameraEnabled, settings: settings)
                .ignoresSafeArea()

            // Background touch surface: moving a finger here drives the
            // virtual cursor as the .touch source (highest priority).
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .global)
                        .onChanged { value in
                            if !touchIsDown {
                                touchIsDown = true
                                touchStartedAt = Date()
                                cursor.touchPressed(at: value.location)
                            }
                            cursor.touchMoved(to: value.location)
                        }
                        .onEnded { value in
                            touchIsDown = false
                            let duration = Date().timeIntervalSince(touchStartedAt)
                            cursor.touchReleased(at: value.location, duration: duration)
                        }
                )
                .accessibilityLabel(Text("سطح اللمس للمؤشر الافتراضي"))

            // Windows
            ZStack {
                ForEach(windowManager.windows) { record in
                    SpatialWindowView(
                        record: record,
                        windowManager: windowManager,
                        settings: settings,
                        cursor: cursor,
                        youtube: youtube,
                        browserRegistry: browserRegistry,
                        sceneSize: size
                    )
                }
            }

            // Virtual cursor (CALayer/CADisplayLink, never SwiftUI state)
            CursorOverlayView(controller: cursor)
                .ignoresSafeArea()
                .accessibilityHidden(true)

            // Dock (open-palm toggles it)
            if settings.showDock {
                DockView(settings: settings, windowManager: windowManager, cursor: cursor, sceneSize: size)
                    .position(x: size.width / 2, y: size.height - 44)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // Native Mode exit chip (also Esc/F/gamepad-B/palm-hold paths)
            if windowManager.youtubeNativeMode {
                VStack {
                    HStack {
                        Spacer()
                        Button {
                            windowManager.youtubeNativeMode = false
                        } label: {
                            Label("خروج  Esc", systemImage: "xmark")
                                .font(.caption.bold())
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                        .accessibilityLabel(Text("الخروج من الوضع الأصلي"))
                        .virtualTarget(id: "native-exit-chip", priority: 10) {
                            windowManager.youtubeNativeMode = false
                        }
                        .padding(12)
                    }
                    Spacer()
                }
                .transition(.opacity)
            }

            // Diagnostics drawer
            if settings.showDiagnostics {
                VStack {
                    HStack {
                        Spacer()
                        DiagnosticsDrawerView(
                            settings: settings, diagnostics: diagnostics, battery: battery,
                            gamepad: gamepad, head: head, cursor: cursor, windowManager: windowManager
                        )
                        .padding(12)
                    }
                    Spacer()
                }
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }

            // Camera-denied hint with Settings deep link
            if cameraDenied {
                VStack {
                    Spacer()
                    HStack(spacing: 10) {
                        Text("الكاميرا مطفأة — تتبع اليد متوقف")
                            .font(.caption)
                        Button("فتح الإعدادات") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .virtualTarget(id: "camera-settings-link", priority: 9) {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                    }
                    .padding(10)
                    .glassBackground(settings: settings, cornerRadius: 14)
                    .padding(.bottom, settings.showDock ? 96 : 24)
                }
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: settings.showDock)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: settings.showDiagnostics)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: windowManager.youtubeNativeMode)
    }

    // MARK: - Keyboard

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        switch press.key {
        case .escape:
            if windowManager.youtubeNativeMode {
                windowManager.youtubeNativeMode = false
                return .handled
            }
            if settings.showDiagnostics {
                settings.showDiagnostics = false
                return .handled
            }
            // Palm-hold exit lives in the hand pipeline; Esc here closes top window.
            if let focused = windowManager.focusedID {
                windowManager.close(focused)
                return .handled
            }
            return .ignored
        case .leftArrow:
            if windowManager.isTextEditing { return .ignored }
            youtube.seekBy(-5)
            return .handled
        case .rightArrow:
            if windowManager.isTextEditing { return .ignored }
            youtube.seekBy(5)
            return .handled
        case .upArrow:
            cursor.gamepadMoved(by: Vec2(x: 0, y: -24))
            return .handled
        case .downArrow:
            cursor.gamepadMoved(by: Vec2(x: 0, y: 24))
            return .handled
        default:
            return .ignored
        }
    }

    private func toggleNativeMode() {
        guard windowManager.windows.contains(where: { $0.kind == .youtube }) else { return }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            windowManager.youtubeNativeMode.toggle()
        }
    }

    // MARK: - Camera + hand stream

    private func startCameraIfPermitted(size: CGSize) {
        diagnostics.startUIFPSCounter()
        cursor.applySettings()
        gamepad.start(cursor: cursor, windowManager: windowManager)
        head.start(cursor: cursor)
        head.setEnabled(settings.headEnabled)
        gamepad.setEnabled(settings.gamepadEnabled)
        cursor.windowManager = windowManager
        cursor.settings = settings
        cursor.diagnostics = diagnostics
        cursor.youtube = youtube
        cursor.browserRegistry = browserRegistry
        youtube.windowManager = windowManager
        youtube.diagnostics = diagnostics
        browserRegistry.windowManager = windowManager
        browserRegistry.diagnostics = diagnostics
        UIApplication.shared.isIdleTimerDisabled = true

        let status = AVCaptureDevice.authorizationStatus(for: .video)
        switch status {
        case .authorized:
            startEngine()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                Task { @MainActor in
                    if granted {
                        cameraDenied = false
                        startEngine()
                    } else {
                        cameraDenied = true
                        diagnostics.logError("Camera permission denied by user")
                    }
                }
            }
        case .denied, .restricted:
            cameraDenied = true
            hasCamera = false
            diagnostics.logError("Camera denied — passthrough off, spatial grid shown")
        @unknown default:
            hasCamera = false
        }
        _ = size
    }

    private func startEngine() {
        guard engine == nil else { return }
        let e = CameraHandTrackingEngine(settingsProvider: {
            CameraHandTrackingEngine.AppSettingsSnapshot(
                batterySaver: UserDefaults.standard.string(forKey: "preset") == "battery"
            )
        })
        engine = e
        previewLayer = e.makePreviewLayer()
        do {
            try e.start()
            hasCamera = true
            cameraDenied = false
            diagnostics.cameraStatus = "running"
        } catch {
            // Simulator / no back camera: grid fallback stays up.
            hasCamera = false
            diagnostics.logError("Camera start failed: \(error.localizedDescription)")
        }
        // Consume the stream on the main actor; the engine itself runs on
        // its serial camera queue.
        let cursorRef = cursor
        handTask = Task { @MainActor in
            for await frame in e.frames {
                cursorRef.feed(handFrame: frame)
            }
        }
    }

    private func stopEngine() {
        handTask?.cancel()
        handTask = nil
        engine?.stop()
    }
}
