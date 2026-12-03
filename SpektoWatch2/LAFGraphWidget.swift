import SwiftUI

struct LevelHistoryWidget: View {
    private let audioEngine: AudioEngine
    private var live: LiveAcousticState { audioEngine.live }
    @ScaledMetric(relativeTo: .caption) private var loudnessFontSize: CGFloat = 11
    var settings: [String: String]
    var gestureMode: ChartGestureMode = .passive
    var onOpenFullScreen: () -> Void = {}
    var onUpdateSettings: ([String: String]) -> Void = { _ in }
    @State private var phonValue: Double?
    @State private var soneValue: Double?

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
    private var resolvedFrequencyWeighting: String {
        if useWidgetOverrides {
            return settings["freqWeighting"] ?? audioEngine.frequencyWeighting.rawValue
        }
        return audioEngine.frequencyWeighting.rawValue
    }
    private var resolvedTimeWeighting: String {
        if useWidgetOverrides {
            return settings["timeWeighting"] ?? audioEngine.timeWeighting.rawValue
        }
        return audioEngine.timeWeighting.rawValue
    }
    private var selectedHistoryMetric: String {
        if useWidgetOverrides {
            return settings["historyMetric"] ?? WidgetSettings.defaultLevelHistoryMetric
        }
        return WidgetSettings.defaultLevelHistoryMetric
    }
    private var resolvedMetricKey: String {
        if selectedHistoryMetric == WidgetSettings.defaultLevelHistoryMetric {
            return "L\(resolvedFrequencyWeighting)\(resolvedTimeWeighting.prefix(1))"
        }
        return selectedHistoryMetric
    }
    
    var metricLabel: String {
        resolvedMetricKey
    }

    private var timeSpan: SpectrogramTimeSpan {
        let fallback = WidgetSettings.defaultTimeSpanSeconds
        guard useWidgetOverrides else {
            return SpectrogramTimeSpan(rawValue: min(fallback, 30)) ?? .seconds5
        }
        let raw = Int(settings["timeSpan"] ?? String(fallback)) ?? fallback
        return SpectrogramTimeSpan(rawValue: min(raw, 30)) ?? SpectrogramTimeSpan(rawValue: min(fallback, 30)) ?? .seconds5
    }

    /// Shared rolling buffer so the tile and the fullscreen cover render the
    /// same continuous history rather than each restarting from empty.
    @State private var store = LevelHistoryStore()
    @State private var showFullscreen = false

    var body: some View {
        LevelHistoryView(
            store: store,
            settings: settings,
            gestureMode: gestureMode,
            onOpenFullScreen: {
                if gestureMode == .homeScreen { showFullscreen = true }
                else { onOpenFullScreen() }
            },
            onUpdateSettings: onUpdateSettings
        )
        .innerCanvas(cornerRadius: 0)
        .onAppear { store.configure(timeSpanSeconds: timeSpan.rawValue, scrollSpeed: ScrollSpeed.fast.rawValue) }
        .onChange(of: timeSpan) { _, new in
            store.configure(timeSpanSeconds: new.rawValue, scrollSpeed: ScrollSpeed.fast.rawValue)
        }
        .onChange(of: resolvedMetricKey) { _, _ in store.reset() }
        .overlay(alignment: .topLeading) {
            // Leading inset clears the chart's y-axis gutter (36pt) so the
            // metric badge never collides with the top axis label ("110").
            GlassChip(text: metricLabel, tint: AudioWidgetType.levelHistory.glassTint)
                .padding(.top, 6)
                .padding(.leading, 40)
        }
        .overlay {
            // The loudness box needs room beside the metric chip and the
            // expand button: from three columns up only.
            GeometryReader { geo in
                let roomy = geo.size.width >= 230 && geo.size.height >= 110
                trailingOverlay(showsLoudness: roomy)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .topTrailing)
                    .animation(.widgetReflow, value: roomy)
            }
        }
        .task(id: resolvedMetricKey) {
            await ObservationTrackingLoop.observeThrottled(minimumInterval: 0) {
                live.currentSpectrogramData
            } onUpdate: { data in
                guard let data = data else {
                    phonValue = nil
                    soneValue = nil
                    return
                }
                updateLoudness(from: data)
                let level = data.levels[resolvedMetricKey] ?? data.broadbandLevel
                store.ingest(level: level, sampleRate: data.sampleRate)
            }
        }
        .fullScreenCover(isPresented: $showFullscreen) {
            // Share the SAME store so the level history continues seamlessly —
            // the presenting tile stays mounted and keeps feeding it.
            LevelHistoryFullscreenView(store: store, settings: settings, onUpdateSettings: onUpdateSettings)
        }
    }

    private func trailingOverlay(showsLoudness: Bool) -> some View {
            HStack(alignment: .top, spacing: 6) {
                // Phon/sone are A-weighted perceptual units; showing them alongside
                // an explicit non-A metric (e.g. LCpeak) would be misleading.
                // Suppress at/near silence — phon≈0 / sone≈0 are not meaningful
                // loudness readings and rendered as "0.0 phon / 0.00 sone" they
                // read as a broken value rather than "quiet".
                if showsLoudness,
                   let phon = phonValue, let sone = soneValue,
                   phon >= 1, sone >= 0.05,
                   selectedHistoryMetric == WidgetSettings.defaultLevelHistoryMetric {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(String(format: "%.1f phon", locale: .current, phon))
                        Text(String(format: "%.2f sone", locale: .current, sone))
                    }
                    .font(.system(size: loudnessFontSize, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
                    .padding(.top, 8)
                    .transition(.widgetElement)
                }

                MediaExpandButton(label: "Pegelverlauf vergrößern", onMedia: false) { showFullscreen = true }
            }
            .padding(.trailing, -4)
            .padding(.top, -4)
    }

    private func updateLoudness(from data: SpectrogramData) {
        if let p = data.levels["PHON"], let s = data.levels["SONE"] {
            phonValue = Double(p)
            soneValue = Double(s)
        } else {
            phonValue = nil
            soneValue = nil
        }
    }
}

private struct LevelHistoryFullscreenView: View {
    @Environment(\.dismiss) private var dismiss
    var store: LevelHistoryStore
    let settings: [String: String]
    var onUpdateSettings: ([String: String]) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(.white.opacity(0.9))
            }
            .padding([.top, .horizontal], 12)

            LevelHistoryView(
                store: store,
                settings: settings,
                gestureMode: .fullScreen,
                onUpdateSettings: onUpdateSettings
            )
                .padding([.horizontal, .bottom], 12)
        }
        .background(Color.black.ignoresSafeArea())
        .overlay(alignment: .bottom) {
            ChartGestureHint(text: "Ziehen zum Navigieren • Doppeltippen zum Zurücksetzen")
        }
        // The backdrop is always black, so the chart's primary-derived ink must resolve as dark mode.
        .environment(\.colorScheme, .dark)
    }
}
