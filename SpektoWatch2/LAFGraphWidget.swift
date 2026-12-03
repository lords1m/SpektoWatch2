import AVFoundation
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
    /// Span on the Home Screen; `nil` elsewhere (dashboard, detail views),
    /// where the widget keeps its legacy layout.
    @Environment(\.homeSpan) private var homeSpan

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

    // MARK: Home Screen

    private var isHome: Bool { homeSpan != nil && gestureMode != .fullScreen }
    /// 4+ columns × 2–3 rows: readouts on the leading half, chart trailing.
    private var isWideHome: Bool { isHome && homeSpan?.layoutClass == .wide }
    private var homeLayoutClass: HomeWidgetLayoutClass? { isHome ? homeSpan?.layoutClass : nil }
    private var tint: Color { AudioWidgetType.levelHistory.glassTint }
    private var historyTitle: String {
        String(localized: "Pegelverlauf")
    }
    /// Measured quantity under the title: "LAF", "Leq" …
    private var quantitySubtitle: String {
        LevelQuantity(metricKey: resolvedMetricKey)?.compactSymbol ?? resolvedMetricKey
    }
    /// Hero row above the chart in the single-column-of-content classes
    /// (2–3 columns from two rows up). One-row and one-column tiles have no
    /// room for a title and show the chart alone; the wide class carries
    /// the hero row in its summary column.
    private var showsHeroRow: Bool {
        switch homeLayoutClass {
        case .compact, .tall, .large: return true
        default: return false
        }
    }
    private var heroRowSize: CGFloat {
        switch homeLayoutClass {
        case .large: return 40
        case .tall:  return 34
        default:     return 28
        }
    }
    /// "dB(A)" for "LAF", "Phon"/"Sone" for loudness metrics.
    private var metricUnit: String { LevelFormatter.unit(forMetricKey: resolvedMetricKey) }
    private var frequencyWeighting: FrequencyWeighting {
        FrequencyWeighting(rawValue: resolvedFrequencyWeighting.uppercased()) ?? .a
    }
    /// Leq / Max / Min of the history's weighting (minus the plotted metric).
    private var summaryStatKeys: [String] {
        let weighting = frequencyWeighting
        return [
            LevelQuantity.equivalent(weighting).symbol,
            LevelQuantity.maximum(weighting, .fast).symbol,
            LevelQuantity.minimum(weighting, .fast).symbol,
        ].filter { $0 != resolvedMetricKey }
    }
    private var wideStatKeys: [String] {
        Array(summaryStatKeys.prefix((homeSpan?.rows ?? 2) >= 3 ? 3 : 2))
    }

    private var accessibilityText: String {
        let levels = live.currentSpectrogramData?.levels ?? [:]
        let extra: [(label: String, value: Float?)] = summaryStatKeys.map { key in
            (label: LevelWidgetHome.statLabel(key), value: LevelWidgetHome.level(levels[key]))
        }
        return LevelFormatter.accessibilityLabel(
            title: "\(AudioWidgetType.levelHistory.glassTitle) \(metricLabel)",
            value: LevelWidgetHome.level(levels[resolvedMetricKey]),
            unit: metricUnit,
            extra: extra
        )
    }

    /// Shared rolling buffer so the tile and the fullscreen cover render the
    /// same continuous history rather than each restarting from empty.
    @State private var store = LevelHistoryStore()
    @State private var showFullscreen = false

    var body: some View {
        // The chart keeps its structural identity when the summary column
        // appears (it is a separate, conditional child), so resizing into
        // the wide class does not reset its gesture state.
        HStack(spacing: isWideHome ? 12 : 0) {
            if isWideHome {
                LevelWidgetSummaryColumn(
                    live: live,
                    quantity: quantitySubtitle,
                    heroKey: resolvedMetricKey,
                    unit: metricUnit,
                    statKeys: wideStatKeys,
                    tint: tint,
                    title: historyTitle,
                    heroSize: (homeSpan?.rows ?? 2) >= 3 ? 40 : 34
                )
                .padding(.leading, 8)
                .padding(.vertical, 4)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
                .transition(.widgetElement)
            }
            VStack(spacing: 4) {
                if showsHeroRow {
                    HomeWidgetHeroRow(title: historyTitle, subtitle: quantitySubtitle, tint: tint) {
                        LevelWidgetHeroValue(
                            live: live,
                            heroKey: resolvedMetricKey,
                            unit: metricUnit,
                            size: heroRowSize
                        )
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                    .transition(.widgetElement)
                }
                chart
                    .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(minWidth: 0, maxWidth: .infinity)
        }
        .animation(.widgetReflow, value: isWideHome)
        .animation(.widgetReflow, value: showsHeroRow)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
        .accessibilityAction(named: Text("Pegelverlauf vergrößern")) { showFullscreen = true }
        // Paused / microphone denied: shared placeholder (Home Screen only).
        // Applied outside the accessibility element so the placeholder
        // stays its own element.
        .levelWidgetHomeState(for: audioEngine, tint: tint, title: historyTitle, subtitle: quantitySubtitle)
        .onAppear { store.configure(timeSpanSeconds: timeSpan.rawValue, scrollSpeed: ScrollSpeed.fast.rawValue) }
        .onChange(of: timeSpan) { _, new in
            store.configure(timeSpanSeconds: new.rawValue, scrollSpeed: ScrollSpeed.fast.rawValue)
        }
        .onChange(of: resolvedMetricKey) { _, _ in store.reset() }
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
                // The cover is not a Home Screen tile.
                .environment(\.homeSpan, nil)
        }
    }

    private var chart: some View {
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
        .overlay(alignment: .topLeading) {
            // Leading inset clears the chart's y-axis gutter (36pt) so the
            // metric badge never collides with the top axis label ("110").
            // Off the Home Screen only: Home tiles name the widget and its
            // metric in the hero row / summary column instead.
            if !isHome {
                GlassChip(text: metricLabel, tint: AudioWidgetType.levelHistory.glassTint)
                    .padding(.top, 6)
                    .padding(.leading, 40)
            }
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
                    .font(.widgetAxis(weight: .semibold))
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

// MARK: - Shared Home Screen helpers for the level widgets
//
// Used by LevelHistoryWidget (this file) and by LevelMeterWidget /
// FrequencySpectrumWidget / OctaveBandWidget (AudioWidgets.swift).

enum LevelWidgetHome {
    /// A level from the metrics dictionary, or `nil` for a missing value,
    /// NaN/∞ or the engine's −120 dB "no data" sentinel.
    static func level(_ value: Float?) -> Float? {
        guard let value, value.isFinite, value > -119 else { return nil }
        return value
    }

    /// Short stat label ("Leq", "Max", "Min", "Peak") for any weighting's
    /// metric key (LAeq, LCFmax …), so rows read alike in every widget.
    static func statLabel(_ key: String) -> String {
        let label = WidgetSettings.levelMeterStatLabel(key)
        if label != key { return label }
        switch LevelQuantity(metricKey: key) {
        case .some(.equivalent): return "Leq"
        case .some(.maximum):    return "Max"
        case .some(.minimum):    return "Min"
        case .some(.peak):       return "Peak"
        default:                 return key
        }
    }
}

/// Applies `homeWidgetState(for:tint:)` only on the Home Screen
/// (`\.homeSpan != nil`). The dashboard and full-screen paths keep showing
/// their live content unchanged. `homeSpan` is non-nil for the whole life of
/// a Home tile, so the branch never flips while the view is mounted.
///
/// Home tiles have no header strip and `HomeWidgetPlaceholder` carries no
/// title, so while the state is not `.live` a `title` is drawn as a caption
/// at the top-leading corner (not in the one-cell, one-row and one-column
/// classes, which have no room for it). The state is derived like
/// `HomeWidgetEngineStateModifier` does: engine status plus the record
/// permission, re-read on appear, on status changes and when the scene
/// becomes active.
struct LevelWidgetHomeStateModifier: ViewModifier {
    let audioEngine: AudioEngine
    let tint: Color
    let title: String?
    let subtitle: String?
    @Environment(\.homeSpan) private var homeSpan
    @Environment(\.scenePhase) private var scenePhase
    @State private var permission: AVAudioApplication.recordPermission = AVAudioApplication.shared.recordPermission

    // Explicit init: the private properties would otherwise make the
    // memberwise initializer file-private.
    init(audioEngine: AudioEngine, tint: Color, title: String? = nil, subtitle: String? = nil) {
        self.audioEngine = audioEngine
        self.tint = tint
        self.title = title
        self.subtitle = subtitle
    }

    private var hasRoomForTitle: Bool {
        guard let layoutClass = homeSpan?.layoutClass else { return false }
        switch layoutClass {
        case .compact, .wide, .tall, .large: return true
        case .icon, .strip, .column:         return false
        }
    }

    private var isLive: Bool {
        HomeWidgetLiveState(engineStatus: audioEngine.engineStatus, recordPermission: permission).isLive
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if homeSpan != nil {
            content
                .homeWidgetState(for: audioEngine, tint: tint)
                .overlay(alignment: .topLeading) {
                    if let title, hasRoomForTitle, !isLive {
                        HomeWidgetTitleCaption(title: title, subtitle: subtitle, tint: tint)
                            .padding(.leading, 4)
                            .padding(.top, 2)
                            .allowsHitTesting(false)
                            .transition(.opacity)
                    }
                }
                .onAppear(perform: refreshPermission)
                .onChange(of: audioEngine.engineStatus) { _, _ in refreshPermission() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { refreshPermission() }
                }
        } else {
            content
        }
    }

    private func refreshPermission() {
        let current = AVAudioApplication.shared.recordPermission
        if current != permission { permission = current }
    }
}

/// Keeps the Home Screen tap-to-open reachable for VoiceOver: an "Öffnen"
/// action on the widget's combined element, Home Screen only. `isActive`
/// is false in edit mode (taps edit the tile there).
struct LevelWidgetOpenActionModifier: ViewModifier {
    let isActive: Bool
    let action: () -> Void
    @Environment(\.homeSpan) private var homeSpan

    @ViewBuilder
    func body(content: Content) -> some View {
        if homeSpan != nil {
            content.accessibilityAction(named: Text("Öffnen")) {
                if isActive { action() }
            }
        } else {
            content
        }
    }
}

extension View {
    /// Paused / microphone-denied placeholder on the Home Screen only. With
    /// `title`, the widget's title stays visible above the placeholder
    /// (Home tiles have no header strip).
    func levelWidgetHomeState(
        for audioEngine: AudioEngine,
        tint: Color,
        title: String? = nil,
        subtitle: String? = nil
    ) -> some View {
        modifier(LevelWidgetHomeStateModifier(audioEngine: audioEngine, tint: tint, title: title, subtitle: subtitle))
    }

    /// "Öffnen" accessibility action on the Home Screen only.
    func levelWidgetOpenAction(isActive: Bool, action: @escaping () -> Void) -> some View {
        modifier(LevelWidgetOpenActionModifier(isActive: isActive, action: action))
    }
}

/// Hero number with its unit ("62,4 dB(A)"). Observes `LiveAcousticState`
/// itself so only this view re-renders per frame.
struct LevelWidgetHeroValue: View {
    var live: LiveAcousticState
    /// Metrics key of the value ("LAF", "LAeq" …).
    let heroKey: String
    /// Display unit ("dB(A)").
    let unit: String
    var size: CGFloat = 34

    @Environment(\.designNumerals) private var numerals

    // Explicit init: the private environment property would otherwise make
    // the memberwise initializer file-private.
    init(live: LiveAcousticState, heroKey: String, unit: String, size: CGFloat = 34) {
        self.live = live
        self.heroKey = heroKey
        self.unit = unit
        self.size = size
    }

    var body: some View {
        let levels = live.currentSpectrogramData?.levels ?? [:]
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(LevelFormatter.value(LevelWidgetHome.level(levels[heroKey])))
                .widgetHeroFont(size: size, numerals: numerals)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .contentTransition(.numericText())
            Text(unit)
                .font(.widgetUnit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
        }
    }
}

/// Leading column of a two-column (`.wide`) Home widget: hero row (hero
/// value with unit, title and quantity beside or above it) and stat rows
/// (each with its unit). Observes `LiveAcousticState` itself so only this
/// column re-renders per frame.
struct LevelWidgetSummaryColumn: View {
    var live: LiveAcousticState
    /// Measured quantity, shown under the title ("LAF", "Leq").
    let quantity: String
    /// Metrics key of the hero value ("LAF", "LAeq" …).
    let heroKey: String
    /// Unit of the hero value ("dB(A)").
    let unit: String
    /// Metrics keys of the stat rows ("LAeq", "LAFmax" …).
    let statKeys: [String]
    let tint: Color
    /// Widget title for the hero row. Without it, only the quantity is shown.
    var title: String? = nil
    var heroSize: CGFloat = 40
    /// Optional caption under the stats (e.g. a chart legend).
    var footnote: String? = nil

    @Environment(\.designNumerals) private var numerals

    // Explicit init: the private environment property would otherwise make
    // the memberwise initializer file-private.
    init(
        live: LiveAcousticState,
        quantity: String,
        heroKey: String,
        unit: String,
        statKeys: [String],
        tint: Color,
        title: String? = nil,
        heroSize: CGFloat = 40,
        footnote: String? = nil
    ) {
        self.live = live
        self.quantity = quantity
        self.heroKey = heroKey
        self.unit = unit
        self.statKeys = statKeys
        self.tint = tint
        self.title = title
        self.heroSize = heroSize
        self.footnote = footnote
    }

    var body: some View {
        let levels = live.currentSpectrogramData?.levels ?? [:]
        VStack(alignment: .leading, spacing: 4) {
            if let title {
                // Title block beside the hero; falls back to one caption
                // line above it when the half-width column is too narrow.
                HomeWidgetHeroRow(title: title, subtitle: quantity, tint: tint) {
                    LevelWidgetHeroValue(live: live, heroKey: heroKey, unit: unit, size: heroSize)
                }
            } else {
                HStack(spacing: 6) {
                    Spacer(minLength: 4)
                    Text(quantity)
                        .font(.widgetCaption(weight: .semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                LevelWidgetHeroValue(live: live, heroKey: heroKey, unit: unit, size: heroSize)
            }
            Spacer(minLength: 0)
            ForEach(statKeys, id: \.self) { key in
                HStack(spacing: 6) {
                    Text(LevelWidgetHome.statLabel(key))
                        .font(.widgetCaption(weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(LevelFormatter.value(LevelWidgetHome.level(levels[key])))
                            .font(.numerals(numerals, size: 15, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                        Text(LevelFormatter.unit(forMetricKey: key))
                            .font(.widgetAxis())
                            .foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    .layoutPriority(1)
                }
            }
            if let footnote {
                Text(footnote)
                    .font(.widgetAxis())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

/// Light sparkline of the engine's rolling broadband history
/// (`LiveAcousticState.levelHistory`, the same buffer the LAF graph and
/// recordings use). No DSP and no buffer of its own: it only draws.
struct LevelHistorySparkline: View {
    var live: LiveAcousticState
    let minDB: Float
    let maxDB: Float
    let tint: Color

    var body: some View {
        // Read in `body` so observation tracks it; the Canvas captures the
        // array by reference (no copy).
        let history = live.levelHistory
        Canvas { context, size in
            guard history.count > 1, size.width > 1, size.height > 1 else { return }
            let span = max(maxDB - minDB, 1)
            // At most one point per pt of width.
            let step = max(1, history.count / max(2, Int(size.width)))
            // Start so that the newest sample is always the last point.
            let start = (history.count - 1) % step
            let pointCount = (history.count - 1 - start) / step + 1
            let dx = size.width / CGFloat(max(pointCount - 1, 1))
            var line = Path()
            var index = start
            var n = 0
            while index < history.count {
                let fraction = CGFloat(max(0, min(1, (history[index] - minDB) / span)))
                let point = CGPoint(x: CGFloat(n) * dx, y: size.height - fraction * size.height)
                if n == 0 { line.move(to: point) } else { line.addLine(to: point) }
                index += step
                n += 1
            }
            var fill = line
            fill.addLine(to: CGPoint(x: size.width, y: size.height))
            fill.addLine(to: CGPoint(x: 0, y: size.height))
            fill.closeSubpath()
            context.fill(fill, with: .color(tint.opacity(0.14)))
            context.stroke(line, with: .color(tint), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}
