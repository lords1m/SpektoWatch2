import SwiftUI

struct SpectrogramWidget: View {
    private let audioEngine: AudioEngine
    var settings: [String: String]
    var gestureMode: ChartGestureMode = .passive
    var onOpenFullScreen: () -> Void = {}
    var onUpdateSettings: ([String: String]) -> Void = { _ in }
    @AppStorage("design.colormap") private var designColormap: String = Colormap.viridis.rawValue

    init(
        audioEngine: AudioEngine,
        settings: [String: String],
        gestureMode: ChartGestureMode = .passive,
        onOpenFullScreen: @escaping () -> Void = {},
        onUpdateSettings: @escaping ([String: String]) -> Void = { _ in }
    ) {
        self.audioEngine = audioEngine
        self.settings = settings
        self.gestureMode = gestureMode
        self.onOpenFullScreen = onOpenFullScreen
        self.onUpdateSettings = onUpdateSettings
    }

    private var useWidgetOverrides: Bool { WidgetSettings.usesWidgetOverrides(settings) }
    private var isHomeViewportModified: Bool {
        let start = homeFreqStart ?? (Float(settings["spectrogramFreqStart"] ?? "0") ?? 0)
        let height = homeFreqHeight ?? (Float(settings["spectrogramFreqHeight"] ?? "1") ?? 1)
        return start > 0.001 || height < 0.999
    }
    var colormapType: Int {
        let fallback = String(WidgetSettings.defaultSpectrogramColormap)
        if useWidgetOverrides {
            return Int(settings["colormap"] ?? fallback) ?? WidgetSettings.defaultSpectrogramColormap
        }
        return DesignColormap.metalRawValue(from: designColormap)
    }
    var timeSpan: SpectrogramTimeSpan {
        let fallback = WidgetSettings.defaultTimeSpanSeconds
        guard useWidgetOverrides else {
            return SpectrogramTimeSpan(rawValue: fallback) ?? .seconds5
        }
        let raw = Int(settings["timeSpan"] ?? String(fallback)) ?? fallback
        return SpectrogramTimeSpan(rawValue: raw) ?? SpectrogramTimeSpan(rawValue: fallback) ?? .seconds5
    }
    var scrollSpeed: ScrollSpeed { audioEngine.scrollSpeed }
    var freqWeighting: String {
        if useWidgetOverrides {
            return settings["freqWeighting"] ?? audioEngine.frequencyWeighting.rawValue
        }
        return audioEngine.frequencyWeighting.rawValue
    }
    var sensitivity: Float {
        guard useWidgetOverrides else {
            return WidgetSettings.defaultSpectrogramSensitivity
        }
        return Float(settings["sensitivity"] ?? String(Int(WidgetSettings.defaultSpectrogramSensitivity))) ?? WidgetSettings.defaultSpectrogramSensitivity
    }

    /// Per-widget frequency smoothing on top of the always-on baseline in
    /// `HighEndSpectrogramAdapter.applyFrequencySmoothingIfNeeded`. When the
    /// override toggle is off the widget reads the app-global value so the
    /// existing global slider keeps working as before.
    var frequencySmoothing: Float {
        guard useWidgetOverrides else {
            return audioEngine.spectrogramFrequencySmoothing
        }
        let raw = settings["frequencySmoothing"] ?? "0.0"
        return Float(raw) ?? 0.0
    }

    var noiseFloor: Float { WidgetSettings.spectrogramNoiseFloorDB(settings) }

    @State private var showFullscreen = false
    @State private var homeFreqStart: Float?
    @State private var homeFreqHeight: Float?
    @State private var homeGestureBase: (start: Float, height: Float)?
    /// Shared so the fullscreen cover primes from (and continues) the same live
    /// scroll history instead of starting blank.
    @State private var columnHistory = SpectrogramColumnHistory()

    var body: some View {
        let engineStatus = audioEngine.engineStatus
        ZStack(alignment: .topTrailing) {
            HighEndSpectrogramAdapterWithAxes(
                audioEngine: audioEngine,
                colormapType: colormapType,
                timeSpan: timeSpan,
                scrollSpeed: scrollSpeed,
                isPaused: engineStatus != .running,
                freqWeighting: freqWeighting,
                sensitivity: sensitivity,
                frequencySmoothing: frequencySmoothing,
                noiseFloor: noiseFloor,
                columnHistory: columnHistory,
                viewportFreqStart: homeFreqStart ?? (Float(settings["spectrogramFreqStart"] ?? "0") ?? 0),
                viewportFreqHeight: homeFreqHeight ?? (Float(settings["spectrogramFreqHeight"] ?? "1") ?? 1)
            )
            .overlay {
                ChartGestureOverlay(
                    mode: gestureMode,
                    onTap: {
                        if gestureMode == .homeScreen { showFullscreen = true }
                        else { onOpenFullScreen() }
                    },
                    onDoubleTap: resetHomeViewport,
                    onTouch: handleHomeGesture
                )
                .accessibilityHidden(true)
            }

            MediaExpandButton(label: "Spektrogramm vergrößern") { showFullscreen = true }
                .padding(2)
        }
        .overlay(alignment: .bottomTrailing) {
            if isHomeViewportModified {
                Button("Zurücksetzen", action: resetHomeViewport)
                    .font(.caption2.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .padding(6)
            }
        }
        .innerCanvas(cornerRadius: 0)
        .fullScreenCover(isPresented: $showFullscreen) {
            SpectrogramFullscreenView(
                audioEngine: audioEngine,
                colormapType: colormapType,
                timeSpan: timeSpan,
                scrollSpeed: scrollSpeed,
                freqWeighting: freqWeighting,
                sensitivity: sensitivity,
                frequencySmoothing: frequencySmoothing,
                noiseFloor: noiseFloor,
                engineStatus: engineStatus,
                columnHistory: columnHistory,
                gestureMode: .fullScreen
            )
        }
        .accessibilityAction(named: Text("Zurücksetzen"), resetHomeViewport)
        .accessibilityAction(named: Text("Frequenzbereich vergrößern")) { adjustHomeFrequency(by: 0.8) }
        .accessibilityAction(named: Text("Frequenzbereich verkleinern")) { adjustHomeFrequency(by: 1.25) }
    }

    private func handleHomeGesture(_ value: ChartTouchValue) {
        guard gestureMode == .homeScreen, value.touchCount == 2 else { return }
        guard value.phase == .began || value.phase == .changed else {
            if value.phase == .ended {
                var updated = settings
                updated["spectrogramFreqStart"] = String(homeFreqStart ?? 0)
                updated["spectrogramFreqHeight"] = String(homeFreqHeight ?? 1)
                updated[WidgetSettings.useWidgetOverridesKey] = "1"
                onUpdateSettings(updated)
            }
            homeGestureBase = nil
            return
        }
        let currentStart = Float(settings["spectrogramFreqStart"] ?? "0") ?? 0
        let currentHeight = Float(settings["spectrogramFreqHeight"] ?? "1") ?? 1
        if value.phase == .began { homeGestureBase = (currentStart, currentHeight) }
        let base = homeGestureBase ?? (currentStart, currentHeight)
        guard value.kind == .verticalPinch || value.kind == .pinch else { return }
        let height = min(1, max(0.02, base.height / Float(max(value.scaleY, 0.02))))
        let start = min(1 - height, max(0, base.start + (base.height - height) * 0.5))
        homeFreqStart = start
        homeFreqHeight = height
    }

    private func resetHomeViewport() {
        homeFreqStart = 0
        homeFreqHeight = 1
        homeGestureBase = nil
        var updated = settings
        updated["spectrogramFreqStart"] = "0"
        updated["spectrogramFreqHeight"] = "1"
        updated[WidgetSettings.useWidgetOverridesKey] = "1"
        onUpdateSettings(updated)
    }

    private func adjustHomeFrequency(by factor: Float) {
        let currentStart = Float(settings["spectrogramFreqStart"] ?? "0") ?? 0
        let currentHeight = homeFreqHeight ?? (Float(settings["spectrogramFreqHeight"] ?? "1") ?? 1)
        let height = min(1, max(0.02, currentHeight * factor))
        let start = min(1 - height, max(0, currentStart + (currentHeight - height) * 0.5))
        homeFreqStart = start
        homeFreqHeight = height
        var updated = settings
        updated["spectrogramFreqStart"] = String(start)
        updated["spectrogramFreqHeight"] = String(height)
        updated[WidgetSettings.useWidgetOverridesKey] = "1"
        onUpdateSettings(updated)
    }
}

private struct SpectrogramFullscreenView: View {
    @Environment(\.dismiss) private var dismiss
    let audioEngine: AudioEngine
    let colormapType: Int
    let timeSpan: SpectrogramTimeSpan
    let scrollSpeed: ScrollSpeed
    let freqWeighting: String
    let sensitivity: Float
    let frequencySmoothing: Float
    let noiseFloor: Float
    let engineStatus: EngineStatus
    let columnHistory: SpectrogramColumnHistory
    var gestureMode: ChartGestureMode = .fullScreen

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            InteractiveLiveSpectrogramView(
                audioEngine: audioEngine,
                colormapType: colormapType,
                timeSpan: timeSpan,
                scrollSpeed: scrollSpeed,
                freqWeighting: freqWeighting,
                sensitivity: sensitivity,
                frequencySmoothing: frequencySmoothing,
                noiseFloor: noiseFloor,
                engineStatus: engineStatus,
                columnHistory: columnHistory,
                gestureMode: gestureMode
            )
            .padding(.horizontal, 8)
            .padding(.vertical, 44)

            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(.white.opacity(0.9))
            }
            .padding(12)
        }
        .overlay(alignment: .bottom) {
            ChartGestureHint(text: "Vertikal zoomen • Ziehen zum Navigieren • Doppeltippen zum Zurücksetzen")
        }
    }
}
