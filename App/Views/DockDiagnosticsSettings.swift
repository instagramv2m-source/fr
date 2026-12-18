import SwiftUI
import SpatialCore

// MARK: - Dock

struct DockView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var windowManager: WindowManager
    @ObservedObject var cursor: HandCursorController
    var sceneSize: CGSize

    var body: some View {
        HStack(spacing: 14) {
            dockButton("المشغّل", icon: "square.grid.2x2.fill", id: "dock-launcher") {
                windowManager.openWindow(kind: .launcher, in: sceneSize)
            }
            dockButton("يوتيوب", icon: "play.rectangle.fill", id: "dock-youtube") {
                if let existing = windowManager.windows.first(where: { $0.kind == .youtube }) {
                    windowManager.focus(existing.id)
                } else {
                    windowManager.openWindow(kind: .youtube, in: sceneSize, videoID: "aqz-KE-bpKQ")
                }
            }
            dockButton("المتصفح", icon: "globe", id: "dock-browser") {
                windowManager.openWindow(kind: .browser, in: sceneSize,
                                         browserURL: "https://www.youtube.com")
            }
            dockButton("ملاحظات", icon: "note.text", id: "dock-notes") {
                windowManager.openWindow(kind: .notes, in: sceneSize)
            }
            dockButton("رتب أمامي", icon: "square.stack.3d.up", id: "dock-arc") {
                windowManager.arrangeArc(in: sceneSize)
            }
            dockButton("التشخيص", icon: "activity", id: "dock-diag") {
                settings.showDiagnostics.toggle()
            }
            dockButton("SBS", icon: "eye", id: "dock-sbs") {
                settings.sbsEnabled.toggle()
            }
            dockButton("الإعدادات", icon: "gearshape.fill", id: "dock-settings") {
                settings.showDiagnostics = true
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassBackground(settings: settings, cornerRadius: 24)
        .shadow(color: .black.opacity(0.35), radius: 16, y: 6)
    }

    private func dockButton(_ title: String, icon: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 17))
                Text(title).font(.caption2.bold()).lineLimit(1)
            }
            .frame(width: 54, height: 44)
        }
        .accessibilityLabel(Text(title))
        .virtualTarget(id: id, priority: 8, action: action)
    }
}

// MARK: - Diagnostics drawer

struct DiagnosticsDrawerView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var diagnostics: DiagnosticsMonitor
    @ObservedObject var battery: BatteryMonitor
    @ObservedObject var gamepad: GamepadInput
    @ObservedObject var head: HeadInput
    @ObservedObject var cursor: HandCursorController
    @ObservedObject var windowManager: WindowManager

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("التشخيص").font(.headline)
                    Spacer()
                    Button { settings.showDiagnostics = false } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .accessibilityLabel(Text("إغلاق التشخيص"))
                    .virtualTarget(id: "diag-close", priority: 9) { settings.showDiagnostics = false }
                }

                rows
                SettingsSection(settings: settings, cursor: cursor, diagnostics: diagnostics,
                                gamepad: gamepad, head: head)

                calibrationSection

                if !diagnostics.errors.isEmpty {
                    Text("الأخطاء الأخيرة").font(.subheadline.bold())
                    ForEach(Array(diagnostics.errors.enumerated()), id: \.offset) { _, e in
                        Text(e).font(.caption2.monospaced()).foregroundStyle(.red).lineLimit(2)
                    }
                }
                if !diagnostics.selfCheckResults.isEmpty {
                    Text("فحص الإقلاع").font(.subheadline.bold())
                    ForEach(Array(diagnostics.selfCheckResults.enumerated()), id: \.offset) { _, r in
                        Text(r).font(.caption)
                    }
                }
            }
            .padding(16)
        }
        .frame(width: 340, height: 480)
        .glassBackground(settings: settings, cornerRadius: 20)
        .shadow(color: .black.opacity(0.4), radius: 20, y: 8)
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 4) {
            row("UI FPS", value: String(format: "%.0f", diagnostics.uiFPS))
            row("استدلال FPS", value: String(format: "%.1f", diagnostics.inferenceFPS))
            row("استدلال ms (متوسط / p95)", value: String(format: "%.1f / %.1f", diagnostics.inferenceMsAvg, diagnostics.inferenceMsP95))
            row("هدف الاستدلال", value: "\(diagnostics.inferenceTargetFPS) fps")
            if let ratio = diagnostics.pinchRatio {
                row("نسبة القرص", value: String(format: "%.2f", ratio))
            } else {
                row("نسبة القرص", value: "—")
            }
            row("عتبتا القرص", value: String(format: "دخول %.2f · خروج %.2f", diagnostics.pinchEnter, diagnostics.pinchExit))
            row("المصدر النشط", value: diagnostics.activeSource)
            row("الحرارة", value: diagnostics.thermal)
            row("البطارية", value: batteryText)
            row("وضع توفير الطاقة", value: diagnostics.lowPowerMode ? "مفعّل" : "معطّل")
            row("حجم الكاميرا", value: diagnostics.cameraSize)
            row("حالة الكاميرا", value: diagnostics.cameraStatus)
            row("ذراع التحكم", value: gamepad.isConnected ? (gamepad.controllerName ?? "متصل") : "غير متصل")
            row("تتبع الرأس", value: head.isAvailable ? (head.usingAirPods ? "AirPods ✓" : "CoreMotion ✓") : "غير متاح")
            row("الوضع الأصلي", value: windowManager.youtubeNativeMode ? "مفعّل" : "معطّل")
            row("عزل المؤشر", value: windowManager.isPointerIsolated ? "مفعّل (سحب/تغيير حجم)" : "معطّل")
        }
        .font(.caption)
    }

    private var batteryText: String {
        if diagnostics.batteryLevel < 0 { return "غير متاحة" }
        return String(format: "%.0f%% %@", diagnostics.batteryLevel * 100, diagnostics.batteryState)
    }

    private func row(_ label: String, value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit()
        }
    }

    private var calibrationSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("المعايرة").font(.subheadline.bold())
            Text("افتح يدك بشكل طبيعي ثم اقرص بإبهامك وسبابتك. تُحسب العتبات من النسب المقاسة.")
                .font(.caption).foregroundStyle(.secondary)
            CalibrationView(settings: settings, cursor: cursor)
        }
    }
}

// MARK: - Calibration

struct CalibrationView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var cursor: HandCursorController
    @State private var step = 0 // 0 idle, 1 capturing open, 2 capturing pinch, 3 done
    @State private var openSamples: [Double] = []
    @State private var pinchSamples: [Double] = []
    @State private var message: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let ratio = cursor.lastPinchRatio {
                Text("النسبة الحية: \(String(format: "%.2f", ratio))")
                    .font(.caption.monospacedDigit())
            } else {
                Text("لا توجد يد مكتشفة — وجّه الكاميرا الخلفية إلى يدك")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Button("١ · يد مفتوحة") { beginCapture(step: 1) }
                    .buttonStyle(.bordered)
                    .disabled(step == 1)
                    .virtualTarget(id: "cal-open", priority: 7) { beginCapture(step: 1) }
                Button("٢ · اقرص") { beginCapture(step: 2) }
                    .buttonStyle(.bordered)
                    .disabled(step == 2)
                    .virtualTarget(id: "cal-pinch", priority: 7) { beginCapture(step: 2) }
            }
            .font(.caption)
            if !message.isEmpty {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
        }
        .onChange(of: cursor.lastPinchRatio) { _, ratio in
            guard step == 1 || step == 2, let ratio else { return }
            if step == 1 { openSamples.append(ratio) } else { pinchSamples.append(ratio) }
            if step == 1 && openSamples.count >= 30 {
                step = 2
                message = "تم قياس اليد المفتوحة (\(openSamples.count) عينة). الآن اقرص."
                tick()
            } else if step == 2 && pinchSamples.count >= 30 {
                finishCalibration()
            } else if step == 1 {
                message = "جارٍ القياس… \(openSamples.count)/30 — حافظ على يد مفتوحة طبيعية"
            } else {
                message = "جارٍ القياس… \(pinchSamples.count)/30 — حافظ على قرصة ثابتة"
            }
        }
    }

    private func beginCapture(step newStep: Int) {
        step = newStep
        if newStep == 1 { openSamples = [] } else { pinchSamples = [] }
        message = newStep == 1 ? "ارفع يداً مفتوحة أمام الكاميرا الخلفية…" : "اقرص بين الإبهام والسبابة…"
    }

    private func finishCalibration() {
        let openAvg = mean(openSamples)
        let pinchAvg = mean(pinchSamples)
        guard openAvg > pinchAvg + 0.1 else {
            message = "الفرق صغير جداً (\(String(format: "%.2f", openAvg)) مقابل \(String(format: "%.2f", pinchAvg))). حاول مرة أخرى بيد أوضح."
            step = 0
            return
        }
        let enter = min(0.75, pinchAvg + (openAvg - pinchAvg) * 0.35)
        let exit = min(0.9, enter + (openAvg - enter) * 0.45)
        settings.pinchEnter = enter
        settings.pinchExit = exit
        cursor.applySettings()
        step = 3
        message = "تمت المعايرة: دخول \(String(format: "%.2f", enter)) · خروج \(String(format: "%.2f", exit))"
        tick()
    }

    private func mean(_ xs: [Double]) -> Double {
        xs.reduce(0, +) / Double(max(1, xs.count))
    }

    private func tick() {
        let g = UIImpactFeedbackGenerator(style: .medium)
        g.impactOccurred()
    }
}

// MARK: - Settings section (inside diagnostics drawer)

struct SettingsSection: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var cursor: HandCursorController
    @ObservedObject var diagnostics: DiagnosticsMonitor
    @ObservedObject var gamepad: GamepadInput
    @ObservedObject var head: HeadInput

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("الإعدادات").font(.subheadline.bold())

            Picker("اللغة", selection: $settings.language) {
                Text("العربية (RTL)").tag("ar")
                Text("English").tag("en")
            }
            .pickerStyle(.segmented)
            .accessibilityLabel(Text("لغة الواجهة"))

            Picker("المظهر الزجاجي", selection: $settings.preset) {
                ForEach(GlassPreset.allCases) { preset in
                    Text(preset.arabicName).tag(preset)
                }
            }
            .pickerStyle(.segmented)

            Toggle("تتبع اليد (Vision)", isOn: $settings.handEnabled)
            Toggle("تتبع الرأس (CoreMotion)", isOn: $settings.headEnabled)
                .onChange(of: settings.headEnabled) { _, on in head.setEnabled(on) }
            Toggle("ذراع التحكم", isOn: $settings.gamepadEnabled)
                .onChange(of: settings.gamepadEnabled) { _, on in gamepad.setEnabled(on) }
            Toggle("الكاميرا / التمرير الخلفي", isOn: $settings.cameraEnabled)
            Toggle("المؤشر الافتراضي", isOn: $settings.showCursor)
            Toggle("هيكل اليد (21 نقطة)", isOn: $settings.showSkeleton)
            Toggle("نقر السكون (Dwell)", isOn: $settings.dwellEnabled)

            slider("فاصل نقر السكون (ث)", value: $settings.dwellInterval, range: 0.6...2.5, format: "%.1f")
            slider("حساسية القرص ×", value: $settings.sensitivity, range: 0.7...1.3, format: "%.2f") {
                cursor.applySettings()
            }
            slider("OneEuro minCutoff", value: $settings.minCutoff, range: 0.4...3.0, format: "%.2f") { cursor.applySettings() }
            slider("OneEuro beta", value: $settings.beta, range: 0...0.08, format: "%.3f") { cursor.applySettings() }
            slider("OneEuro dCutoff", value: $settings.dCutoff, range: 0.4...3.0, format: "%.2f") { cursor.applySettings() }

            Text("SBS").font(.subheadline.bold())
            Toggle("وضع SBS (عينان)", isOn: $settings.sbsEnabled)
            slider("سطوع SBS", value: $settings.sbsBrightness, range: -1...1, format: "%.2f")
            slider("مسافة العينين SBS", value: $settings.sbsDistance, range: 0...1, format: "%.2f")
            slider("بارالاكس SBS", value: $settings.sbsParallax, range: 0...1, format: "%.2f")

            Button("إعادة تمركز الرأس") { head.recenter() }
                .buttonStyle(.bordered)
                .virtualTarget(id: "set-recenter", priority: 7) { head.recenter() }
            Button("إعادة تشغيل فحص الإقلاع") {
                Task { await diagnostics.runSelfCheck() }
            }
            .buttonStyle(.bordered)
        }
        .font(.caption)
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>,
                        format: String, onEnd: (() -> Void)? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).foregroundStyle(.secondary)
                Spacer()
                Text(String(format: format, value.wrappedValue)).monospacedDigit()
            }
            Slider(value: value, in: range) { editing in
                if !editing { onEnd?() }
            }
        }
    }
}
