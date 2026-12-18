import Foundation
import SwiftUI

public enum GlassPreset: String, CaseIterable, Identifiable {
    case ultraGlass = "ultra"
    case batterySaver = "battery"
    public var id: String { rawValue }
    public var arabicName: String {
        switch self {
        case .ultraGlass: return "زجاج فائق"
        case .batterySaver: return "توفير البطارية"
        }
    }
}

/// All user-tunable state. Persisted in UserDefaults (UserDefaults storage
/// is app-sandboxed and never leaves the device).
@MainActor
public final class AppSettings: ObservableObject {
    private let defaults: UserDefaults
    private enum Keys {
        static let preset = "preset"
        static let language = "language"
        static let showCursor = "showCursor"
        static let showSkeleton = "showSkeleton"
        static let dwellEnabled = "dwellEnabled"
        static let dwellInterval = "dwellInterval"
        static let sensitivity = "sensitivity"
        static let minCutoff = "minCutoff"
        static let beta = "beta"
        static let dCutoff = "dCutoff"
        static let pinchEnter = "pinchEnter"
        static let pinchExit = "pinchExit"
        static let sbsEnabled = "sbsEnabled"
        static let sbsBrightness = "sbsBrightness"
        static let sbsDistance = "sbsDistance"
        static let sbsParallax = "sbsParallax"
        static let handEnabled = "handEnabled"
        static let headEnabled = "headEnabled"
        static let gamepadEnabled = "gamepadEnabled"
        static let cameraEnabled = "cameraEnabled"
        static let showDock = "showDock"
        static let showDiagnostics = "showDiagnostics"
    }

    @Published var preset: GlassPreset {
        didSet { defaults.set(preset.rawValue, forKey: Keys.preset) }
    }
    @Published var language: String { // "ar" (default, RTL) or "en"
        didSet { defaults.set(language, forKey: Keys.language) }
    }
    @Published var showCursor: Bool { didSet { defaults.set(showCursor, forKey: Keys.showCursor) } }
    @Published var showSkeleton: Bool { didSet { defaults.set(showSkeleton, forKey: Keys.showSkeleton) } }
    @Published var dwellEnabled: Bool { didSet { defaults.set(dwellEnabled, forKey: Keys.dwellEnabled) } }
    @Published var dwellInterval: Double { didSet { defaults.set(dwellInterval, forKey: Keys.dwellInterval) } }
    @Published var sensitivity: Double { didSet { defaults.set(sensitivity, forKey: Keys.sensitivity) } }
    @Published var minCutoff: Double { didSet { defaults.set(minCutoff, forKey: Keys.minCutoff) } }
    @Published var beta: Double { didSet { defaults.set(beta, forKey: Keys.beta) } }
    @Published var dCutoff: Double { didSet { defaults.set(dCutoff, forKey: Keys.dCutoff) } }
    @Published var pinchEnter: Double { didSet { defaults.set(pinchEnter, forKey: Keys.pinchEnter) } }
    @Published var pinchExit: Double { didSet { defaults.set(pinchExit, forKey: Keys.pinchExit) } }
    @Published var sbsEnabled: Bool { didSet { defaults.set(sbsEnabled, forKey: Keys.sbsEnabled) } }
    @Published var sbsBrightness: Double { didSet { defaults.set(sbsBrightness, forKey: Keys.sbsBrightness) } }
    @Published var sbsDistance: Double { didSet { defaults.set(sbsDistance, forKey: Keys.sbsDistance) } }
    @Published var sbsParallax: Double { didSet { defaults.set(sbsParallax, forKey: Keys.sbsParallax) } }
    @Published var handEnabled: Bool { didSet { defaults.set(handEnabled, forKey: Keys.handEnabled) } }
    @Published var headEnabled: Bool { didSet { defaults.set(headEnabled, forKey: Keys.headEnabled) } }
    @Published var gamepadEnabled: Bool { didSet { defaults.set(gamepadEnabled, forKey: Keys.gamepadEnabled) } }
    @Published var cameraEnabled: Bool { didSet { defaults.set(cameraEnabled, forKey: Keys.cameraEnabled) } }
    @Published var showDock: Bool { didSet { defaults.set(showDock, forKey: Keys.showDock) } }
    @Published var showDiagnostics: Bool { didSet { defaults.set(showDiagnostics, forKey: Keys.showDiagnostics) } }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        preset = GlassPreset(rawValue: defaults.string(forKey: Keys.preset) ?? "") ?? .ultraGlass
        language = defaults.string(forKey: Keys.language) ?? "ar"
        showCursor = defaults.bool(forKey: Keys.showCursor, fallback: true)
        showSkeleton = defaults.bool(forKey: Keys.showSkeleton, fallback: false)
        dwellEnabled = defaults.bool(forKey: Keys.dwellEnabled, fallback: true)
        dwellInterval = defaults.double(forKey: Keys.dwellInterval, fallback: 1.2)
        sensitivity = defaults.double(forKey: Keys.sensitivity, fallback: 1.0)
        minCutoff = defaults.double(forKey: Keys.minCutoff, fallback: 1.2)
        beta = defaults.double(forKey: Keys.beta, fallback: 0.015)
        dCutoff = defaults.double(forKey: Keys.dCutoff, fallback: 1.0)
        pinchEnter = defaults.double(forKey: Keys.pinchEnter, fallback: 0.30)
        pinchExit = defaults.double(forKey: Keys.pinchExit, fallback: 0.45)
        sbsEnabled = defaults.bool(forKey: Keys.sbsEnabled, fallback: false)
        sbsBrightness = defaults.double(forKey: Keys.sbsBrightness, fallback: 0.0)
        sbsDistance = defaults.double(forKey: Keys.sbsDistance, fallback: 0.5)
        sbsParallax = defaults.double(forKey: Keys.sbsParallax, fallback: 0.5)
        handEnabled = defaults.bool(forKey: Keys.handEnabled, fallback: true)
        headEnabled = defaults.bool(forKey: Keys.headEnabled, fallback: true)
        gamepadEnabled = defaults.bool(forKey: Keys.gamepadEnabled, fallback: true)
        cameraEnabled = defaults.bool(forKey: Keys.cameraEnabled, fallback: true)
        showDock = defaults.bool(forKey: Keys.showDock, fallback: true)
        showDiagnostics = defaults.bool(forKey: Keys.showDiagnostics, fallback: false)
        // Pinch thresholds were stored under sensitivity-adjusted values at
        // calibration time; keep the stored enter/exit as the source of truth.
    }

    var isArabic: Bool { language == "ar" }
    var locale: Locale { Locale(identifier: isArabic ? "ar" : "en") }
    var layoutDirection: LayoutDirection { isArabic ? .rightToLeft : .leftToRight }

    /// Effective thresholds after the sensitivity multiplier (0.7...1.3).
    var effectivePinchEnter: Double { min(0.8, max(0.08, pinchEnter * sensitivity)) }
    var effectivePinchExit: Double {
        min(0.9, max(effectivePinchEnter + 0.05, pinchExit * sensitivity))
    }

    func applyBatterySaverForLowPowerOrThermal() {
        if preset != .batterySaver { preset = .batterySaver }
    }
}

private extension UserDefaults {
    func bool(forKey key: String, fallback: Bool) -> Bool {
        object(forKey: key) == nil ? fallback : bool(forKey: key)
    }
    func double(forKey key: String, fallback: Double) -> Double {
        object(forKey: key) == nil ? fallback : double(forKey: key)
    }
}

/// Glass material helper: Liquid Glass on iOS 26+, ultra-thin material on
/// iOS 17-25, and a solid material in Battery Saver preset.
struct GlassBackground: ViewModifier {
    var settings: AppSettings
    var cornerRadius: CGFloat = 18
    func body(content: Content) -> some View {
        if settings.preset == .batterySaver {
            content
                .background(Color(uiColor: .secondarySystemBackground).opacity(0.96))
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            content
                .background(.ultraThinMaterial)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }
}

extension View {
    func glassBackground(settings: AppSettings, cornerRadius: CGFloat = 18) -> some View {
        modifier(GlassBackground(settings: settings, cornerRadius: cornerRadius))
    }
}
