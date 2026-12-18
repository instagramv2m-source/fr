import SwiftUI
import WebKit
import SpatialCore

/// Registry so the cursor controller can forward virtual clicks
/// (elementFromPoint().click()) and drag-scrolls into browser windows.
@MainActor
public final class BrowserSessionRegistry {
    private var sessions: [UUID: BrowserSession] = [:]
    weak var windowManager: WindowManager?
    weak var diagnostics: DiagnosticsMonitor?

    func register(windowID: UUID, session: BrowserSession) { sessions[windowID] = session }
    func unregister(windowID: UUID) { sessions[windowID] = nil }

    func clickBrowser(windowID: UUID, at point: CGPoint) {
        sessions[windowID]?.click(at: point)
    }

    func scrollBrowser(windowID: UUID, by delta: CGPoint) {
        sessions[windowID]?.scroll(by: delta)
    }

    /// A /watch?v= navigation inside the browser: offer "play in player".
    func interceptYouTubeWatch(videoID: String, startSeconds: Int) {
        guard let wm = windowManager else { return }
        Task { @MainActor in
            wm.openWindow(kind: .youtube, in: CGSize(width: 900, height: 500), videoID: videoID)
        }
    }
}

final class BrowserSession {
    weak var webView: WKWebView?
    weak var windowManager: WindowManager?

    /// Forward a virtual click: hit-test in page coordinates and click.
    func click(at point: CGPoint) {
        guard let webView else { return }
        let js = """
        (function(){
          var x = \(Int(point.x)), y = \(Int(point.y));
          var el = document.elementFromPoint(x, y);
          if (!el) return false;
          var target = el;
          while (target && !(target.onclick || target.tagName === 'A' || target.tagName === 'BUTTON' || target.tagName === 'INPUT')) {
            target = target.parentElement;
          }
          (target || el).click();
          return true;
        })();
        """
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    /// Drag-to-scroll: move the scroll view's content offset directly
    /// (works even while the web view is interaction-disabled).
    func scroll(by delta: CGPoint) {
        guard let webView else { return }
        let scrollView = webView.scrollView
        let maxX = max(0, scrollView.contentSize.width - scrollView.bounds.width)
        let maxY = max(0, scrollView.contentSize.height - scrollView.bounds.height)
        let newX = min(max(scrollView.contentOffset.x - delta.x, 0), maxX)
        let newY = min(max(scrollView.contentOffset.y - delta.y, 0), maxY)
        scrollView.setContentOffset(CGPoint(x: newX, y: newY), animated: false)
    }
}

struct BrowserWindowView: View {
    @ObservedObject var record: WindowRecord
    @ObservedObject var windowManager: WindowManager
    @ObservedObject var settings: AppSettings
    var registry: BrowserSessionRegistry
    var sceneSize: CGSize

    @State private var coordinatorBox = BrowserCoordinatorBox()
    @State private var addressText: String = ""
    @State private var canGoBack = false
    @State private var canGoForward = false
    @State private var promptVideoID: String?
    @State private var promptStartSeconds = 0
    @FocusState private var addressFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            ZStack {
                BrowserWebView(record: record, registry: registry, coordinatorBox: coordinatorBox,
                               onNavigationChange: { back, fwd in
                                   canGoBack = back; canGoForward = fwd
                               },
                               onYouTubeWatch: { videoID, start in
                                   promptVideoID = videoID
                                   promptStartSeconds = start
                               })
                if windowManager.isPointerIsolated {
                    // Transparent shield: blocks touches to the web view
                    // while the window is dragged/resized by any source.
                    Color.clear
                        .contentShape(Rectangle())
                        .accessibilityLabel(Text("محمي أثناء السحب"))
                }
            }
            .allowsHitTesting(!windowManager.isPointerIsolated)
        }
        .onAppear {
            addressText = record.browserURL ?? "https://www.youtube.com"
        }
        .alert("تشغيل في المشغّل؟", isPresented: Binding(
            get: { promptVideoID != nil },
            set: { if !$0 { promptVideoID = nil } }
        )) {
            Button("تشغيل في المشغّل") {
                if let id = promptVideoID {
                    let start = promptStartSeconds
                    promptVideoID = nil
                    windowManager.openWindow(kind: .youtube, in: sceneSize, videoID: id)
                    _ = start
                }
            }
            Button("إلغاء", role: .cancel) { promptVideoID = nil }
        } message: {
            Text("وجد المتصفح فيديو يوتيوب. شغّله في مشغّل يوتيوب الأصلي بعناصر تحكمه؟")
        }
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Button { coordinatorBox.session?.webView?.goBack() } label: {
                Image(systemName: "chevron.backward")
            }
            .disabled(!canGoBack)
            .accessibilityLabel(Text("رجوع"))
            .virtualTarget(id: "browser-back-\(record.id)", priority: 5) {
                coordinatorBox.session?.webView?.goBack()
            }

            Button { coordinatorBox.session?.webView?.goForward() } label: {
                Image(systemName: "chevron.forward")
            }
            .disabled(!canGoForward)
            .accessibilityLabel(Text("تقدم"))
            .virtualTarget(id: "browser-fwd-\(record.id)", priority: 5) {
                coordinatorBox.session?.webView?.goForward()
            }

            TextField("عنوان أو بحث", text: $addressText)
                .textFieldStyle(.roundedBorder)
                .autocapitalization(.none)
                .disableAutocorrection(true)
                .keyboardType(.URL)
                .focused($addressFocused)
                .onChange(of: addressFocused) { _, focused in
                    windowManager.isTextEditing = focused
                }
                .onSubmit { loadAddress() }
                .submitLabel(.go)
                .accessibilityLabel(Text("شريط العنوان"))

            Button { loadAddress() } label: { Image(systemName: "arrow.right.circle.fill") }
                .accessibilityLabel(Text("فتح"))
                .virtualTarget(id: "browser-go-\(record.id)", priority: 5) { loadAddress() }

            Button { coordinatorBox.session?.webView?.reload() } label: {
                Image(systemName: "arrow.clockwise")
            }
            .accessibilityLabel(Text("إعادة تحميل"))
            .virtualTarget(id: "browser-reload-\(record.id)", priority: 5) {
                coordinatorBox.session?.webView?.reload()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial)
    }

    private func loadAddress() {
        let text = addressText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        switch YouTubeURLParser.parse(text) {
        case .video(let id, _):
            // Typed/pasted watch URL in the browser address bar: ask first.
            promptVideoID = id
            promptStartSeconds = 0
        case .playlist:
            coordinatorBox.session?.load(text: text)
        case .channelSearch(let query):
            if let url = YouTubeURLParser.searchURL(query: query) {
                addressText = url.absoluteString
                coordinatorBox.session?.load(url: url)
            }
        case .invalid:
            if let url = URL(string: text.hasPrefix("http") ? text : "https://" + text) {
                coordinatorBox.session?.load(url: url)
            }
        }
    }
}

final class BrowserCoordinatorBox {
    var session: BrowserSession?
}

extension BrowserSession {
    func load(url: URL) {
        webView?.load(URLRequest(url: url))
    }
    func load(text: String) {
        if let url = URL(string: text) { load(url: url) }
    }
}

struct BrowserWebView: UIViewRepresentable {
    @ObservedObject var record: WindowRecord
    var registry: BrowserSessionRegistry
    var coordinatorBox: BrowserCoordinatorBox
    var onNavigationChange: (Bool, Bool) -> Void
    var onYouTubeWatch: (String, Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(record: record, registry: registry, box: coordinatorBox,
                    onNavigationChange: onNavigationChange, onYouTubeWatch: onYouTubeWatch)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .clear
        coordinatorBox.session = context.coordinator.session
        context.coordinator.session.webView = webView
        registry.register(windowID: record.id, session: context.coordinator.session)
        let initial = record.browserURL.flatMap(URL.init(string:)) ?? URL(string: "https://www.youtube.com")!
        webView.load(URLRequest(url: initial))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        coordinatorBox.session = context.coordinator.session
        context.coordinator.session.webView = uiView
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        // Registry cleanup happens in Coordinator.deinit via box owner.
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let session = BrowserSession()
        private weak var record: WindowRecord?
        private weak var registry: BrowserSessionRegistry?
        private let box: BrowserCoordinatorBox
        private let onNavigationChange: (Bool, Bool) -> Void
        private let onYouTubeWatch: (String, Int) -> Void

        init(record: WindowRecord, registry: BrowserSessionRegistry, box: BrowserCoordinatorBox,
             onNavigationChange: @escaping (Bool, Bool) -> Void,
             onYouTubeWatch: @escaping (String, Int) -> Void) {
            self.record = record
            self.registry = registry
            self.box = box
            self.onNavigationChange = onNavigationChange
            self.onYouTubeWatch = onYouTubeWatch
        }

        deinit {
            if let record {
                Task { @MainActor [registry, recordID = record.id] in
                    registry?.unregister(windowID: recordID)
                }
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            onNavigationChange(webView.canGoBack, webView.canGoForward)
            if let url = webView.url {
                Task { @MainActor [record] in
                    record?.browserURL = url.absoluteString
                }
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let url = navigationAction.request.url,
               navigationAction.navigationType == .linkActivated || navigationAction.navigationType == .other {
                if url.host?.contains("youtube.com") == true,
                   url.path == "/watch",
                   case .video(let id, let start) = YouTubeURLParser.parse(url.absoluteString) {
                    // Intercept /watch?v= and offer "play in player";
                    // still allow navigation if the user cancels the alert.
                    let handler = onYouTubeWatch
                    DispatchQueue.main.async {
                        handler(id, start)
                    }
                }
            }
            decisionHandler(.allow)
        }
    }
}
