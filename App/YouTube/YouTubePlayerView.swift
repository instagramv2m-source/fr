import SwiftUI
import WebKit
import MediaPlayer
import SpatialCore

/// The single YouTube WKWebView: official IFrame Player API, locked 16:9
/// container, inline playback, black background. Loaded with
/// loadHTMLString(baseURL: https://<bundle-id>) so Referer == origin.
struct YouTubePlayerView: UIViewRepresentable {
    @ObservedObject var controller: YouTubePlayerController
    var nativeMode: Bool
    /// Pointer isolation (spec section 1): while a window is dragged or
    /// resized the web view itself is interaction-disabled.
    var pointerIsolated: Bool = false

    func makeCoordinator() -> Coordinator { Coordinator(controller: controller) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.add(context.coordinator, name: "yt")
        // A web view of at least 200x200 is required by the IFrame API
        // (spec: aim 480x270+). The window enforces min 280pt wide.
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.backgroundColor = .black
        webView.isOpaque = true
        webView.navigationDelegate = context.coordinator
        controller.webView = webView

        let bundleID = Bundle.main.bundleIdentifier ?? "com.spatialospro.app"
        let baseURL = URL(string: "https://\(bundleID)")!
        let html = Self.pageHTML(origin: "https://\(bundleID)")
        webView.loadHTMLString(html, baseURL: baseURL)
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        controller.webView = uiView
        // Native Mode: real touches pass straight through. Isolation wins
        // over everything while a drag/resize session is active.
        uiView.isUserInteractionEnabled = !pointerIsolated
        _ = nativeMode
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        weak var controller: YouTubePlayerController?
        init(controller: YouTubePlayerController) { self.controller = controller }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            // Player 'ready' arrives through the message handler; nothing
            // else to do here. Deliberately no second player is created.
        }
    }

    static func pageHTML(origin: String) -> String {
        """
        <!DOCTYPE html>
        <html>
        <head>
        <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no">
        <style>
          html, body { margin:0; padding:0; background:#000; width:100%; height:100%; overflow:hidden; }
          #player { position:absolute; top:0; left:0; right:0; bottom:0; }
          iframe { width:100% !important; height:100% !important; border:0; display:block; }
        </style>
        </head>
        <body>
        <div id="player"></div>
        <script>
          function post(obj){ try{ window.webkit.messageHandlers.yt.postMessage(obj); }catch(e){} }
          var tag = document.createElement('script');
          tag.src = "https://www.youtube.com/iframe_api";
          var first = document.getElementsByTagName('script')[0];
          first.parentNode.insertBefore(tag, first);
          window.ytPlayer = null;
          function onYouTubeIframeAPIReady(){
            window.ytPlayer = new YT.Player('player', {
              width: '100%', height: '100%',
              playerVars: {
                'playsinline': 1,
                'rel': 0,
                'modestbranding': 1,
                'enablejsapi': 1,
                'origin': '\(origin)',
                'iv_load_policy': 3
              },
              events: {
                'onReady': function(e){
                  post({event:'ready'});
                  setInterval(function(){
                    try{
                      var p = window.ytPlayer;
                      var buffered = 0;
                      try {
                        var ranges = p.getVideoLoadedFraction();
                        buffered = (ranges || 0) * (p.getDuration() || 0);
                      } catch(err){}
                      post({
                        event:'progress',
                        currentTime: p.getCurrentTime(),
                        duration: p.getDuration(),
                        buffered: buffered,
                        rate: p.getPlaybackRate(),
                        muted: p.isMuted()
                      });
                    }catch(err){}
                  }, 250);
                },
                'onStateChange': function(e){ post({event:'state', data:e.data}); },
                'onError': function(e){ post({event:'error', data:e.data}); },
                'onPlaybackRateChange': function(e){ post({event:'playbackRate', data:e.data}); }
              }
            });
          }
        </script>
        </body>
        </html>
        """
    }
}

/// System volume control. iOS ignores scripted (web) volume, so actual
/// volume goes through MPVolumeView + AVAudioSession.outputVolume.
struct SystemVolumeView: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.showsRouteButton = false
        view.tintColor = .white
        return view
    }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

/// Native control bar BELOW the video (never covers YouTube's own UI):
/// play/pause, seek slider, mute, system volume, speed, loop, Native Mode.
struct YouTubeControlBar: View {
    @ObservedObject var controller: YouTubePlayerController
    @ObservedObject var windowManager: WindowManager
    @State private var seekingValue: Double?
    @State private var showSpeedMenu = false

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                Button {
                    controller.togglePlayPause()
                } label: {
                    Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3)
                        .frame(width: 36, height: 36)
                }
                .accessibilityLabel(Text("تشغيل/إيقاف"))

                Text(controller.timeLabel)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Slider(
                    value: Binding(
                        get: { seekingValue ?? controller.currentTime },
                        set: { seekingValue = $0 }
                    ),
                    in: 0...(max(0.01, controller.duration)),
                    onEditingChanged: { editing in
                        if !editing, let value = seekingValue {
                            controller.seek(to: value)
                            seekingValue = nil
                        }
                    }
                )
                .accessibilityLabel(Text("التمرير في الفيديو"))
            }

            HStack(spacing: 14) {
                Button { controller.toggleMute() } label: {
                    Image(systemName: controller.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                }
                .accessibilityLabel(Text("كتم/إلغاء الكتم"))

                SystemVolumeView()
                    .frame(width: 110, height: 24)
                    .accessibilityLabel(Text("مستوى الصوت"))

                Spacer()

                Menu {
                    ForEach(YouTubePlayerController.availableRates, id: \.self) { rate in
                        Button {
                            controller.setPlaybackRate(rate)
                        } label: {
                            HStack {
                                Text(Self.rateLabel(rate))
                                if abs(controller.playbackRate - rate) < 0.001 {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Text(Self.rateLabel(controller.playbackRate))
                        .font(.caption.bold())
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                .accessibilityLabel(Text("سرعة التشغيل"))

                Button { controller.loopEnabled.toggle() } label: {
                    Image(systemName: "repeat")
                        .foregroundStyle(controller.loopEnabled ? Color.accentColor : Color.secondary)
                }
                .accessibilityLabel(Text("تكرار"))

                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                        windowManager.youtubeNativeMode = true
                    }
                } label: {
                    Label("الوضع الأصلي", systemImage: "arrow.up.left.arrow.down.right")
                        .font(.caption.bold())
                }
                .buttonStyle(.bordered)
                .accessibilityLabel(Text("الدخول في الوضع الأصلي"))
            }
            .font(.body)

            if let error = controller.errorText {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Color.black.opacity(0.88))
        .foregroundStyle(.white)
    }

    static func rateLabel(_ rate: Double) -> String {
        if rate == 1.0 { return "1×" }
        return String(format: "%g×", rate)
    }
}
