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

    /// Span of the Home Screen tile, `nil` anywhere else (dashboard, detail,
    /// full-screen host): then the legacy layout below is used unchanged.
    @Environment(\.homeSpan) private var homeSpan
    @Environment(\.homeWidgetLayoutClass) private var homeLayoutClass

    /// Home Screen variant: only inside a Home tile, never in a full-screen
    /// presentation that happens to inherit the tile's environment.
    private var isOnHomeScreen: Bool { homeSpan != nil && gestureMode != .fullScreen }

    private var viewportFreqStart: Float {
        homeFreqStart ?? (Float(settings["spectrogramFreqStart"] ?? "0") ?? 0)
    }
    private var viewportFreqHeight: Float {
        homeFreqHeight ?? (Float(settings["spectrogramFreqHeight"] ?? "1") ?? 1)
    }

    @State private var showFullscreen = false
    @State private var homeFreqStart: Float?
    @State private var homeFreqHeight: Float?
    @State private var homeGestureBase: (start: Float, height: Float)?
    /// Shared so the fullscreen cover primes from (and continues) the same live
    /// scroll history instead of starting blank.
    @State private var columnHistory = SpectrogramColumnHistory()

    var body: some View {
        if isOnHomeScreen {
            homeBody
        } else {
            legacyBody
        }
    }

    // MARK: Home Screen

    /// Home tile: the same Metal spectrogram (no axis container, so no 10pt
    /// labels), with Home axes on top: frequency ticks along the leading
    /// edge (low at the bottom), time only along the bottom ("jetzt" at the
    /// newest, leading edge; the visible duration at the trailing edge).
    private var homeBody: some View {
        let engineStatus = audioEngine.engineStatus
        let layoutClass = homeLayoutClass ?? .compact
        let showsExpand = layoutClass == .wide || layoutClass == .tall || layoutClass == .large
        // No header strip on Home tiles: the title sits on the image.
        let showsTitle = !layoutClass.isMinimal
        return ZStack(alignment: .topTrailing) {
            ZStack {
                HighEndSpectrogramAdapterView(
                    audioEngine: audioEngine,
                    colormapType: colormapType,
                    timeSpan: timeSpan,
                    scrollSpeed: scrollSpeed,
                    isPaused: engineStatus != .running,
                    freqWeighting: freqWeighting,
                    sensitivity: sensitivity,
                    frequencySmoothing: frequencySmoothing,
                    noiseFloor: noiseFloor,
                    frequencyScale: audioEngine.spectrogramFrequencyScale,
                    minFrequency: Float(audioEngine.spectrogramMinFrequency),
                    maxFrequency: Float(audioEngine.spectrogramMaxFrequency),
                    viewportFreqStart: viewportFreqStart,
                    viewportFreqHeight: viewportFreqHeight,
                    columnHistory: columnHistory
                )
                SpectrogramHomeAxesOverlay(
                    layoutClass: layoutClass,
                    frequencyScale: audioEngine.spectrogramFrequencyScale,
                    minFrequency: audioEngine.spectrogramMinFrequency,
                    maxFrequency: audioEngine.spectrogramMaxFrequency,
                    viewportFreqStart: viewportFreqStart,
                    viewportFreqHeight: viewportFreqHeight,
                    visibleSeconds: Double(timeSpan.rawValue),
                    topBand: showsTitle ? SpectrogramHomeTitleOverlay.bandHeight : 0
                )
                .allowsHitTesting(false)
                if showsTitle {
                    SpectrogramHomeTitleOverlay(
                        live: audioEngine.live,
                        // Keep clear of the expand button (top-trailing).
                        trailingInset: showsExpand ? 40 : 0
                    )
                    .allowsHitTesting(false)
                }
            }
            .accessibilityHidden(true)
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
            // One VoiceOver element for the plot, reading the live Leq. Kept
            // in its own view so the 15 Hz level updates only re-render it,
            // not the Metal representable.
            .overlay {
                SpectrogramHomeAccessibilityElement(
                    live: audioEngine.live,
                    onActivate: { showFullscreen = true },
                    onReset: resetHomeViewport,
                    onZoomIn: { adjustHomeFrequency(by: 0.8) },
                    onZoomOut: { adjustHomeFrequency(by: 1.25) }
                )
                .allowsHitTesting(false)
            }

            if showsExpand {
                MediaExpandButton(label: "Spektrogramm vergrößern") { showFullscreen = true }
                    .padding(2)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if isHomeViewportModified && !layoutClass.isMinimal {
                Button(action: resetHomeViewport) {
                    Text(verbatim: String(localized: "home_widget.spectrogram.reset", defaultValue: "Zurücksetzen"))
                        .font(.widgetCaption(weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                // Above the time-axis band.
                .padding(.trailing, 6)
                .padding(.bottom, layoutClass == .column ? 6 : 24)
            }
        }
        .homeWidgetState(for: audioEngine, tint: AudioWidgetType.spectrogram.glassTint)
        // While the placeholder covers the plot (paused / microphone denied)
        // the title stays visible as a caption.
        .overlay(alignment: .topLeading) {
            if showsTitle && !HomeWidgetLiveState.current(for: audioEngine).isLive {
                HomeWidgetTitleCaption(
                    title: String(localized: "home_widget.spectrogram.accessibility_title", defaultValue: "Spektrogramm"),
                    tint: AudioWidgetType.spectrogram.glassTint
                )
                .padding(.leading, 8)
                .padding(.top, 6)
                .allowsHitTesting(false)
            }
        }
        // The tile is a black media panel in both appearances: keep the
        // placeholder and controls legible on it.
        .environment(\.colorScheme, .dark)
        .innerCanvas(cornerRadius: 0)
        .fullScreenCover(isPresented: $showFullscreen) {
            fullscreenView(engineStatus: engineStatus)
        }
    }

    private func fullscreenView(engineStatus: EngineStatus) -> some View {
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

    // MARK: Legacy (dashboard / non-Home)

    private var legacyBody: some View {
        let engineStatus = audioEngine.engineStatus
        return ZStack(alignment: .topTrailing) {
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
                gestureMode: gestureMode,
                columnHistory: columnHistory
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

// MARK: - Home Screen axes

/// Axis labels for the Home Screen spectrogram tile, drawn over the Metal
/// plot: frequency ticks vertically along the leading edge (low frequencies
/// at the bottom, positioned with `SpectrogramAxisMath.yPosition` over the
/// visible frequency window) and the time axis only along the bottom. The
/// plot scrolls with the newest column at the leading edge, so "jetzt" sits
/// bottom-leading and the visible duration bottom-trailing. Labels are
/// ≥ 11pt (`widgetAxis`), white with a soft shadow so they read on any
/// colormap.
private struct SpectrogramHomeAxesOverlay: View {
    let layoutClass: HomeWidgetLayoutClass
    let frequencyScale: SpectrogramFrequencyScale
    let minFrequency: Double
    let maxFrequency: Double
    let viewportFreqStart: Float
    let viewportFreqHeight: Float
    let visibleSeconds: Double
    /// Height kept free at the top for the title / Leq band (0 = none).
    var topBand: CGFloat = 0

    /// Height kept free at the bottom for the time-axis labels.
    private let timeBand: CGFloat = 20
    /// Minimum vertical distance between two frequency labels.
    private let minLabelGap: CGFloat = 20
    private let edgeInset: CGFloat = 6

    private var showsFrequencyAxis: Bool { !layoutClass.isMinimal }
    private var showsTimeAxis: Bool { !layoutClass.isMinimal && layoutClass != .column }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack(alignment: .topLeading) {
                if showsFrequencyAxis {
                    ForEach(frequencyTicks(height: size.height), id: \.self) { freq in
                        axisLabel(Self.frequencyLabel(freq))
                            .frame(width: max(0, size.width - edgeInset), alignment: .leading)
                            .position(
                                x: edgeInset + max(0, size.width - edgeInset) / 2,
                                y: yPosition(for: freq, height: size.height)
                            )
                    }
                }
                if showsTimeAxis {
                    timeAxis
                        .frame(width: size.width, height: size.height, alignment: .bottom)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
    }

    // MARK: Time axis

    private var timeAxis: some View {
        HStack(spacing: 0) {
            axisLabel(String(localized: "home_widget.spectrogram.time_now", defaultValue: "jetzt"))
            Spacer(minLength: 4)
            if layoutClass.isWide, visibleSeconds > 1 {
                axisLabel(Self.secondsAgoLabel(visibleSeconds / 2))
                Spacer(minLength: 4)
            }
            axisLabel(Self.secondsAgoLabel(visibleSeconds))
        }
        .padding(.horizontal, edgeInset)
        .padding(.bottom, 3)
    }

    private func axisLabel(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.widgetAxis(weight: .semibold))
            .foregroundStyle(Color.white)
            .shadow(color: .black.opacity(0.75), radius: 2, x: 0, y: 0)
            .lineLimit(1)
            .fixedSize()
    }

    // MARK: Frequency mapping

    /// Same bounds the axis container uses for the Metal plot.
    private var fullRange: (low: Double, high: Double) {
        let low = max(1, min(minFrequency, maxFrequency))
        let high = max(low + 1, maxFrequency)
        return (low, high)
    }

    /// Frequency window currently shown (after the vertical pinch zoom).
    private var visibleRange: (low: Double, high: Double) {
        let (low, high) = fullRange
        let start = Double(max(0, min(1, viewportFreqStart)))
        let end = Double(max(0, min(1, viewportFreqStart + max(viewportFreqHeight, 0.0001))))
        switch frequencyScale {
        case .logarithmic:
            let ratio = high / low
            return (low * pow(ratio, start), low * pow(ratio, end))
        case .linear:
            let span = high - low
            return (low + span * start, low + span * end)
        }
    }

    private func yPosition(for freq: Double, height: CGFloat) -> CGFloat {
        let (low, high) = visibleRange
        return SpectrogramAxisMath.yPosition(
            for: freq,
            height: height,
            scale: frequencyScale,
            minFrequency: low,
            maxFrequency: high
        )
    }

    /// Ticks that fit: decades (100, 1k, 10k) first, then the regular axis
    /// ladder where there is room, never closer than `minLabelGap`, clear
    /// of the top edge and of the time-axis band.
    private func frequencyTicks(height: CGFloat) -> [Double] {
        let (low, high) = visibleRange
        guard high > low, height > 0 else { return [] }
        let ladder = SpectrogramAxisMath.axisTickFrequencies(
            scale: frequencyScale,
            minFrequency: low,
            maxFrequency: high
        )
        // Range endpoints are inserted by the ladder; they sit on the edges.
        let inner = ladder.filter { $0 > low * 1.0001 && $0 < high * 0.9999 }
        let decades = frequencyScale == .logarithmic
            ? [100.0, 1_000, 10_000].filter { $0 > low && $0 < high }
            : []
        let candidates = decades + inner.filter { !decades.contains($0) }
        let bottomLimit = height - (showsTimeAxis ? timeBand : 0) - 8
        var keptY: [CGFloat] = []
        var kept: [Double] = []
        for freq in candidates {
            let y = yPosition(for: freq, height: height)
            guard y >= max(8, topBand + 8), y <= bottomLimit else { continue }
            guard keptY.allSatisfy({ abs($0 - y) >= minLabelGap }) else { continue }
            kept.append(freq)
            keptY.append(y)
        }
        return kept.sorted()
    }

    // MARK: Formatting

    /// "100", "1k", "10k", "2,5k" (locale decimal separator), "31,5".
    static func frequencyLabel(_ freq: Double, locale: Locale = .autoupdatingCurrent) -> String {
        if freq >= 1000 {
            let k = freq / 1000
            let digits = k.rounded() == k ? 0 : 1
            return k.formatted(.number.precision(.fractionLength(digits)).grouping(.never).locale(locale)) + "k"
        }
        let digits = freq.rounded() == freq ? 0 : 1
        return freq.formatted(.number.precision(.fractionLength(digits)).grouping(.never).locale(locale))
    }

    /// "−5 s", "−2,5 s" (Unicode minus, no-break space).
    static func secondsAgoLabel(_ seconds: Double, locale: Locale = .autoupdatingCurrent) -> String {
        let digits = seconds.rounded() == seconds ? 0 : 1
        let number = seconds.formatted(.number.precision(.fractionLength(digits)).grouping(.never).locale(locale))
        return "\u{2212}\(number)\u{00A0}s"
    }
}

// MARK: - Home Screen title

/// Title (top-leading) and the Leq reading (top-trailing) drawn on the Home
/// spectrogram, white with a soft shadow so they read on any colormap. The
/// Leq is dropped when it does not fit beside the title (narrow tiles). Hidden
/// from VoiceOver: `SpectrogramHomeAccessibilityElement` already reads both.
/// Observes the live level on its own, so the 15 Hz update only re-renders
/// this overlay, not the Metal representable.
private struct SpectrogramHomeTitleOverlay: View {
    let live: LiveAcousticState
    /// Extra trailing space (expand button).
    var trailingInset: CGFloat = 0

    /// Vertical space the band occupies (the frequency axis starts below it).
    static let bandHeight: CGFloat = 26

    private var leq: Float? {
        guard let data = live.currentSpectrogramData, data.broadbandLevel > -119,
              let value = data.levels["LAeq"], value.isFinite, value > -119.5 else { return nil }
        return value
    }

    private var title: String {
        String(localized: "home_widget.spectrogram.accessibility_title", defaultValue: "Spektrogramm")
    }

    private var leqText: String {
        "Leq" + LevelFormatter.valueUnitSeparator
            + LevelFormatter.value(leq, unit: LevelFormatter.unit(for: .a))
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                titleText
                Spacer(minLength: 4)
                leqLabel
            }
            // Narrowest tiles: title only, allowed to shrink toward 11 pt.
            HStack(spacing: 0) {
                Text(verbatim: title)
                    .font(.widgetTitle)
                    .foregroundStyle(Color.white)
                    .shadow(color: .black.opacity(0.75), radius: 2, x: 0, y: 0)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 0)
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 8 + trailingInset)
        .padding(.top, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    private var titleText: some View {
        Text(verbatim: title)
            .font(.widgetTitle)
            .foregroundStyle(Color.white)
            .shadow(color: .black.opacity(0.75), radius: 2, x: 0, y: 0)
            .lineLimit(1)
            .fixedSize()
    }

    private var leqLabel: some View {
        Text(verbatim: leqText)
            .font(.widgetCaption(weight: .semibold))
            .foregroundStyle(Color.white)
            .shadow(color: .black.opacity(0.75), radius: 2, x: 0, y: 0)
            .lineLimit(1)
            .fixedSize()
    }
}

// MARK: - Home Screen VoiceOver element

/// Invisible VoiceOver element over the Home spectrogram: "Spektrogramm,
/// Leq 60,1 Dezibel A". Observes the live level on its own, so the 15 Hz
/// update doesn't invalidate the widget (and its Metal view).
private struct SpectrogramHomeAccessibilityElement: View {
    let live: LiveAcousticState
    let onActivate: () -> Void
    let onReset: () -> Void
    let onZoomIn: () -> Void
    let onZoomOut: () -> Void

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: label))
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(Text(verbatim: String(
                localized: "home_widget.spectrogram.accessibility_hint",
                defaultValue: "Öffnet das Spektrogramm im Vollbild."
            )))
            .accessibilityAction(.default, onActivate)
            .accessibilityAction(named: Text("Zurücksetzen"), onReset)
            .accessibilityAction(named: Text("Frequenzbereich vergrößern"), onZoomIn)
            .accessibilityAction(named: Text("Frequenzbereich verkleinern"), onZoomOut)
    }

    private var leq: Float? {
        guard let data = live.currentSpectrogramData, data.broadbandLevel > -119,
              let value = data.levels["LAeq"], value.isFinite, value > -119.5 else { return nil }
        return value
    }

    private var label: String {
        let title = String(localized: "home_widget.spectrogram.accessibility_title", defaultValue: "Spektrogramm")
        let reading = LevelFormatter.accessibilityLabel(title: "", value: leq, unit: LevelFormatter.unit(for: .a))
        return "\(title), Leq \(reading)"
    }
}
