import SwiftUI

@MainActor
final class AppEnvironment: ObservableObject {
    let settings = AppSettings()
    let windowManager = WindowManager()
    let cursor = HandCursorController()
    let youtube = YouTubePlayerController()
    let diagnostics = DiagnosticsMonitor()
    let battery = BatteryMonitor()
    let gamepad = GamepadInput()
    let head = HeadInput()
    let browserRegistry = BrowserSessionRegistry()
    let sbsSnapshotter = SBSSnapshotter()

    init() {
        // Wire everything before first render so no view sees nil collaborators.
        cursor.windowManager = windowManager
        cursor.settings = settings
        cursor.diagnostics = diagnostics
        cursor.youtube = youtube
        cursor.browserRegistry = browserRegistry
        youtube.windowManager = windowManager
        youtube.diagnostics = diagnostics
        browserRegistry.windowManager = windowManager
        browserRegistry.diagnostics = diagnostics
        battery.start(settings: settings, diagnostics: diagnostics)
        diagnostics.startUIFPSCounter()
        Task { await diagnostics.runSelfCheck() }
        // Keep the screen awake (spec section 5).
        UIApplication.shared.isIdleTimerDisabled = true
    }
}

@main
struct SpatialOSProApp: App {
    @StateObject private var env = AppEnvironment()

    var body: some Scene {
        WindowGroup {
            ContentView(
                settings: env.settings,
                windowManager: env.windowManager,
                cursor: env.cursor,
                youtube: env.youtube,
                diagnostics: env.diagnostics,
                battery: env.battery,
                gamepad: env.gamepad,
                head: env.head,
                browserRegistry: env.browserRegistry,
                sbsSnapshotter: env.sbsSnapshotter
            )
            .environment(\.locale, env.settings.locale)
            .environment(\.layoutDirection, env.settings.layoutDirection)
        }
    }
}
