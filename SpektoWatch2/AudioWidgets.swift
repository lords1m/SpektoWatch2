import SwiftUI

// MARK: - Spectrum Band Mode
enum SpectrumBandMode: String, CaseIterable {
    case continuous = "Linie"
    case bark = "Bark"
    case octave = "Oktav"
    case thirdOctave = "Terz"

    init(settingValue: String) {
        switch settingValue.lowercased() {
        case "continuous", "line", "linie": self = .continuous
        case "bark": self = .bark
        case "octave", "oktav": self = .octave
        case "terz", "thirdoctave", "third_octave": self = .thirdOctave
        default: self = .thirdOctave
        }
    }
}

// MARK: - Frequency Spectrum Widget
struct FrequencySpectrumWidget: View {
    var audioEngine: AudioEngine
    private let live: LiveAcousticState
    var settings: [String: String]

    init(audioEngine: AudioEngine, settings: [String: String] = [:]) {
        self.audioEngine = audioEngine
        self.live = audioEngine.live
        self.settings = settings
    }

    private var useWidgetOverrides: Bool { WidgetSettings.usesWidgetOverrides(settings) }
    private var weighting: String {
        if useWidgetOverrides {
            return settings["freqWeighting"] ?? audioEngine.frequencyWeighting.rawValue
        }
        return audioEngine.frequencyWeighting.rawValue
    }
    private var bandMode: SpectrumBandMode {
        // Band mode has no app-global equivalent (unlike frequency weighting),
        // so the per-widget setting is always the source of truth.
        SpectrumBandMode(settingValue: settings["frequencyBands"] ?? WidgetSettings.defaultSpectrumBandMode)
    }
    private var frequencies: [Float] { live.currentSpectrogramData?.frequencies ?? [] }
    private var weightedSpectrum: [Float] {
        live.currentSpectrogramData?.magnitudes(for: weighting) ?? []
    }
    private var weightedThirdOctaveBands: [Float] {
        switch weighting.uppercased() {
        case "A": return live.currentOctaveBandsA
        case "C": return live.currentOctaveBandsC
        default: return live.currentOctaveBandsZ
        }
    }
    private var bandLeqForWeighting: [Float] {
        switch weighting.uppercased() {
        case "A": return live.bandLeqA
        case "C": return live.bandLeqC
        default: return live.bandLeqZ
        }
    }
    private var bandLeqOctaveForWeighting: [Float] {
        switch weighting.uppercased() {
        case "A": return live.bandLeqOctaveA
        case "C": return live.bandLeqOctaveC
        default: return live.bandLeqOctaveZ
        }
    }
    private var barkBandsForWeighting: [Float] {
        switch weighting.uppercased() {
        case "A": return live.currentBarkBandsA
        case "C": return live.currentBarkBandsC
        default: return live.currentBarkBandsZ
        }
    }

    var body: some View {
        SpectrumBandChartView(
            mode: bandMode,
            frequencies: frequencies,
            spectrum: weightedSpectrum,
            precomputedThirdOctave: weightedThirdOctaveBands,
            precomputedBark: barkBandsForWeighting,
            leqThirds: bandLeqForWeighting,
            precomputedOctaveLeq: bandLeqOctaveForWeighting,
            weightingLabel: weighting,
            showGrid: WidgetSettings.chartShowGrid(settings),
            showLeqOverlay: WidgetSettings.spectrumShowLeq(settings),
            yMinDB: Double(WidgetSettings.chartYMinDB(settings)),
            yMaxDB: Double(WidgetSettings.chartYMaxDB(settings))
        )
        .innerCanvas(cornerRadius: 0)
        .overlay(alignment: .topTrailing) {
            // Legend for the two series — without it the orange Leq markers
            // read as unexplained ticks over the live-spectrum bars. Only
            // from three columns up: in a small widget it would cover the bars.
            GeometryReader { geo in
                let fits = geo.size.width >= 220 && geo.size.height >= 120
                ZStack(alignment: .topTrailing) {
                    if fits { legend.transition(.widgetElement) }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topTrailing)
                .animation(.widgetReflow, value: fits)
            }
            .allowsHitTesting(false)
        }
        .onAppear {
            #if DEBUG
            print("[FrequencySpectrumWidget] View appeared (\(weighting), \(bandMode.rawValue), override=\(useWidgetOverrides))")
            #endif
        }
    }

    @ViewBuilder
    private var legend: some View {
            if WidgetSettings.spectrumShowLeq(settings), bandMode != .continuous {
                HStack(spacing: 10) {
                    HStack(spacing: 4) {
                        Capsule()
                            .fill(ScientificChartPalette.series)
                            .frame(width: 10, height: 5)
                        Text("Spektrum")
                    }
                    HStack(spacing: 4) {
                        Capsule()
                            .fill(ScientificChartPalette.secondarySeries)
                            .frame(width: 10, height: 2)
                        Text("Leq")
                    }
                }
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.primary.opacity(0.06)))
                .padding(6)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Legende: grün Spektrum, orange Leq")
            }
    }
}

private struct SpectrumBandData {
    let values: [Float]
    let labels: [String]
    let labelStride: Int
}

// MARK: - Spectrum Band Chart
private struct SpectrumBandChartView: View {
    let mode: SpectrumBandMode
    let frequencies: [Float]
    let spectrum: [Float]
    let precomputedThirdOctave: [Float]
    /// Pre-aggregated Bark bands (24 critical bands) from `AudioEngine`.
    /// Empty when the engine has not been asked to compute Bark (zero widgets
    /// in Bark mode). Falls back to inline aggregation when empty.
    let precomputedBark: [Float]
    /// Pre-smoothed per-band Leq values (31 third-octave, dB).
    /// Computed by `AcousticMetricsCalculator`; this view reads them directly.
    let leqThirds: [Float]
    /// Pre-aggregated octave Leq (10 bands) from `AudioEngine` / `LiveAcousticState`.
    let precomputedOctaveLeq: [Float]
    let weightingLabel: String
    var showGrid: Bool = true
    var showLeqOverlay: Bool = true
    var yMinDB: Double = 20
    var yMaxDB: Double = 110

    #if DEBUG
    @State private var diagnosticsCounter: Int = 0
    private let enableWidgetDiagnostics = ProcessInfo.processInfo.environment["SPEKTO_DEBUG_WIDGET_SPECTRUM"] == "1"
    #endif

    var body: some View {
        Canvas { context, size in
            let bandData = computeBandData(mode: mode, frequencies: frequencies, spectrum: spectrum)
            let bands = bandData.values
            let leqValues = computeLeqBandData(mode: mode, leqThirds: leqThirds)
            let width = size.width
            let height = size.height

            if bands.isEmpty || bands.allSatisfy({ $0 <= -100 }) {
                let text = Text("Warte auf Audio …").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                context.draw(text, at: CGPoint(x: size.width/2, y: size.height/2))
                return
            }

            let bottomPadding: CGFloat = 22
            let leftPadding: CGFloat = 34
            let rightPadding: CGFloat = 8
            let topPadding: CGFloat = 8
            let chartRect = CGRect(
                x: leftPadding,
                y: topPadding,
                width: max(1, width - leftPadding - rightPadding),
                height: max(1, height - topPadding - bottomPadding)
            )

            let minDB: Double = min(yMinDB, yMaxDB - 5)
            let maxDB: Double = max(yMaxDB, yMinDB + 5)
            // One labelled tick per ~26pt so small widgets don't stack labels.
                    let majorTicks = ScientificAxis.majorTicks(min: minDB, max: maxDB, targetTicks: max(3, min(9, Int(chartRect.height / 26))))
            let minorTicks = ScientificAxis.minorTicks(major: majorTicks, subdivisions: 2)

            if showGrid {
                for tick in minorTicks where tick >= minDB && tick <= maxDB {
                    let yNorm = ScientificAxis.normalized(tick, min: minDB, max: maxDB)
                    let y = chartRect.maxY - CGFloat(yNorm) * chartRect.height
                    var path = Path()
                    path.move(to: CGPoint(x: chartRect.minX, y: y))
                    path.addLine(to: CGPoint(x: chartRect.maxX, y: y))
                    context.stroke(path, with: .color(ScientificChartPalette.gridMinor), lineWidth: 0.5)
                }
                for tick in majorTicks where tick >= minDB && tick <= maxDB {
                    let yNorm = ScientificAxis.normalized(tick, min: minDB, max: maxDB)
                    let y = chartRect.maxY - CGFloat(yNorm) * chartRect.height
                    var path = Path()
                    path.move(to: CGPoint(x: chartRect.minX, y: y))
                    path.addLine(to: CGPoint(x: chartRect.maxX, y: y))
                    context.stroke(path, with: .color(ScientificChartPalette.gridMajor), lineWidth: 0.7)
                    context.draw(
                        Text("\(Int(tick))").font(.readout(size: 9, weight: .medium)).foregroundStyle(ScientificChartPalette.axis),
                        at: CGPoint(x: chartRect.minX - 14, y: y)
                    )
                }
            } else {
                for tick in majorTicks where tick >= minDB && tick <= maxDB {
                    let yNorm = ScientificAxis.normalized(tick, min: minDB, max: maxDB)
                    let y = chartRect.maxY - CGFloat(yNorm) * chartRect.height
                    context.draw(
                        Text("\(Int(tick))").font(.readout(size: 9, weight: .medium)).foregroundStyle(ScientificChartPalette.axis),
                        at: CGPoint(x: chartRect.minX - 14, y: y)
                    )
                }
            }

            if mode == .continuous {
                var linePath = Path()
                for i in 0..<bands.count {
                    let x = chartRect.minX + chartRect.width * CGFloat(i) / CGFloat(max(bands.count - 1, 1))
                    let normalized = CGFloat(ScientificAxis.normalized(Double(bands[i]), min: minDB, max: maxDB))
                    let y = chartRect.maxY - max(0, min(1, normalized)) * chartRect.height
                    if i == 0 { linePath.move(to: CGPoint(x: x, y: y)) } else { linePath.addLine(to: CGPoint(x: x, y: y)) }
                }
                var fillPath = linePath
                fillPath.addLine(to: CGPoint(x: chartRect.maxX, y: chartRect.maxY))
                fillPath.addLine(to: CGPoint(x: chartRect.minX, y: chartRect.maxY))
                fillPath.closeSubpath()
                context.fill(fillPath, with: .linearGradient(
                    Gradient(colors: [ScientificChartPalette.series.opacity(0.35), ScientificChartPalette.series.opacity(0.02)]),
                    startPoint: CGPoint(x: 0, y: chartRect.minY),
                    endPoint: CGPoint(x: 0, y: chartRect.maxY)
                ))
                context.stroke(linePath, with: .color(ScientificChartPalette.series),
                               style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            } else {
                let barCount = bands.count
                let barWidth = chartRect.width / CGFloat(max(barCount, 1))
                let barGap: CGFloat = (mode == .octave) ? 3 : 1
                for i in 0..<barCount {
                    let val = bands[i]
                    let normalized = CGFloat(ScientificAxis.normalized(Double(val), min: minDB, max: maxDB))
                    let clamped = max(0, min(1, normalized))
                    let barHeight = clamped * chartRect.height
                    let x = chartRect.minX + CGFloat(i) * barWidth
                    let barRect = CGRect(
                        x: x + barGap / 2,
                        y: chartRect.maxY - barHeight,
                        width: max(0, barWidth - barGap),
                        height: barHeight
                    )
                    // Rounded-top bars with a soft vertical fade: reads as a
                    // modern bar chart on glass rather than a block histogram.
                    let radius = min(barRect.width / 2, 3)
                    context.fill(
                        Path(roundedRect: barRect, cornerRadii: RectangleCornerRadii(topLeading: radius, topTrailing: radius)),
                        with: .linearGradient(
                            Gradient(colors: [ScientificChartPalette.series, ScientificChartPalette.series.opacity(0.35)]),
                            startPoint: CGPoint(x: 0, y: chartRect.minY),
                            endPoint: CGPoint(x: 0, y: chartRect.maxY)
                        )
                    )
                    if showLeqOverlay, i < leqValues.count {
                        let leqNorm = CGFloat(ScientificAxis.normalized(Double(leqValues[i]), min: minDB, max: maxDB))
                        let leqClamped = max(0, min(1, leqNorm))
                        let leqY = chartRect.maxY - leqClamped * chartRect.height
                        var leqPath = Path()
                        leqPath.move(to: CGPoint(x: x + barGap / 2, y: leqY))
                        leqPath.addLine(to: CGPoint(x: x + barWidth - barGap / 2, y: leqY))
                        context.stroke(leqPath, with: .color(ScientificChartPalette.secondarySeries), lineWidth: 1.4)
                    }
                }
            }

            // Baseline only: on glass a full L-frame reads as a form field.
            var axisPath = Path()
            axisPath.move(to: CGPoint(x: chartRect.minX, y: chartRect.maxY))
            axisPath.addLine(to: CGPoint(x: chartRect.maxX, y: chartRect.maxY))
            context.stroke(axisPath, with: .color(ScientificChartPalette.gridMajor), lineWidth: 1.0)

            if mode == .continuous {
                context.draw(
                    Text(formatHz(frequencies.first ?? 0)).font(.readout(size: 9, weight: .medium)).foregroundStyle(ScientificChartPalette.axis),
                    at: CGPoint(x: chartRect.minX, y: height - bottomPadding / 2),
                    anchor: .leading
                )
                context.draw(
                    Text(formatHz(frequencies.last ?? 0)).font(.readout(size: 9, weight: .medium)).foregroundStyle(ScientificChartPalette.axis),
                    at: CGPoint(x: chartRect.maxX, y: height - bottomPadding / 2),
                    anchor: .trailing
                )
            } else {
                let barWidth = chartRect.width / CGFloat(max(bands.count, 1))
                // Keep labels ≥ 28pt apart: thin out further in narrow
                // widgets, in multiples of the mode's natural stride.
                let base = max(1, bandData.labelStride)
                let needed = Int((28 / max(barWidth, 0.1)).rounded(.up))
                let labelStride = base * max(1, Int((Double(needed) / Double(base)).rounded(.up)))
                for i in stride(from: 0, to: bandData.labels.count, by: labelStride) {
                    let x = chartRect.minX + CGFloat(i) * barWidth + barWidth / 2
                    context.draw(
                        Text(bandData.labels[i]).font(.readout(size: 9, weight: .medium)).foregroundStyle(ScientificChartPalette.axis),
                        at: CGPoint(x: x, y: height - bottomPadding / 2)
                    )
                }
            }
        }
        .drawingGroup()
        .onAppear {
            #if DEBUG
            let bandData = computeBandData(mode: mode, frequencies: frequencies, spectrum: spectrum)
            logBandDiagnosticsIfNeeded(bandData)
            #endif
        }
        .onChange(of: spectrum) { _, newSpectrum in
            #if DEBUG
            let bandData = computeBandData(mode: mode, frequencies: frequencies, spectrum: newSpectrum)
            logBandDiagnosticsIfNeeded(bandData)
            #endif
        }
    }

    /// Returns the mode-appropriate Leq band values from the pre-smoothed
    /// third-octave Leq array produced by `AcousticMetricsCalculator`.
    ///
    /// - For `.thirdOctave`: returns `leqThirds` directly (31 values).
    /// - For `.octave`: uses `precomputedOctaveLeq` from the engine when available.
    /// - For `.bark`: returns `[]` (no Leq overlay in bark mode).
    private func computeLeqBandData(mode: SpectrumBandMode, leqThirds: [Float]) -> [Float] {
        guard leqThirds.count == SpectrumBandAggregator.thirdOctaveCenters.count else { return [] }
        switch mode {
        case .continuous:
            return []
        case .thirdOctave:
            return leqThirds
        case .octave:
            if precomputedOctaveLeq.count == SpectrumBandAggregator.octaveLabels.count {
                return precomputedOctaveLeq
            }
            return SpectrumBandAggregator.octaveBands(frequencies: [], spectrum: [], fromThirds: leqThirds)
        case .bark:
            return []
        }
    }

    private func computeBandData(mode: SpectrumBandMode, frequencies: [Float], spectrum: [Float]) -> SpectrumBandData {
        // Aggregation math lives in `Managers/SpectrumBandAggregator.swift`
        // (M13 task-6). View is responsible only for picking the mode and
        // bundling labels.
        switch mode {
        case .continuous:
            return SpectrumBandData(values: spectrum, labels: [], labelStride: 1)
        case .thirdOctave:
            let values: [Float]
            if precomputedThirdOctave.count == SpectrumBandAggregator.thirdOctaveCenters.count {
                values = precomputedThirdOctave
            } else {
                values = SpectrumBandAggregator.thirdOctaveBands(frequencies: frequencies, spectrum: spectrum)
            }
            return SpectrumBandData(
                values: values,
                labels: SpectrumBandAggregator.thirdOctaveLabels,
                labelStride: 5
            )

        case .octave:
            let precomputedMatches = precomputedThirdOctave.count == SpectrumBandAggregator.thirdOctaveCenters.count
            let values = SpectrumBandAggregator.octaveBands(
                frequencies: frequencies,
                spectrum: spectrum,
                fromThirds: precomputedMatches ? precomputedThirdOctave : nil
            )
            return SpectrumBandData(
                values: values,
                labels: SpectrumBandAggregator.octaveLabels,
                labelStride: 1
            )

        case .bark:
            // Prefer precomputed Bark bands from the AudioEngine pipeline (zero
            // extra work per Canvas redraw). Fall back to inline aggregation only
            // if the engine hasn't been asked to precompute them (e.g. during the
            // first frame before DashboardViewModel registers the requirement).
            let values = precomputedBark.isEmpty
                ? SpectrumBandAggregator.barkBands(frequencies: frequencies, spectrum: spectrum)
                : precomputedBark
            return SpectrumBandData(
                values: values,
                labels: (1...24).map(String.init),
                labelStride: 3
            )
        }
    }

    private func formatHz(_ hz: Float) -> String {
        if hz >= 1000 { return "\((hz / 1000).formatted(.number.precision(.fractionLength(1))))k" }
        return hz.formatted(.number.precision(.fractionLength(0)))
    }

    private func logBandDiagnosticsIfNeeded(_ bandData: SpectrumBandData) {
        #if DEBUG
        guard enableWidgetDiagnostics else { return }
        diagnosticsCounter += 1
        guard diagnosticsCounter % 60 == 0 else { return }

        let preview = zip(bandData.labels, bandData.values)
            .prefix(10)
            .map { label, value in "\(label)=\(String(format: "%.1f", value))" }
            .joined(separator: ",")
        let freqMin = frequencies.first ?? 0
        let freqMax = frequencies.last ?? 0
        let firstPositive = frequencies.first(where: { $0 > 0 }) ?? 0
        print(
            "[SpectrumWidgetDiag] mode=\(mode.rawValue) weighting=\(weightingLabel.uppercased()) bins=\(frequencies.count) " +
            "freqRange=\(String(format: "%.0f", freqMin))-\(String(format: "%.0f", freqMax))Hz binHz=\(String(format: "%.2f", firstPositive)) " +
            "bands{\(preview)}"
        )
        #endif
    }
}

// MARK: - Level Meter Widget
/// M13 task-4 Phase 2 pilot: observes `LiveAcousticState` directly so re-renders
/// are driven by live data ticks only. `audioEngine` is not retained after init —
/// no re-renders from engine settings / status changes.
struct LevelMeterWidget: View {
    private let live: LiveAcousticState
    private let audioEngine: AudioEngine
    @Environment(\.designNumerals) private var numerals
    var settings: [String: String] = [:]

    init(audioEngine: AudioEngine, settings: [String: String] = [:]) {
        self.live = audioEngine.live
        self.audioEngine = audioEngine
        self.settings = settings
    }

    private var yMinDB: Float { WidgetSettings.chartYMinDB(settings) }
    private var yMaxDB: Float { WidgetSettings.chartYMaxDB(settings) }

    private var weightingLabel: String {
        switch audioEngine.frequencyWeighting {
        case .a: return "dB(A)"
        case .c: return "dB(C)"
        case .z: return "dB(Z)"
        }
    }

    private var orientation: LevelMeterOrientation {
        WidgetSettings.levelMeterOrientation(settings)
    }

    private var showPeak: Bool {
        WidgetSettings.levelMeterShowPeak(settings)
    }

    private var zoneLow: Float { WidgetSettings.levelMeterZoneLow(settings) }
    private var zoneHigh: Float { WidgetSettings.levelMeterZoneHigh(settings) }
    private var statKeys: [String] { WidgetSettings.levelMeterStats(settings) }
    private var levels: [String: Float] { live.currentSpectrogramData?.levels ?? [:] }

    var body: some View {
        let minDB = yMinDB
        let maxDB = max(yMaxDB, yMinDB + 5)
        let level = live.currentLevel
        let peak = live.currentPeakLevel

        GeometryReader { geo in
            // Inner size after the kernel's own padding.
            let inner = CGSize(width: max(0, geo.size.width - 12), height: max(0, geo.size.height - 8))
            let layout = orientation == .vertical
                ? MeterLayout.vertical(inner, statCount: statKeys.count)
                : MeterLayout.horizontal(inner, statCount: statKeys.count)
            Group {
                if orientation == .vertical {
                    verticalMeterBody(layout, level: level, peak: peak, minDB: minDB, maxDB: maxDB)
                } else {
                    horizontalMeterBody(layout, level: level, peak: peak, minDB: minDB, maxDB: maxDB)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            // Arrangement changes (title, scale, stats appearing) spring;
            // continuous size changes in between just follow the card.
            .animation(.widgetReflow, value: layout)
        }
        .innerCanvas(cornerRadius: 0)
    }

    /// Which parts of the meter fit, from the one-row strip up to a whole
    /// page. Every flag is a step, so the reflow animation fires only when
    /// the arrangement really changes.
    struct MeterLayout: Equatable {
        var showsTitle = true
        var showsUnit = true
        var showsScale = true
        /// Stats as label/value rows beside the reading (wide, short cards).
        var sideStats = 0
        /// Stats as tiles under the bar (tall cards).
        var tileStats = 0
        var tilesPerRow = 1
        /// Vertical meter: number stacked above a centred bar (one column).
        var stacked = false
        var numberSize: CGFloat = 34
        var barThickness: CGFloat = 12
        /// Tall card: the reading moves to the vertical centre instead of
        /// leaving an empty band between it and the bar.
        var centersReading = false

        static func horizontal(_ s: CGSize, statCount: Int) -> MeterLayout {
            var l = MeterLayout()
            l.showsTitle = s.height >= 88
            l.showsScale = s.height >= 104
            l.centersReading = s.height >= 300
            l.barThickness = s.height > 420 ? 24 : (s.height > 300 ? 20 : (s.height > 150 ? 14 : 10))
            // Quantised to 2pt so a drag doesn't re-render text every point.
            let raw = min(s.height * (l.showsTitle ? 0.26 : 0.5), s.width * 0.26, l.centersReading ? 96 : 76)
            l.numberSize = (max(22, raw) / 2).rounded() * 2
            l.showsUnit = s.width >= 110
            guard statCount > 0 else { return l }
            if s.height >= 200 {
                l.tilesPerRow = max(1, min(statCount, Int((s.width + 6) / 74)))
                let rows = s.height >= 420 ? 2 : 1
                l.tileStats = min(statCount, l.tilesPerRow * rows)
            } else if s.width >= 250, s.height >= 104 {
                l.sideStats = min(statCount, 3)
            }
            return l
        }

        static func vertical(_ s: CGSize, statCount: Int) -> MeterLayout {
            var l = MeterLayout()
            l.stacked = s.width < 96
            l.barThickness = s.width > 250 ? 20 : 14
            if l.stacked {
                l.showsTitle = false
                l.showsScale = false
                l.showsUnit = s.height >= 120
                l.numberSize = (max(18, min(s.width * 0.42, 28)) / 2).rounded() * 2
                return l
            }
            l.showsTitle = s.height >= 96
            l.showsScale = false
            let textWidth = s.width - l.barThickness - 14
            let raw = min(s.height * 0.2, textWidth * 0.32, 64)
            l.numberSize = (max(22, raw) / 2).rounded() * 2
            let used = (l.showsTitle ? 20 : 0) + l.numberSize * 1.2 + 8
            l.sideStats = max(0, min(statCount, Int((s.height - used) / 20)))
            return l
        }
    }

    /// Current level as the kernel headline (the card header no longer carries
    /// it). "—" below the floor; colored by the (muted) zone it falls in.
    private func levelText(_ level: Float, minDB: Float) -> String {
        level.isFinite && level > minDB ? String(format: "%.1f", locale: .current, level) : "—"
    }

    private func reading(_ level: Float, minDB: Float, layout: MeterLayout) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(levelText(level, minDB: minDB))
                .font(.numerals(numerals, size: layout.numberSize, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .contentTransition(.numericText())
            if layout.showsUnit {
                Text(weightingLabel)
                    .font(.system(size: layout.numberSize > 40 ? 15 : 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
                    .transition(.widgetElement)
            }
        }
    }

    @ViewBuilder
    private func horizontalMeterBody(_ layout: MeterLayout, level: Float, peak: Float, minDB: Float, maxDB: Float) -> some View {
        VStack(alignment: .leading, spacing: layout.showsTitle ? 8 : 6) {
            if layout.centersReading {
                meterTitle
                Spacer(minLength: 0)
            }
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    if layout.showsTitle && !layout.centersReading {
                        meterTitle.transition(.widgetElement)
                    }
                    reading(level, minDB: minDB, layout: layout)
                }
                Spacer(minLength: 0)
                if layout.sideStats > 0 {
                    VStack(alignment: .trailing, spacing: 2) {
                        ForEach(statKeys.prefix(layout.sideStats), id: \.self) { key in
                            statRow(key)
                        }
                    }
                    .frame(maxWidth: 130)
                    .transition(.widgetElement)
                }
            }

            Spacer(minLength: 0)

            if layout.tileStats > 0 {
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: layout.tilesPerRow),
                    spacing: 6
                ) {
                    ForEach(statKeys.prefix(layout.tileStats), id: \.self) { key in
                        statTile(key)
                    }
                }
                .transition(.widgetElement)
            }

            GlassLevelBar(
                value: level, peak: peak, minDB: minDB, maxDB: maxDB,
                zoneLow: zoneLow, zoneHigh: zoneHigh, showPeak: showPeak, axis: .horizontal
            )
            .frame(height: layout.barThickness)

            if layout.showsScale {
                scaleRow(minDB: minDB, maxDB: maxDB, peakDB: showPeak ? peak : nil)
                    .transition(.widgetElement)
            }
        }
    }

    @ViewBuilder
    private func verticalMeterBody(_ layout: MeterLayout, level: Float, peak: Float, minDB: Float, maxDB: Float) -> some View {
        if layout.stacked {
            // One column wide: reading on top, the bar fills the rest.
            VStack(spacing: 6) {
                Text(levelText(level, minDB: minDB))
                    .font(.numerals(numerals, size: layout.numberSize, weight: .bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .contentTransition(.numericText())
                if layout.showsUnit {
                    Text(weightingLabel)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .transition(.widgetElement)
                }
                GlassLevelBar(
                    value: level, peak: peak, minDB: minDB, maxDB: maxDB,
                    zoneLow: zoneLow, zoneHigh: zoneHigh, showPeak: showPeak, axis: .vertical
                )
                .frame(width: layout.barThickness)
                .frame(maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity)
        } else {
            HStack(spacing: 14) {
                GlassLevelBar(
                    value: level, peak: peak, minDB: minDB, maxDB: maxDB,
                    zoneLow: zoneLow, zoneHigh: zoneHigh, showPeak: showPeak, axis: .vertical
                )
                .frame(width: layout.barThickness)

                VStack(alignment: .leading, spacing: 4) {
                    if layout.showsTitle {
                        meterTitle.transition(.widgetElement)
                    }
                    reading(level, minDB: minDB, layout: layout)
                    Spacer(minLength: 2)
                    // Compact label-left / value-right rows: as many as the
                    // card's height allows.
                    ForEach(statKeys.prefix(layout.sideStats), id: \.self) { key in
                        statRow(key)
                            .transition(.widgetElement)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func statRow(_ key: String) -> some View {
        HStack(spacing: 6) {
            Text(WidgetSettings.levelMeterStatLabel(key))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 2)
            Text(statValue(key))
                .font(.numerals(numerals, size: 15, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(statColor(key))
                .lineLimit(1)
        }
    }

    /// Designation of the meter: the widget no longer shows a header when
    /// idle, so the kernel carries its own tinted title.
    private var meterTitle: some View {
        Label("Pegel", systemImage: AudioWidgetType.levelMeter.sfSymbol)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(AudioWidgetType.levelMeter.glassTint)
            .labelStyle(.titleAndIcon)
            .lineLimit(1)
    }

    private func statTile(_ key: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(WidgetSettings.levelMeterStatLabel(key))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Text(statValue(key))
                .font(.numerals(numerals, size: 16, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(statColor(key))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06)))
    }

    /// Max/Peak share the amber peak-hold accent so the readouts tie back to
    /// the orange peak segment; the rest stay neutral.
    private func statColor(_ key: String) -> Color {
        (key == "LAFmax" || key == "LCpeak") ? ScientificChartPalette.secondarySeries : .primary
    }

    private func statValue(_ key: String) -> String {
        guard let v = levels[key], v.isFinite, v > -119 else { return "—" }
        return String(format: "%.1f", locale: .current, v)
    }

    private func scaleRow(minDB: Float, maxDB: Float, peakDB: Float?) -> some View {
        HStack(spacing: 0) {
            Text("\(Int(minDB))")
            Spacer()
            Text("\(Int((minDB + maxDB) / 2))")
            Spacer()
            Text("\(Int(maxDB))")
            if let peakDB, peakDB > minDB {
                Spacer(minLength: 8)
                Text(String(format: "Spitze %.0f", peakDB))
                    .fontWeight(.semibold)
                    .foregroundStyle(ScientificChartPalette.secondarySeries)
            }
        }
        .font(.system(size: 10, weight: .medium).monospacedDigit())
        .foregroundStyle(.tertiary)
    }
}

// MARK: - Octave Band Analyzer Widget
struct OctaveBandWidget: View {
    var audioEngine: AudioEngine

    private var weightedOctaveBands: [Float] {
        switch audioEngine.frequencyWeighting {
        case .a: return audioEngine.live.currentOctaveBandsA
        case .c: return audioEngine.live.currentOctaveBandsC
        case .z: return audioEngine.live.currentOctaveBandsZ
        }
    }
    private var bandLeqForWeighting: [Float] {
        switch audioEngine.frequencyWeighting {
        case .a: return audioEngine.live.bandLeqA
        case .c: return audioEngine.live.bandLeqC
        case .z: return audioEngine.live.bandLeqZ
        }
    }

    var body: some View {
        let weighting = audioEngine.frequencyWeighting.rawValue
        let frequencies = audioEngine.live.currentSpectrogramData?.frequencies ?? []
        let spectrum = audioEngine.live.currentSpectrogramData?.magnitudes(for: weighting) ?? []
        SpectrumBandChartView(
            mode: .thirdOctave,
            frequencies: frequencies,
            spectrum: spectrum,
            precomputedThirdOctave: weightedOctaveBands,
            precomputedBark: [],  // OctaveBandWidget always uses .thirdOctave
            leqThirds: bandLeqForWeighting,
            precomputedOctaveLeq: [],
            weightingLabel: weighting
        )
        .onAppear {
            #if DEBUG
            print("[OctaveBandWidget] View appeared")
            #endif
        }
    }
}

// MARK: - Phase Meter Widget
struct PhaseMeterWidget: View {
    private let live: LiveAcousticState

    init(audioEngine: AudioEngine) {
        self.live = audioEngine.live
    }

    var body: some View {
        GeometryReader { geo in
            let layout = PhaseLayout(geo.size)
            Group {
                if live.isStereoActive {
                    stereoContent(layout)
                } else {
                    monoPlaceholder(layout)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .animation(.widgetReflow, value: layout)
        }
        .innerCanvas(cornerRadius: 0)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Phasenmesser")
        .accessibilityValue(
            live.isStereoActive
                ? String(format: "Korrelation %.2f", live.currentStereoPhase)
                : "Kein Stereo-Signal"
        )
    }

    /// Goniometer beside the bar (wide), under it (tall) or left out (small).
    private struct PhaseLayout: Equatable {
        enum Scope: Equatable { case none, side, below }
        var scope: Scope
        var showsCaption: Bool
        var showsHint: Bool
        var showsIcon: Bool
        var numberSize: CGFloat

        init(_ s: CGSize) {
            scope = s.width >= 230 ? .side : (s.height >= 230 ? .below : .none)
            showsCaption = s.height >= 90
            showsHint = s.height >= 120 && s.width >= 120
            showsIcon = s.height >= 96
            numberSize = s.height >= 200 && s.width >= 230 ? 40 : 30
        }
    }

    // MARK: Stereo view

    @ViewBuilder
    private func stereoContent(_ layout: PhaseLayout) -> some View {
        switch layout.scope {
        case .side:
            HStack(spacing: 16) {
                correlationColumn(layout)
                goniometer
                    .aspectRatio(1, contentMode: .fit)
                    .frame(maxWidth: 220)
                    .transition(.widgetElement)
            }
        case .below:
            VStack(spacing: 12) {
                correlationColumn(layout)
                goniometer
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.widgetElement)
            }
        case .none:
            correlationColumn(layout)
                .frame(maxHeight: .infinity)
        }
    }

    private func correlationColumn(_ layout: PhaseLayout) -> some View {
            VStack(alignment: .leading, spacing: 6) {
                if layout.showsCaption {
                    Text("Korrelation")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .transition(.widgetElement)
                }

                Text(String(format: "%+.2f", locale: .current, live.currentStereoPhase))
                    .font(.system(size: layout.numberSize, weight: .bold).monospacedDigit())
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText())

                GeometryReader { geo in
                    let w = geo.size.width
                    let h = geo.size.height
                    let phase = live.currentStereoPhase

                    // Track: red (–1, out of phase) → green (+1, mono/in phase)
                    Capsule()
                        .fill(LinearGradient(
                            colors: [.red, .yellow, .green],
                            startPoint: .leading,
                            endPoint: .trailing
                        ).opacity(0.35))

                    // Center marker
                    Capsule()
                        .fill(Color.primary.opacity(0.35))
                        .frame(width: 2, height: h)
                        .position(x: w / 2, y: h / 2)

                    // Needle
                    let x = (CGFloat(phase) + 1.0) / 2.0 * w
                    Circle()
                        .fill(.white)
                        .overlay(Circle().fill(indicatorColor(phase: phase)).padding(3))
                        .frame(width: h + 6, height: h + 6)
                        .shadow(color: indicatorColor(phase: phase).opacity(0.5), radius: 4)
                        .position(x: min(max(x, h / 2), w - h / 2), y: h / 2)
                }
                .frame(height: 12)

                HStack {
                    Text("−1")
                    Spacer()
                    Text("0")
                    Spacer()
                    Text("+1")
                }
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
    }

    /// Correlation ellipse (phase-scope approximation).
    private var goniometer: some View {
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let radius = min(size.width, size.height) / 2 - 6

                // Reference circle
                context.stroke(
                    Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                           width: radius * 2, height: radius * 2)),
                    with: .color(.primary.opacity(0.15))
                )

                // 45° reference lines (L and R axes of a real goniometer)
                let d = radius * 0.85
                var lAxis = Path()
                lAxis.move(to: CGPoint(x: center.x - d * 0.707, y: center.y + d * 0.707))
                lAxis.addLine(to: CGPoint(x: center.x + d * 0.707, y: center.y - d * 0.707))
                context.stroke(lAxis, with: .color(.primary.opacity(0.1)), lineWidth: 1)

                var rAxis = Path()
                rAxis.move(to: CGPoint(x: center.x + d * 0.707, y: center.y + d * 0.707))
                rAxis.addLine(to: CGPoint(x: center.x - d * 0.707, y: center.y - d * 0.707))
                context.stroke(rAxis, with: .color(.primary.opacity(0.1)), lineWidth: 1)

                // Phase ellipse:
                // +1 (mono/in-phase)  → tall vertical line
                //  0 (uncorrelated)   → circle
                // –1 (out-of-phase)   → wide horizontal line
                let phase = CGFloat(live.currentStereoPhase)
                let scaleX = sqrt(max(0, (1.0 - phase) / 2.0))
                let scaleY = sqrt(max(0, (1.0 + phase) / 2.0))
                let ew = radius * scaleX
                let eh = radius * scaleY
                if ew > 0.5 || eh > 0.5 {
                    let ellipseRect = CGRect(x: center.x - ew, y: center.y - eh,
                                            width: ew * 2, height: eh * 2)
                    context.stroke(Path(ellipseIn: ellipseRect),
                                   with: .color(indicatorColor(phase: live.currentStereoPhase)),
                                   style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                }
            }
    }

    // MARK: Mono placeholder

    private func monoPlaceholder(_ layout: PhaseLayout) -> some View {
        VStack(spacing: 6) {
            if layout.showsIcon {
                Image(systemName: "mic.slash.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(AudioWidgetType.phaseMeter.glassTint)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(AudioWidgetType.phaseMeter.glassTint.opacity(0.15)))
                    .transition(.widgetElement)
            }
            Text("Kein Stereo-Signal")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if layout.showsHint {
                Text("Stereo-Mikrofon in den Einstellungen aktivieren")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .transition(.widgetElement)
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Helpers

    private func indicatorColor(phase: Float) -> Color {
        switch phase {
        case ..<(-0.1): return .red
        case (-0.1)..<0.3: return .yellow
        default: return .green
        }
    }
}
