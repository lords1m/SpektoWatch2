import SwiftUI
import Observation

/// Shared rolling level-history buffer. Hoisted out of `LevelHistoryView` so the
/// dashboard tile and its fullscreen cover render the SAME continuous history
/// instead of each owning a private buffer that restarts empty when presented.
@Observable
@MainActor
final class LevelHistoryStore {
    private(set) var levelBuffer: [Float] = []
    private(set) var writeIndex: Int = 0

    @ObservationIgnored private var observedSampleRate: Double = 44100.0
    @ObservationIgnored private var scrollSpeedValue: Int = 1
    @ObservationIgnored private var historyDurationSeconds: Int = 30

    var retainedDurationSeconds: Int { historyDurationSeconds }

    // Wall-clock advance state — see ingest() for the rationale.
    @ObservationIgnored private var lastUpdateTimestamp: TimeInterval = 0
    @ObservationIgnored private var lastBufferedLevel: Float = -120.0

    /// (Re)sizes the buffer for the given axis settings. Called on appear and
    /// whenever the time span / scroll speed changes.
    func configure(timeSpanSeconds: Int, scrollSpeed: Int) {
        let retention = 30
        let changed = retention != historyDurationSeconds
            || scrollSpeed != self.scrollSpeedValue
        historyDurationSeconds = retention
        self.scrollSpeedValue = max(1, scrollSpeed)
        if changed || levelBuffer.isEmpty { rebuild() }
    }

    /// Clears history — e.g. when the displayed metric changes and the old
    /// samples no longer correspond to the new series.
    func reset() { rebuild() }

    private func rebuild() {
        let updateRate = observedSampleRate / Double(max(scrollSpeedValue, 1))
        let columns = Int(Double(historyDurationSeconds) * updateRate)
        let safeColumns = max(10, columns)
        levelBuffer = [Float](repeating: -120.0, count: safeColumns)
        writeIndex = 0
        lastUpdateTimestamp = 0
        lastBufferedLevel = -120.0
    }

    /// Advances the ring buffer in wall-clock time so the time axis stays in
    /// sync with the spectrogram (which uses the same approach in
    /// `HighEndSpectrogramAdapter.updateWithFFTMagnitudes`). Without this, the
    /// buffer advanced one slot per FFT callback regardless of how much real
    /// time elapsed — under load the chart visibly compressed relative to the
    /// spectrogram alongside it.
    func ingest(level: Float, sampleRate: Double) {
        if sampleRate > 0 { observedSampleRate = sampleRate }
        guard !levelBuffer.isEmpty else { rebuild(); return }
        let safeLevel = level.isNaN || level.isInfinite ? -120.0 : level
        let now = Date().timeIntervalSinceReferenceDate

        let expectedUpdateRate = observedSampleRate / Double(max(scrollSpeedValue, 1))
        let secondsPerSlot = 1.0 / max(expectedUpdateRate, 1.0)

        let slotsToWrite: Int = {
            guard lastUpdateTimestamp > 0 else { return 1 }
            let dt = max(0, now - lastUpdateTimestamp)
            let raw = Int((dt / secondsPerSlot).rounded())
            return min(max(1, raw), levelBuffer.count)
        }()

        // Copy once, mutate the local copy (no CoW per iteration), assign back once.
        // Without this, each subscript write to the @Published array triggers a
        // separate CoW copy — O(n) per slot when slotsToWrite > 1.
        var localBuffer = levelBuffer
        var localWriteIndex = writeIndex
        let previous = lastBufferedLevel
        if slotsToWrite > 1 {
            // Interpolate intermediate slots so the buffer fills wall-clock
            // time rather than once per callback. Mirrors the
            // `reusableInterpolatedColumnData` path in the spectrogram adapter.
            localBuffer.withUnsafeMutableBufferPointer { buf in
                for step in 1...slotsToWrite {
                    let mix = Float(step) / Float(slotsToWrite)
                    localWriteIndex = (localWriteIndex + 1) % buf.count
                    buf[localWriteIndex] = previous * (1.0 - mix) + safeLevel * mix
                }
            }
        } else {
            localWriteIndex = (localWriteIndex + 1) % localBuffer.count
            localBuffer[localWriteIndex] = safeLevel
        }
        writeIndex = localWriteIndex
        levelBuffer = localBuffer

        lastUpdateTimestamp = now
        lastBufferedLevel = safeLevel
    }
}

/// Pure renderer for the level-history chart. Reads its rolling buffer from a
/// shared `LevelHistoryStore` so the tile and fullscreen views stay continuous.
struct LevelHistoryView: View {
    @ScaledMetric(relativeTo: .caption) private var axisFontSize: CGFloat = 11
    var store: LevelHistoryStore
    var settings: [String: String]
    var gestureMode: ChartGestureMode = .passive
    var onOpenFullScreen: () -> Void = {}
    var onUpdateSettings: ([String: String]) -> Void = { _ in }

    @State private var localGestureSettings: [String: String]?
    @State private var gestureStartMinDB: Double?
    @State private var gestureStartMaxDB: Double?
    @State private var gestureStartHistoryOffset: Double?
    @State private var gestureStartTimeSpan: SpectrogramTimeSpan?
    @State private var liveTimeSpan: SpectrogramTimeSpan?
    @State private var pendingTimeSpan: SpectrogramTimeSpan?
    @State private var liveMinDB: Double?
    @State private var liveMaxDB: Double?
    @State private var historyOffsetSeconds: Double = 0
    @State private var scrubPoint: CGPoint?
    @State private var rangeBadge: String?

    private var currentSettings: [String: String] { localGestureSettings ?? settings }
    private var useWidgetOverrides: Bool { WidgetSettings.usesWidgetOverrides(currentSettings) }
    var timeSpan: SpectrogramTimeSpan {
        let fallback = WidgetSettings.defaultTimeSpanSeconds
        guard useWidgetOverrides else {
            return SpectrogramTimeSpan(rawValue: min(fallback, 30)) ?? .seconds5
        }
        let raw = Int(currentSettings["timeSpan"] ?? String(fallback)) ?? fallback
        return SpectrogramTimeSpan(rawValue: min(raw, 30)) ?? SpectrogramTimeSpan(rawValue: min(fallback, 30)) ?? .seconds5
    }
    private var visibleTimeSpan: SpectrogramTimeSpan { liveTimeSpan ?? timeSpan }
    private var isHistoryModified: Bool {
        let minDB = liveMinDB ?? Double(WidgetSettings.chartYMinDB(currentSettings))
        let maxDB = liveMaxDB ?? Double(WidgetSettings.chartYMaxDB(currentSettings))
        let defaultSpan = min(WidgetSettings.defaultTimeSpanSeconds, 30)
        return abs(minDB - Double(WidgetSettings.defaultChartYMinDB)) > 0.5
            || abs(maxDB - Double(WidgetSettings.defaultChartYMaxDB)) > 0.5
            || visibleTimeSpan.rawValue != defaultSpan
            || historyOffsetSeconds > 0
    }

    // AudioEngine liefert bereits kalibrierte dB SPL Werte
    let dbOffset: Float = 0.0

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Canvas { context, size in
                    let levelBuffer = store.levelBuffer
                    let writeIndex = store.writeIndex
                    guard !levelBuffer.isEmpty else { return }

                    let width = size.width
                    let height = size.height
                    let bufferCount = levelBuffer.count
                    let count = min(
                        bufferCount,
                        max(10, Int(Double(bufferCount) * Double(visibleTimeSpan.rawValue) / Double(store.retainedDurationSeconds)))
                    )
                    let maximumOffset = max(0, Double(store.retainedDurationSeconds - visibleTimeSpan.rawValue))
                    let offsetSlots = min(
                        max(0, bufferCount - count),
                        Int(min(maximumOffset, historyOffsetSeconds) / Double(store.retainedDurationSeconds) * Double(bufferCount))
                    )

                    let leftPadding: CGFloat = 36
                    let rightPadding: CGFloat = 8
                    let topPadding: CGFloat = 8
                    let bottomPadding: CGFloat = 20
                    let chartRect = CGRect(
                        x: leftPadding,
                        y: topPadding,
                        width: max(1, width - leftPadding - rightPadding),
                        height: max(1, height - topPadding - bottomPadding)
                    )

                    let minDB = liveMinDB ?? Double(WidgetSettings.chartYMinDB(currentSettings))
                    let maxDB = liveMaxDB ?? Double(WidgetSettings.chartYMaxDB(currentSettings))
                    // One labelled tick per ~26pt so small widgets don't stack labels.
                    let tickSpacing = max(26, axisFontSize * 2.4)
                    let majorTicks = ScientificAxis.majorTicks(min: minDB, max: maxDB, targetTicks: max(3, min(9, Int(chartRect.height / tickSpacing))))
                    let minorTicks = ScientificAxis.minorTicks(major: majorTicks, subdivisions: 2)

                    for tick in minorTicks where tick >= minDB && tick <= maxDB {
                        let yNorm = ScientificAxis.normalized(tick, min: minDB, max: maxDB)
                        let y = chartRect.maxY - CGFloat(yNorm) * chartRect.height
                        var grid = Path()
                        grid.move(to: CGPoint(x: chartRect.minX, y: y))
                        grid.addLine(to: CGPoint(x: chartRect.maxX, y: y))
                        context.stroke(grid, with: .color(ScientificChartPalette.gridMinor), lineWidth: 0.5)
                    }

                    for tick in majorTicks where tick >= minDB && tick <= maxDB {
                        let yNorm = ScientificAxis.normalized(tick, min: minDB, max: maxDB)
                        let y = chartRect.maxY - CGFloat(yNorm) * chartRect.height
                        var grid = Path()
                        grid.move(to: CGPoint(x: chartRect.minX, y: y))
                        grid.addLine(to: CGPoint(x: chartRect.maxX, y: y))
                        context.stroke(grid, with: .color(ScientificChartPalette.gridMajor), lineWidth: 0.8)

                        let label = Text("\(Int(tick))").font(.readout(size: axisFontSize, weight: .regular)).foregroundStyle(ScientificChartPalette.axis)
                        context.draw(label, at: CGPoint(x: chartRect.minX - 16, y: y))
                    }

                    let timeDivisions = 5
                    // A label is ~32pt wide: in narrow widgets label every
                    // other division (or just the ends) so they never run together.
                    let spacing = chartRect.width / CGFloat(timeDivisions)
                    let minimumLabelSpacing = axisFontSize * 3.2
                    let labelEvery = spacing >= minimumLabelSpacing ? 1 : (spacing * 2 >= minimumLabelSpacing ? 2 : timeDivisions)
                    for division in 0...timeDivisions {
                        let x = chartRect.minX + CGFloat(division) / CGFloat(timeDivisions) * chartRect.width
                        var vGrid = Path()
                        vGrid.move(to: CGPoint(x: x, y: chartRect.minY))
                        vGrid.addLine(to: CGPoint(x: x, y: chartRect.maxY))
                        context.stroke(vGrid, with: .color(ScientificChartPalette.gridMinor), lineWidth: 0.5)

                        let secondsFromNow = -historyOffsetSeconds
                            + Double(visibleTimeSpan.rawValue) * (Double(division) / Double(timeDivisions) - 1.0)
                        let label = Text("\(secondsFromNow.formatted(.number.precision(.fractionLength(1))))s")
                            .font(.readout(size: axisFontSize, weight: .regular))
                            .foregroundStyle(ScientificChartPalette.axis)
                        if division % labelEvery == 0 {
                            // Outer labels align inward so they stay inside the card.
                            let anchor: UnitPoint = division == 0 ? .leading : (division == timeDivisions ? .trailing : .center)
                            context.draw(label, at: CGPoint(x: x, y: chartRect.maxY + 10), anchor: anchor)
                        }
                    }

                    let newestIndex = (writeIndex - offsetSlots + bufferCount) % bufferCount
                    let oldestIndex = (newestIndex - count + 1 + bufferCount) % bufferCount
                    let rawValues: [Float] = (0..<count).map { i in
                        let index = (oldestIndex + i) % bufferCount
                        return levelBuffer[index]
                    }
                    func xFor(_ i: Int) -> CGFloat {
                        chartRect.minX + chartRect.width * CGFloat(i) / CGFloat(max(count - 1, 1))
                    }
                    func yFor(_ v: Float) -> CGFloat {
                        let level = Double(v + dbOffset)
                        let clampedLevel = min(max(level, minDB), maxDB)
                        let yNorm = ScientificAxis.normalized(clampedLevel, min: minDB, max: maxDB)
                        return chartRect.maxY - CGFloat(yNorm) * chartRect.height
                    }

                    // Slots never written hold the pre-fill sentinel (-120 dB).
                    // Render those as a gap — breaking the line — instead of a
                    // plunge to the axis floor, which otherwise reads as a sudden
                    // silence at the leading edge of a partially-filled buffer.
                    let dataFloor: Float = -119.0
                    var runStart: Int? = nil
                    func flushRun(_ end: Int) {
                        defer { runStart = nil }
                        guard let start = runStart, end >= start else { return }
                        // A run of one valid sample (isolated between gaps) would
                        // otherwise be a move-only path with no visible stroke;
                        // draw it as a small dot so a lone reading still shows.
                        if start == end {
                            let p = CGPoint(x: xFor(start), y: yFor(rawValues[start]))
                            let dot = Path(ellipseIn: CGRect(x: p.x - 1.5, y: p.y - 1.5, width: 3, height: 3))
                            context.fill(dot, with: .color(ScientificChartPalette.series))
                            return
                        }
                        var line = Path()
                        for i in start...end {
                            let p = CGPoint(x: xFor(i), y: yFor(rawValues[i]))
                            if i == start { line.move(to: p) } else { line.addLine(to: p) }
                        }
                        var fill = line
                        fill.addLine(to: CGPoint(x: xFor(end), y: chartRect.maxY))
                        fill.addLine(to: CGPoint(x: xFor(start), y: chartRect.maxY))
                        fill.closeSubpath()
                        context.fill(fill, with: .color(ScientificChartPalette.fill))
                        context.stroke(line, with: .color(ScientificChartPalette.series), lineWidth: 1.6)
                    }
                    for i in 0..<count {
                        if rawValues[i] > dataFloor {
                            if runStart == nil { runStart = i }
                        } else {
                            flushRun(i - 1)
                        }
                    }
                    flushRun(count - 1)

                    var axisPath = Path()
                    axisPath.move(to: CGPoint(x: chartRect.minX, y: chartRect.minY))
                    axisPath.addLine(to: CGPoint(x: chartRect.minX, y: chartRect.maxY))
                    axisPath.addLine(to: CGPoint(x: chartRect.maxX, y: chartRect.maxY))
                    context.stroke(axisPath, with: .color(ScientificChartPalette.axis), lineWidth: 1.0)

                    if let scrubPoint {
                        var vertical = Path()
                        vertical.move(to: CGPoint(x: scrubPoint.x, y: chartRect.minY))
                        vertical.addLine(to: CGPoint(x: scrubPoint.x, y: chartRect.maxY))
                        context.stroke(vertical, with: .color(.primary.opacity(0.8)), lineWidth: 1)
                        var horizontal = Path()
                        horizontal.move(to: CGPoint(x: chartRect.minX, y: scrubPoint.y))
                        horizontal.addLine(to: CGPoint(x: chartRect.maxX, y: scrubPoint.y))
                        context.stroke(horizontal, with: .color(.primary.opacity(0.8)), lineWidth: 1)
                    }
                }
            }
            .drawingGroup()
            .overlay {
                ChartGestureOverlay(
                    mode: gestureMode,
                    onTap: onOpenFullScreen,
                    onDoubleTap: resetHistoryChart,
                    onScrub: { scrubPoint = $0 },
                    onTouch: { value in handleTouch(value, size: geometry.size) }
                )
                .accessibilityHidden(true)
            }
            .overlay(alignment: .topTrailing) {
                if historyOffsetSeconds > 0 {
                    Button("Live") {
                        historyOffsetSeconds = 0
                    }
                    .font(.caption2.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .padding(6)
                    .accessibilityLabel("Zur Live-Ansicht")
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if isHistoryModified {
                    Button("Zurücksetzen", action: resetHistoryChart)
                        .font(.caption2.weight(.semibold))
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .padding(6)
                }
            }
            .overlay(alignment: .topLeading) {
                if let rangeBadge {
                    Text(rangeBadge)
                        .font(.caption2.monospacedDigit())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(.regularMaterial, in: Capsule())
                        .padding(6)
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                if let scrubPoint {
                    Text(scrubReadout(at: scrubPoint, size: geometry.size))
                        .font(.caption2.monospacedDigit())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(.regularMaterial, in: Capsule())
                        .position(
                            x: min(max(scrubPoint.x, 70), max(70, geometry.size.width - 70)),
                            y: max(14, scrubPoint.y - 16)
                        )
                        .allowsHitTesting(false)
                }
            }
            .accessibilityAction(named: Text("Zurücksetzen"), resetHistoryChart)
            .accessibilityAction(named: Text("dB-Bereich vergrößern")) { adjustDBRange(by: 0.8) }
            .accessibilityAction(named: Text("dB-Bereich verkleinern")) { adjustDBRange(by: 1.25) }
            .accessibilityAction(named: Text("Zeitbereich vergrößern")) { adjustTimeSpan(by: 0.8) }
            .accessibilityAction(named: Text("Zeitbereich verkleinern")) { adjustTimeSpan(by: 1.25) }
        }
    }

    private func handleTouch(_ value: ChartTouchValue, size: CGSize) {
        guard value.phase == .began || value.phase == .changed else {
            if value.phase == .cancelled {
                liveTimeSpan = gestureStartTimeSpan
                historyOffsetSeconds = gestureStartHistoryOffset ?? historyOffsetSeconds
                if gestureMode == .fullScreen {
                    liveMinDB = gestureStartMinDB
                    liveMaxDB = gestureStartMaxDB
                }
            }
            if value.phase == .ended, gestureMode == .fullScreen,
               value.kind == .pan, value.touchCount == 1 {
                let minDB = liveMinDB ?? Double(WidgetSettings.chartYMinDB(currentSettings))
                let maxDB = liveMaxDB ?? Double(WidgetSettings.chartYMaxDB(currentSettings))
                let seconds = Double(value.velocity.width / max(size.width, 1)) * Double(visibleTimeSpan.rawValue) * 0.18
                let dbShift = Double(value.velocity.height / max(size.height, 1)) * (maxDB - minDB) * 0.18
                withAnimation(.easeOut(duration: 0.3)) {
                    historyOffsetSeconds = min(
                        Double(max(0, store.retainedDurationSeconds - visibleTimeSpan.rawValue)),
                        max(0, historyOffsetSeconds - seconds)
                    )
                    liveMinDB = max(-20, min(140, minDB + dbShift))
                    liveMaxDB = min(160, max((liveMinDB ?? minDB) + 5, maxDB + dbShift))
                }
            }
            if value.phase == .ended, let liveMinDB, let liveMaxDB {
                persistSettings {
                    $0["chartYMinDB"] = String(Int(liveMinDB.rounded()))
                    $0["chartYMaxDB"] = String(Int(liveMaxDB.rounded()))
                }
            }
            if value.phase == .ended, let pendingTimeSpan {
                persistSettings { $0["timeSpan"] = String(pendingTimeSpan.rawValue) }
                liveTimeSpan = gestureMode == .fullScreen ? pendingTimeSpan : nil
            }
            gestureStartMinDB = nil
            gestureStartMaxDB = nil
            gestureStartHistoryOffset = nil
            gestureStartTimeSpan = nil
            pendingTimeSpan = nil
            if gestureMode != .fullScreen {
                liveMinDB = nil
                liveMaxDB = nil
            }
            rangeBadge = nil
            return
        }
        if gestureMode == .homeScreen && value.touchCount < 2 { return }

        let minDB = gestureStartMinDB ?? liveMinDB ?? Double(WidgetSettings.chartYMinDB(currentSettings))
        let maxDB = gestureStartMaxDB ?? liveMaxDB ?? Double(WidgetSettings.chartYMaxDB(currentSettings))
        if value.phase == .began {
            gestureStartMinDB = minDB
            gestureStartMaxDB = maxDB
            gestureStartHistoryOffset = historyOffsetSeconds
            gestureStartTimeSpan = visibleTimeSpan
        }

        var nextMin = minDB
        var nextMax = maxDB
        switch value.kind {
        case .verticalPinch, .pinch:
            let span = max(5, (maxDB - minDB) / Double(max(value.scaleY, 0.02)))
            let center = (minDB + maxDB) / 2
            nextMin = center - span / 2
            nextMax = center + span / 2
        case .pan:
            if value.touchCount == 2 || gestureMode == .fullScreen {
                let shift = Double(value.translation.height / max(size.height, 1)) * (maxDB - minDB)
                nextMin = minDB + shift
                nextMax = maxDB + shift
                if gestureMode == .fullScreen, value.touchCount == 1 {
                    let maximumOffset = max(0, Double(store.retainedDurationSeconds - visibleTimeSpan.rawValue))
                    let offset = gestureStartHistoryOffset ?? historyOffsetSeconds
                    historyOffsetSeconds = min(maximumOffset, max(0, offset - Double(value.translation.width / max(size.width, 1)) * Double(visibleTimeSpan.rawValue)))
                }
            }
        case .horizontalPinch:
            let current = gestureStartTimeSpan ?? visibleTimeSpan
            let targetSeconds = Double(current.rawValue) / Double(max(value.scaleX, 0.02))
            let snapped = SpectrogramTimeSpan.allCases.filter { $0.rawValue <= 30 }.min {
                abs(Double($0.rawValue) - targetSeconds) < abs(Double($1.rawValue) - targetSeconds)
            } ?? current
            if snapped != pendingTimeSpan {
                pendingTimeSpan = snapped
                liveTimeSpan = snapped
                historyOffsetSeconds = min(
                    historyOffsetSeconds,
                    Double(max(0, store.retainedDurationSeconds - snapped.rawValue))
                )
                rangeBadge = "\(snapped.title)"
                UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            }
            return
        }

        nextMin = max(-20, min(140, nextMin))
        nextMax = min(160, max(nextMin + 5, nextMax))
        liveMinDB = nextMin
        liveMaxDB = nextMax
        rangeBadge = "\(Int(nextMin.rounded()))–\(Int(nextMax.rounded())) dB"
    }

    private func resetHistoryChart() {
        if gestureMode == .fullScreen {
            liveMinDB = Double(WidgetSettings.defaultChartYMinDB)
            liveMaxDB = Double(WidgetSettings.defaultChartYMaxDB)
        } else {
            liveMinDB = nil
            liveMaxDB = nil
        }
        gestureStartMinDB = nil
        gestureStartMaxDB = nil
        gestureStartHistoryOffset = nil
        pendingTimeSpan = nil
        liveTimeSpan = SpectrogramTimeSpan(rawValue: min(WidgetSettings.defaultTimeSpanSeconds, 30)) ?? .seconds5
        historyOffsetSeconds = 0
        scrubPoint = nil
        rangeBadge = nil
        persistSettings {
            $0["chartYMinDB"] = String(Int(WidgetSettings.defaultChartYMinDB))
            $0["chartYMaxDB"] = String(Int(WidgetSettings.defaultChartYMaxDB))
            $0["timeSpan"] = String(WidgetSettings.defaultTimeSpanSeconds)
        }
    }

    private func adjustDBRange(by factor: Double) {
        let minDB = liveMinDB ?? Double(WidgetSettings.chartYMinDB(currentSettings))
        let maxDB = liveMaxDB ?? Double(WidgetSettings.chartYMaxDB(currentSettings))
        let span = max(5, min(180, (maxDB - minDB) * factor))
        let center = (minDB + maxDB) / 2
        let nextMin = max(-20, center - span / 2)
        let nextMax = min(160, center + span / 2)
        liveMinDB = nextMin
        liveMaxDB = nextMax
        persistSettings {
            $0["chartYMinDB"] = String(Int(nextMin.rounded()))
            $0["chartYMaxDB"] = String(Int(nextMax.rounded()))
        }
    }

    private func adjustTimeSpan(by factor: Double) {
        let current = visibleTimeSpan
        let target = Double(current.rawValue) * factor
        guard let next = SpectrogramTimeSpan.allCases
            .filter({ $0.rawValue <= 30 })
            .min(by: { abs(Double($0.rawValue) - target) < abs(Double($1.rawValue) - target) }),
              next != current else { return }
        liveTimeSpan = next
        historyOffsetSeconds = min(
            historyOffsetSeconds,
            Double(max(0, store.retainedDurationSeconds - next.rawValue))
        )
        persistSettings { $0["timeSpan"] = String(next.rawValue) }
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
    }

    private func persistSettings(_ update: (inout [String: String]) -> Void) {
        var updated = currentSettings
        update(&updated)
        updated[WidgetSettings.useWidgetOverridesKey] = "1"
        localGestureSettings = updated
        onUpdateSettings(updated)
    }

    private func scrubReadout(at point: CGPoint, size: CGSize) -> String {
        guard !store.levelBuffer.isEmpty else { return "—" }
        let plotWidth = max(1, size.width - 44)
        let fraction = min(1, max(0, Double((point.x - 36) / plotWidth)))
        let visibleCount = min(
            store.levelBuffer.count,
            max(10, Int(Double(store.levelBuffer.count) * Double(visibleTimeSpan.rawValue) / Double(store.retainedDurationSeconds)))
        )
        let offsetSlots = Int(min(
            Double(max(0, store.retainedDurationSeconds - visibleTimeSpan.rawValue)),
            historyOffsetSeconds
        ) / Double(store.retainedDurationSeconds) * Double(store.levelBuffer.count))
        let newest = (store.writeIndex - offsetSlots + store.levelBuffer.count) % store.levelBuffer.count
        let oldest = (newest - visibleCount + 1 + store.levelBuffer.count) % store.levelBuffer.count
        let indexInWindow = min(visibleCount - 1, Int(fraction * Double(visibleCount - 1)))
        let sampleIndex = (oldest + indexInWindow) % store.levelBuffer.count
        let level = store.levelBuffer[sampleIndex]
        let secondsAgo = historyOffsetSeconds + Double(visibleTimeSpan.rawValue) * (1 - fraction)
        return "−\(secondsAgo.formatted(.number.precision(.fractionLength(1)))) s • \(Int(level.rounded())) dB"
    }
}
