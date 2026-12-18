import Foundation
import WebKit
import UIKit
import SpatialCore

/// Owns the ONE YouTube player state. The WKWebView lives in
/// YouTubePlayerView; this controller is the typed JS bridge surface.
///
/// iOS realities (spec section 5) encoded here:
/// - loadHTMLString with baseURL https://<bundle-id> so the Referer matches
///   the `origin` playerVar (missing/mismatched origin = Error 153).
/// - Scripted volume is ignored by iOS: mute()/unMute() only, plus an
///   MPVolumeView in the control bar for real volume.
/// - No background playback: pause on app background, resume only if the
///   user was playing and we're foregrounded again with >50% visibility.
@MainActor
public final class YouTubePlayerController: NSObject, ObservableObject, WKScriptMessageHandler {
    @Published public private(set) var isReady = false
    @Published public private(set) var isPlaying = false
    @Published public private(set) var currentTime: Double = 0
    @Published public private(set) var duration: Double = 0
    @Published public private(set) var playbackRate: Double = 1.0
    @Published public private(set) var isMuted = false
    @Published public private(set) var bufferedSeconds: Double = 0
    @Published public var loopEnabled = false
    @Published public private(set) var errorText: String?
    @Published public private(set) var videoID: String?

    weak var webView: WKWebView?
    weak var windowManager: WindowManager?
    weak var diagnostics: DiagnosticsMonitor?

    private var wasPlayingBeforeBackground = false
    private var visibleFraction: Double = 1.0
    private var pendingVideoID: String?
    private var pendingStartSeconds = 0
    private var observersRegistered = false

    override init() {
        super.init()
        registerLifecycleObservers()
    }

    private func registerLifecycleObservers() {
        guard !observersRegistered else { return }
        observersRegistered = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(appDidEnterBackground),
            name: UIApplication.didEnterBackgroundNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(appWillEnterForeground),
            name: UIApplication.willEnterForegroundNotification, object: nil
        )
    }

    @objc private func appDidEnterBackground() {
        wasPlayingBeforeBackground = isPlaying
        if isPlaying { pause() }
    }

    @objc private func appWillEnterForeground() {
        if wasPlayingBeforeBackground && visibleFraction > 0.5 {
            play()
        }
        wasPlayingBeforeBackground = false
    }

    // MARK: - Loading

    func load(videoID: String, startSeconds: Int = 0) {
        pendingVideoID = videoID
        pendingStartSeconds = startSeconds
        self.videoID = videoID
        errorText = nil
        if isReady {
            cue(videoID: videoID, startSeconds: startSeconds)
        }
        // If not ready yet, userContentDidTerminate/start handler loads on ready.
    }

    func setVisibleFraction(_ fraction: Double) {
        let wasVisible = visibleFraction > 0.5
        visibleFraction = fraction
        let isVisible = fraction > 0.5
        if wasVisible && !isVisible && isPlaying {
            pause()
        }
    }

    // MARK: - Commands (called from the native control bar / cursor clicks)

    func play() { call("playVideo") }
    func pause() { call("pauseVideo") }
    func togglePlayPause() {
        isPlaying ? pause() : play()
    }
    func seek(to seconds: Double) { call("seekTo", args: [seconds, true]) }
    func seekBy(_ delta: Double) { seek(to: max(0, currentTime + delta)) }
    func setPlaybackRate(_ rate: Double) {
        playbackRate = rate
        call("setPlaybackRate", args: [rate])
    }
    func mute() {
        isMuted = true
        call("mute")
    }
    func unMute() {
        isMuted = false
        call("unMute")
    }
    func toggleMute() { isMuted ? unMute() : mute() }

    private func cue(videoID: String, startSeconds: Int) {
        call("loadVideoById", args: [[
            "videoId": videoID,
            "startSeconds": startSeconds
        ]])
    }

    private func call(_ function: String, args: [Any] = []) {
        guard let webView else { return }
        let argsJSON = (try? JSONSerialization.data(withJSONObject: args))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        let js = "window.ytPlayer && window.ytPlayer.\(function).apply(window.ytPlayer, \(argsJSON));"
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    // MARK: - WKScriptMessageHandler

    nonisolated public func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "yt" else { return }
        let body = message.body
        Task { @MainActor [weak self] in
            self?.handle(body: body)
        }
    }

    private func handle(body: Any) {
        guard let dict = body as? [String: Any],
              let event = dict["event"] as? String else { return }
        switch event {
        case "ready":
            isReady = true
            if let pending = pendingVideoID {
                cue(videoID: pending, startSeconds: pendingStartSeconds)
                pendingVideoID = nil
            }
        case "state":
            let state = (dict["data"] as? Int) ?? -1
            // YT.PlayerState: -1 unstarted, 0 ended, 1 playing, 2 paused, 3 buffering, 5 cued
            isPlaying = (state == 1)
            if state == 0 && loopEnabled {
                seek(to: 0)
                play()
            }
        case "error":
            let code = (dict["data"] as? Int) ?? 0
            errorText = YouTubePlayerErrorText.arabic(forCode: code)
            diagnostics?.logError("YouTube error \(code): \(errorText ?? "")")
        case "progress":
            if let t = dict["currentTime"] as? Double { currentTime = t }
            if let d = dict["duration"] as? Double { duration = d }
            if let b = dict["buffered"] as? Double { bufferedSeconds = b }
            if let r = dict["rate"] as? Double { playbackRate = r }
            if let m = dict["muted"] as? Bool { isMuted = m }
        case "playbackRate":
            if let r = dict["data"] as? Double { playbackRate = r }
        default:
            break
        }
    }

    var timeLabel: String {
        "\(Self.formatTime(currentTime)) / \(Self.formatTime(duration))"
    }

    static func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }

    static let availableRates: [Double] = [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0]
}
