import SwiftUI
import SpatialCore

/// One floating glass window: drag bar, content, 4 corner resize handles.
/// Real touch drags here; virtual-cursor drags go through
/// HandCursorController sessions (both end at WindowManager).
struct SpatialWindowView: View {
    @ObservedObject var record: WindowRecord
    @ObservedObject var windowManager: WindowManager
    @ObservedObject var settings: AppSettings
    @ObservedObject var cursor: HandCursorController
    @ObservedObject var youtube: YouTubePlayerController
    var browserRegistry: BrowserSessionRegistry
    var sceneSize: CGSize

    @State private var dragStartOrigin: CGPoint = .zero
    @State private var resizeStartFrame: CGRect = .zero

    var body: some View {
        let frame = record.frame
        let displayFrame = windowManager.displayedFrame(of: record)
        let isFocused = windowManager.focusedID == record.id
        let isNativeYouTube = record.kind == .youtube && windowManager.youtubeNativeMode

        ZStack(alignment: .topLeading) {
            content
                .frame(width: frame.width, height: frame.height)

            if !isNativeYouTube {
                chromeHeader(isFocused: isFocused)
                    .frame(width: frame.width, height: 44)
            }

            // Corner resize handles (44pt targets, real touch).
            if !isNativeYouTube {
                ForEach(WindowManager.Corner.allCases(), id: \.self) { corner in
                    resizeHandle(corner)
                }
            }
        }
        .frame(width: frame.width, height: frame.height)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(isNativeYouTube ? Color.black : Color.clear)
        )
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(isFocused ? Color.accentColor.opacity(0.9) : Color.white.opacity(0.18),
                        lineWidth: isFocused ? 2 : 1)
        )
        .shadow(color: Color.black.opacity(isFocused ? 0.45 : 0.25),
                radius: isFocused ? 22 : 12, y: 8)
        .position(x: displayFrame.midX, y: displayFrame.midY)
        .rotation3DEffect(
            .degrees(record.arcPlacement?.angleDegrees ?? 0),
            axis: (x: 0, y: 1, z: 0),
            perspective: 0.55
        )
        .scaleEffect(record.arcPlacement?.scale ?? 1.0)
        .zIndex(record.zIndex)
        .onTapGesture {
            windowManager.focus(record.id)
        }
        .onChange(of: displayFrame) { _, newFrame in
            // >50% visibility gate for the (single) YouTube player.
            if record.kind == .youtube {
                let sceneRect = CGRect(origin: .zero, size: sceneSize)
                let visible = newFrame.intersection(sceneRect)
                let area = max(1, newFrame.width * newFrame.height)
                let fraction = max(0, visible.width * visible.height) / area
                youtube.setVisibleFraction(Double(fraction))
            }
        }
        .onAppear {
            if record.kind == .youtube, let id = record.videoID {
                youtube.load(videoID: id)
            }
        }
        .onChange(of: record.videoID) { _, newID in
            if record.kind == .youtube, let newID {
                youtube.load(videoID: newID)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        VStack(spacing: 0) {
            // 44pt drag bar (hidden in Native Mode).
            if !(record.kind == .youtube && windowManager.youtubeNativeMode) {
                Color.clear.frame(height: 44)
            }
            switch record.kind {
            case .youtube:
                YouTubeContent(record: record, windowManager: windowManager, youtube: youtube)
            case .browser:
                BrowserWindowView(record: record, windowManager: windowManager,
                                  settings: settings, registry: browserRegistry,
                                  sceneSize: sceneSize)
            case .notes:
                NotesContent(record: record, windowManager: windowManager, settings: settings)
            case .launcher:
                LauncherContent(record: record, windowManager: windowManager,
                                cursor: cursor, sceneSize: sceneSize)
            }
        }
    }

    private func chromeHeader(isFocused: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: record.kind.systemImage)
                .foregroundStyle(.secondary)
            Text(record.title)
                .font(.subheadline.bold())
                .lineLimit(1)
            Spacer()
            if record.kind != .launcher {
                Button {
                    windowManager.focus(record.id)
                } label: {
                    Image(systemName: "arrow.up.left.arrow.down.right")
                        .font(.caption)
                }
                .accessibilityLabel(Text("تركيز النافذة"))
                .virtualTarget(id: "win-focus-\(record.id)", priority: 6) { [windowManager, id = record.id] in
                    windowManager.focus(id)
                }
            }
            Button {
                windowManager.close(record.id)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .accessibilityLabel(Text("إغلاق النافذة"))
            .virtualTarget(id: "win-close-\(record.id)", priority: 6) { [windowManager, id = record.id] in
                windowManager.close(id)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    if dragStartOrigin == .zero {
                        dragStartOrigin = record.frame.origin
                        windowManager.focus(record.id)
                        windowManager.isPointerIsolated = true
                    }
                    let target = CGPoint(x: dragStartOrigin.x + value.translation.width,
                                         y: dragStartOrigin.y + value.translation.height)
                    // Real-touch drags bypass the virtual cursor.
                    cursor.touchMoved(to: CGPoint(x: target.x + record.frame.width / 2,
                                                  y: target.y + 22))
                    windowManager.moveWindow(record.id, to: target, sceneSize: sceneSize)
                }
                .onEnded { _ in
                    dragStartOrigin = .zero
                    windowManager.isPointerIsolated = false
                    windowManager.persistSoon()
                }
        )
        .glassBackground(settings: settings, cornerRadius: 18)
    }

    @ViewBuilder
    private func resizeHandle(_ corner: WindowManager.Corner) -> some View {
        let frame = record.frame
        let x: CGFloat
        let y: CGFloat
        switch corner {
        case .topLeft: x = 0; y = 0
        case .topRight: x = frame.width - 28; y = 0
        case .bottomLeft: x = 0; y = frame.height - 28
        case .bottomRight: x = frame.width - 28; y = frame.height - 28
        }
        Circle()
            .fill(Color.white.opacity(0.0))
            .overlay(
                Image(systemName: Self.handleImage(corner))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .padding(6)
                    .background(Circle().fill(.ultraThinMaterial))
            )
            .frame(width: 28, height: 28)
            .offset(x: x, y: y)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        if resizeStartFrame == .zero {
                            resizeStartFrame = record.frame
                            windowManager.focus(record.id)
                            windowManager.isPointerIsolated = true
                        }
                        // value.location is in global (= scene, full-screen root) coords.
                        windowManager.resizeWindow(record.id, corner: corner, to: value.location, sceneSize: sceneSize)
                    }
                    .onEnded { _ in
                        resizeStartFrame = .zero
                        windowManager.isPointerIsolated = false
                        windowManager.persistSoon()
                    }
            )
            .accessibilityLabel(Text("مقبض تغيير الحجم"))
    }

    static func handleImage(_ corner: WindowManager.Corner) -> String {
        switch corner {
        case .topLeft: return "arrow.up.left"
        case .topRight: return "arrow.up.right"
        case .bottomLeft: return "arrow.down.left"
        case .bottomRight: return "arrow.down.right"
        }
    }
}

private extension WindowManager.Corner {
    static func allCases() -> [WindowManager.Corner] {
        [.topLeft, .topRight, .bottomLeft, .bottomRight]
    }
}

// MARK: - Content bodies

private struct YouTubeContent: View {
    @ObservedObject var record: WindowRecord
    @ObservedObject var windowManager: WindowManager
    @ObservedObject var youtube: YouTubePlayerController

    var body: some View {
        let native = windowManager.youtubeNativeMode
        VStack(spacing: 0) {
            ZStack(alignment: .topTrailing) {
                YouTubePlayerView(controller: youtube, nativeMode: native,
                                  pointerIsolated: windowManager.isPointerIsolated)
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .background(Color.black)
                    .allowsHitTesting(!windowManager.isPointerIsolated)
                if windowManager.isPointerIsolated {
                    // Transparent shield while dragged/resized (spec section 1).
                    Color.clear.contentShape(Rectangle())
                }
                if native {
                    Button {
                        windowManager.youtubeNativeMode = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.bold())
                            .padding(8)
                            .background(Circle().fill(.ultraThinMaterial))
                    }
                    .padding(10)
                    .accessibilityLabel(Text("الخروج من الوضع الأصلي"))
                    .virtualTarget(id: "yt-exit-native", priority: 10) { [windowManager] in
                        windowManager.youtubeNativeMode = false
                    }
                }
            }
            if !native {
                YouTubeControlBar(controller: youtube, windowManager: windowManager)
                    .frame(height: 64)
            } else {
                Color.clear.frame(height: 0)
            }
            if let error = youtube.errorText, !native {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 8)
            }
        }
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, native ? 0 : 6)
        .onAppear {
            if let id = record.videoID { youtube.load(videoID: id) }
        }
    }
}

private struct NotesContent: View {
    @ObservedObject var record: WindowRecord
    @ObservedObject var windowManager: WindowManager
    @ObservedObject var settings: AppSettings
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("ملاحظة")
                .font(.headline)
            TextEditor(text: Binding(
                get: { record.noteText },
                set: { record.noteText = $0 }
            ))
            .font(.body)
            .scrollContentBackground(.hidden)
            .background(Color.clear)
            .focused($focused)
            .onChange(of: focused) { _, isFocused in
                windowManager.isTextEditing = isFocused
            }
            .onChange(of: record.noteText) { _, _ in
                windowManager.persistSoon()
            }
            .accessibilityLabel(Text("محرر الملاحظات"))
            HStack {
                Spacer()
                Text("\(record.noteText.count) حرف")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .glassBackground(settings: settings, cornerRadius: 12)
    }
}

private struct LauncherContent: View {
    @ObservedObject var record: WindowRecord
    @ObservedObject var windowManager: WindowManager
    @ObservedObject var cursor: HandCursorController
    var sceneSize: CGSize
    @State private var urlText: String = ""
    @State private var parseMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("افتح شيئاً")
                .font(.headline)
            TextField("رابط يوتيوب، معرف، أو بحث…", text: $urlText)
                .textFieldStyle(.roundedBorder)
                .autocapitalization(.none)
                .disableAutocorrection(true)
                .onSubmit { loadFromText() }
                .accessibilityLabel(Text("إدخال رابط أو بحث"))
                .onChange(of: urlText) { _, newValue in
                    windowManager.isTextEditing = !newValue.isEmpty
                }

            Button { loadFromText() } label: {
                Label("تشغيل / فتح", systemImage: "play.circle.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .virtualTarget(id: "launcher-load-\(record.id)", priority: 5) { loadFromText() }

            if let parseMessage {
                Text(parseMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                tile("المتصفح", icon: "globe") {
                    windowManager.openWindow(kind: .browser, in: sceneSize,
                                             browserURL: "https://www.youtube.com")
                }
                tile("ملاحظة جديدة", icon: "note.text") {
                    windowManager.openWindow(kind: .notes, in: sceneSize)
                }
                tile("رتب أمامي", icon: "square.stack.3d.up") {
                    windowManager.arrangeArc(in: sceneSize)
                }
                tile("إعادة تعيين التخطيط", icon: "arrow.counterclockwise") {
                    windowManager.resetLayout(in: sceneSize)
                }
            }
            Spacer(minLength: 0)
            Text("المصادر: لمس · ذراع تحكم · يد · رأس")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private func tile(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.title3)
                Text(title).font(.caption.bold()).lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 56)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel(Text(title))
        .virtualTarget(id: "launcher-\(title)-\(record.id)", priority: 5, action: action)
    }

    private func loadFromText() {
        let text = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        switch YouTubeURLParser.parse(text) {
        case .video(let id, _):
            windowManager.openWindow(kind: .youtube, in: sceneSize, videoID: id)
            record.videoID = id
            parseMessage = nil
        case .playlist(let listID):
            windowManager.openWindow(kind: .browser, in: sceneSize,
                                     browserURL: "https://www.youtube.com/playlist?list=\(listID)")
            parseMessage = "قائمة تشغيل — فُتحت في المتصفح"
        case .channelSearch(let query):
            let url = YouTubeURLParser.searchURL(query: query)?.absoluteString
            windowManager.openWindow(kind: .browser, in: sceneSize, browserURL: url)
            parseMessage = "بحث يوتيوب في المتصفح"
        case .invalid:
            parseMessage = "الرابط غير صالح — الصق رابط يوتيوب أو اكتب بحثاً"
        }
    }
}
