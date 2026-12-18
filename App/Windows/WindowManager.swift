import Foundation
import SwiftUI
import SpatialCore

public enum WindowKind: String, Codable, CaseIterable, Identifiable {
    case youtube, browser, notes, launcher
    public var id: String { rawValue }
    public var arabicTitle: String {
        switch self {
        case .youtube: return "يوتيوب"
        case .browser: return "المتصفح"
        case .notes: return "الملاحظات"
        case .launcher: return "المشغّل"
        }
    }
    public var systemImage: String {
        switch self {
        case .youtube: return "play.rectangle.fill"
        case .browser: return "globe"
        case .notes: return "note.text"
        case .launcher: return "square.grid.2x2.fill"
        }
    }
}

struct CodableFrame: Codable {
    var x: Double, y: Double, w: Double, h: Double
    var rect: CGRect { CGRect(x: x, y: y, width: w, height: h) }
    init(_ r: CGRect) { x = r.origin.x; y = r.origin.y; w = r.size.width; h = r.size.height }
    init(x: Double, y: Double, w: Double, h: Double) { self.x = x; self.y = y; self.w = w; self.h = h }
}

struct CodablePlacement: Codable {
    var dx: Double, dy: Double, angle: Double, scale: Double, z: Double
}

struct PersistedWindow: Codable {
    var id: UUID
    var kindRaw: String
    var title: String
    var frame: CodableFrame
    var zIndex: Double
    var videoID: String?
    var browserURL: String?
    var noteText: String?
    var placement: CodablePlacement?
}

/// Observable record for one spatial window. Frame is in scene points
/// (origin top-left of the full-screen scene).
@MainActor
public final class WindowRecord: ObservableObject, Identifiable {
    public let id: UUID
    @Published public var kind: WindowKind
    @Published public var title: String
    @Published public var frame: CGRect
    @Published public var zIndex: Double
    @Published public var videoID: String?
    @Published public var browserURL: String?
    @Published public var noteText: String = ""
    @Published public var arcPlacement: ArcPlacement?

    public init(id: UUID = UUID(), kind: WindowKind, title: String, frame: CGRect, zIndex: Double) {
        self.id = id
        self.kind = kind
        self.title = title
        self.frame = frame
        self.zIndex = zIndex
    }

    var persisted: PersistedWindow {
        PersistedWindow(
            id: id, kindRaw: kind.rawValue, title: title,
            frame: CodableFrame(frame), zIndex: zIndex,
            videoID: videoID, browserURL: browserURL, noteText: noteText,
            placement: arcPlacement.map {
                CodablePlacement(dx: $0.offset.x, dy: $0.offset.y, angle: $0.angleDegrees, scale: $0.scale, z: $0.zIndex)
            }
        )
    }
}

/// Owns all windows: creation (single YouTube window enforced), focus,
/// drag/resize math, arc arrangement, persistence, pointer isolation.
@MainActor
public final class WindowManager: ObservableObject {
    @Published public private(set) var windows: [WindowRecord] = []
    @Published public var focusedID: UUID?
    /// True while any window is dragged/resized by any source, or a window
    /// content drag-scroll is active. Web views are interaction-disabled
    /// and shielded for exactly this interval (spec pointer isolation).
    @Published public var isPointerIsolated = false
    @Published public var isTextEditing = false
    @Published public var youtubeNativeMode = false

    private let defaults: UserDefaults
    private let storageKey = "windows.v1"
    private var nextZ: Double = 10

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        loadPersisted()
    }

    // MARK: - Persistence

    private func loadPersisted() {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([PersistedWindow].self, from: data) else { return }
        windows = decoded.compactMap { p in
            guard let kind = WindowKind(rawValue: p.kindRaw) else { return nil }
            let r = WindowRecord(id: p.id, kind: kind, title: p.title, frame: p.frame.rect, zIndex: p.zIndex)
            r.videoID = p.videoID
            r.browserURL = p.browserURL
            r.noteText = p.noteText ?? ""
            if let pl = p.placement {
                r.arcPlacement = ArcPlacement(
                    offset: Vec2(x: pl.dx, y: pl.dy), angleDegrees: pl.angle,
                    scale: pl.scale, stepsFromFocus: 0, zIndex: pl.z
                )
            }
            return r
        }
        nextZ = (windows.map(\.zIndex).max() ?? 10) + 1
        focusedID = windows.max(by: { $0.zIndex < $1.zIndex })?.id
    }

    func persist() {
        let encoded = windows.map(\.persisted)
        if let data = try? JSONEncoder().encode(encoded) {
            defaults.set(data, forKey: storageKey)
        }
    }

    func persistSoon() { persist() } // synchronous & local; cheap at this scale

    // MARK: - Creation

    /// Creates (or focuses) a window. YouTube is a singleton: a second
    /// request focuses the existing player and loads the new video into it,
    /// so there is never more than one autoplaying player (spec section 5).
    @discardableResult
    func openWindow(kind: WindowKind, in sceneSize: CGSize, videoID: String? = nil, browserURL: String? = nil, noteText: String? = nil) -> WindowRecord {
        if kind == .youtube, let existing = windows.first(where: { $0.kind == .youtube }) {
            if let videoID { existing.videoID = videoID }
            focus(existing.id)
            persistSoon()
            return existing
        }
        let size = defaultSize(for: kind, scene: sceneSize)
        let origin = defaultOrigin(for: kind, scene: sceneSize, size: size)
        let record = WindowRecord(kind: kind, title: kind.arabicTitle,
                                  frame: CGRect(origin: origin, size: size), zIndex: nextZ)
        nextZ += 1
        record.videoID = videoID
        record.browserURL = browserURL
        record.noteText = noteText ?? ""
        windows.append(record)
        focusedID = record.id
        persistSoon()
        return record
    }

    func ensureDefaultLayout(in sceneSize: CGSize) {
        guard windows.isEmpty else { return }
        _ = openWindow(kind: .launcher, in: sceneSize)
        _ = openWindow(kind: .youtube, in: sceneSize, videoID: "aqz-KE-bpKQ")
        // ^ Big Buck Bunny sample ID so the player works offline-title-wise on first run.
        if let launcher = windows.first(where: { $0.kind == .launcher }) {
            launcher.frame.origin = CGPoint(x: sceneSize.width * 0.06, y: sceneSize.height * 0.16)
        }
        if let yt = windows.first(where: { $0.kind == .youtube }) {
            yt.frame.origin = CGPoint(x: sceneSize.width * 0.38, y: sceneSize.height * 0.12)
        }
        persistSoon()
    }

    private func defaultSize(for kind: WindowKind, scene: CGSize) -> CGSize {
        switch kind {
        case .youtube:
            let w = min(scene.width * 0.52, 640)
            return CGSize(width: w, height: 44 + w * 9.0 / 16.0 + 64) // drag bar + 16:9 + control bar
        case .browser:
            return CGSize(width: min(scene.width * 0.55, 680), height: min(scene.height * 0.68, 520))
        case .notes, .launcher:
            return CGSize(width: min(scene.width * 0.34, 420), height: min(scene.height * 0.6, 480))
        }
    }

    private func defaultOrigin(for kind: WindowKind, scene: CGSize, size: CGSize) -> CGPoint {
        let cascade = CGFloat(windows.count % 5) * 28
        let x = max(12, (scene.width - size.width) / 2 + cascade)
        let y = max(12, (scene.height - size.height) / 2 + cascade)
        return CGPoint(x: x, y: y)
    }

    // MARK: - Focus / close

    func focus(_ id: UUID) {
        guard let record = windows.first(where: { $0.id == id }) else { return }
        focusedID = id
        record.zIndex = nextZ
        nextZ += 1
        persistSoon()
    }

    func close(_ id: UUID) {
        windows.removeAll { $0.id == id }
        if focusedID == id {
            focusedID = windows.max(by: { $0.zIndex < $1.zIndex })?.id
        }
        if windows.first(where: { $0.kind == .youtube }) == nil {
            youtubeNativeMode = false
        }
        persistSoon()
    }

    func resetLayout(in sceneSize: CGSize) {
        windows.removeAll()
        youtubeNativeMode = false
        persistSoon()
        ensureDefaultLayout(in: sceneSize)
    }

    // MARK: - Hit testing (scene coordinates)

    /// Topmost window whose *displayed* frame contains the point.
    /// Displayed frame accounts for arc offset/scale around the window centre.
    func displayedFrame(of record: WindowRecord) -> CGRect {
        var frame = record.frame
        guard let pl = record.arcPlacement else { return frame }
        frame.origin.x += pl.offset.x
        frame.origin.y += pl.offset.y
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let scaledW = frame.width * pl.scale
        let scaledH = frame.height * pl.scale
        return CGRect(x: center.x - scaledW / 2, y: center.y - scaledH / 2, width: scaledW, height: scaledH)
    }

    func window(at point: CGPoint) -> WindowRecord? {
        windows
            .sorted { $0.zIndex > $1.zIndex }
            .first { displayedFrame(of: $0).contains(point) }
    }

    func isArcActive(_ record: WindowRecord) -> Bool { record.arcPlacement != nil }

    // MARK: - Drag / resize

    func moveWindow(_ id: UUID, to origin: CGPoint, sceneSize: CGSize) {
        guard let r = windows.first(where: { $0.id == id }) else { return }
        r.arcPlacement = nil
        let maxX = max(0, sceneSize.width - 80)
        let maxY = max(0, sceneSize.height - 60)
        r.frame.origin = CGPoint(
            x: min(max(origin.x, -r.frame.width * 0.4), maxX),
            y: min(max(origin.y, 0), maxY)
        )
    }

    enum Corner { case topLeft, topRight, bottomLeft, bottomRight }

    /// Returns the corner handle under a point, if any (44pt targets).
    func resizeCorner(of record: WindowRecord, at point: CGPoint) -> Corner? {
        let f = displayedFrame(of: record)
        let hit: CGFloat = 44
        if point.x <= f.minX + hit && point.y <= f.minY + hit { return .topLeft }
        if point.x >= f.maxX - hit && point.y <= f.minY + hit { return .topRight }
        if point.x <= f.minX + hit && point.y >= f.maxY - hit { return .bottomLeft }
        if point.x >= f.maxX - hit && point.y >= f.maxY - hit { return .bottomRight }
        return nil
    }

    func isOnDragBar(of record: WindowRecord, at point: CGPoint) -> Bool {
        let f = displayedFrame(of: record)
        return point.y >= f.minY && point.y <= f.minY + 44 && point.x >= f.minX && point.x <= f.maxX
    }

    func resizeWindow(_ id: UUID, corner: Corner, to point: CGPoint, sceneSize: CGSize) {
        guard let r = windows.first(where: { $0.id == id }) else { return }
        let placement = r.arcPlacement
        let display = displayedFrame(of: r)
        r.arcPlacement = nil
        // Map the scene point back to unscaled frame coordinates.
        var p = point
        if let pl = placement, pl.scale != 0 {
            let center = CGPoint(x: display.midX, y: display.midY)
            p = CGPoint(x: center.x + (point.x - center.x) / pl.scale,
                        y: center.y + (point.y - center.y) / pl.scale)
        }
        let minW: CGFloat = 280, minH: CGFloat = 180
        var frame = r.frame
        switch corner {
        case .bottomRight:
            frame.size.width = max(minW, p.x - frame.minX)
            frame.size.height = max(minH, p.y - frame.minY)
        case .bottomLeft:
            let right = frame.maxX
            frame.origin.x = min(p.x, right - minW)
            frame.size.width = right - frame.origin.x
            frame.size.height = max(minH, p.y - frame.minY)
        case .topRight:
            let bottom = frame.maxY
            frame.size.width = max(minW, p.x - frame.minX)
            frame.origin.y = min(p.y, bottom - minH)
            frame.size.height = bottom - frame.origin.y
        case .topLeft:
            let right = frame.maxX, bottom = frame.maxY
            frame.origin.x = min(p.x, right - minW)
            frame.origin.y = min(p.y, bottom - minH)
            frame.size.width = right - frame.origin.x
            frame.size.height = bottom - frame.origin.y
        }
        // Camera scenes can exceed the screen; clamp to scene + margin.
        frame.size.width = min(frame.size.width, sceneSize.width)
        frame.size.height = min(frame.size.height, sceneSize.height)
        if r.kind == .youtube {
            // Locked 16:9 video area: drag bar (44) + controls (64) fixed.
            let videoH = frame.width * 9.0 / 16.0
            frame.size.height = 44 + videoH + 64
        }
        r.frame = frame
    }

    func scaleWindow(_ id: UUID, by factor: CGFloat) {
        guard let r = windows.first(where: { $0.id == id }) else { return }
        let center = CGPoint(x: r.frame.midX, y: r.frame.midY)
        let newW = min(max(r.frame.width * factor, 280), 1400)
        var newH = r.frame.height * factor
        if r.kind == .youtube {
            newH = 44 + newW * 9.0 / 16.0 + 64
        } else {
            newH = min(max(newH, 180), 1200)
        }
        r.frame = CGRect(x: center.x - newW / 2, y: center.y - newH / 2, width: newW, height: newH)
    }

    // MARK: - Arc arrangement ("رتب أمامي")

    func arrangeArc(in sceneSize: CGSize) {
        guard !windows.isEmpty else { return }
        let order = windows.sorted { $0.zIndex < $1.zIndex }
        let focusIdx = focusedID.flatMap { id in order.firstIndex(where: { $0.id == id }) } ?? order.count / 2
        let placements = ArcLayout.placements(
            count: order.count, focusedIndex: focusIdx,
            radius: ArcLayout.radius(forViewportWidth: Double(sceneSize.width))
        )
        for (record, placement) in zip(order, placements) {
            record.arcPlacement = placement
            // Bring the arrangement to a coherent stacking order.
            record.zIndex = 10 + placement.zIndex
        }
        nextZ = 10 + Double(order.count) + 1
        persistSoon()
    }

    func clearArc() {
        for w in windows { w.arcPlacement = nil }
        persistSoon()
    }
}
