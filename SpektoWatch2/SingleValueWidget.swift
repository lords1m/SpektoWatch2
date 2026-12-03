import SwiftUI

struct SingleValueWidget: View {
    private let audioEngine: AudioEngine
    private var live: LiveAcousticState { audioEngine.live }
    @Environment(\.designNumerals) private var numerals
    @ScaledMetric(relativeTo: .caption) private var compactTitleSize: CGFloat = 12
    @ScaledMetric(relativeTo: .caption) private var titleSize: CGFloat = 14
    @ScaledMetric(relativeTo: .caption) private var compactUnitSize: CGFloat = 11
    @ScaledMetric(relativeTo: .caption) private var unitSize: CGFloat = 12
    var settings: [String: String]

    init(audioEngine: AudioEngine, settings: [String: String]) {
        self.audioEngine = audioEngine
        self.settings = settings
    }
    var metricKey: String {
        // Per-widget metric is always the source of truth — there is no
        // app-global single-value metric to fall back to, and the primary
        // use case is multiple widgets each showing a *different* metric.
        settings["metric"] ?? WidgetSettings.defaultSingleValueMetric
    }

    private var refreshRate: SingleValueRefreshRate {
        WidgetSettings.singleValueRefreshRate(settings)
    }
    
    var displayTitle: AttributedString {
        var result = AttributedString()
        
        switch metricKey {
        case "LAF":
            result = "L"
            result += AttributedString("A,F", attributes: AttributeContainer([.baselineOffset: -3, .font: Font.caption.weight(.regular)]))
        case "LAeq":
            result = "L"
            result += AttributedString("A,eq", attributes: AttributeContainer([.baselineOffset: -3, .font: Font.caption.weight(.regular)]))
        case "LAFmin":
            result = "L"
            result += AttributedString("A,F,min", attributes: AttributeContainer([.baselineOffset: -3, .font: Font.caption.weight(.regular)]))
        case "LAFmax":
            result = "L"
            result += AttributedString("A,F,max", attributes: AttributeContainer([.baselineOffset: -3, .font: Font.caption.weight(.regular)]))
        case "LAF5":
            result = "L"
            result += AttributedString("A,F,5", attributes: AttributeContainer([.baselineOffset: -3, .font: Font.caption.weight(.regular)]))
        case "LAF95":
            result = "L"
            result += AttributedString("A,F,95", attributes: AttributeContainer([.baselineOffset: -3, .font: Font.caption.weight(.regular)]))
        case "LAFT5":
            result = "L"
            result += AttributedString("A,FT,5", attributes: AttributeContainer([.baselineOffset: -3, .font: Font.caption.weight(.regular)]))
        case "LAFTeq":
            result = "L"
            result += AttributedString("A,FT,eq", attributes: AttributeContainer([.baselineOffset: -3, .font: Font.caption.weight(.regular)]))
        case "LCpeak":
            result = "L"
            result += AttributedString("C,peak", attributes: AttributeContainer([.baselineOffset: -3, .font: Font.caption.weight(.regular)]))
        case "PHON":
            result = "Lautheit"
        case "SONE":
            result = "Wahrg. Lautheit"
        default:
            result = AttributedString(metricKey)
        }
        
        return result
    }

    var unitLabel: String {
        LevelFormatter.unit(forMetricKey: metricKey)
    }

    /// Plain-text metric name for VoiceOver (the subscripted `displayTitle`
    /// would be read character by character with its formatting).
    private var spokenMetricTitle: String {
        switch metricKey {
        case "PHON": return "Lautheit"
        case "SONE": return "Wahrg. Lautheit"
        default:     return metricKey
        }
    }

    /// "LAF, 62,4 Dezibel A" (metric, value, spoken unit) via LevelFormatter.
    private var accessibilityText: String {
        let isRunning = audioEngine.engineStatus == .running
        return LevelFormatter.accessibilityLabel(
            title: spokenMetricTitle,
            value: isRunning ? value : nil,
            unit: unitLabel
        )
    }

    @Environment(\.homeSpan) private var homeSpan
    @Environment(\.homeWidgetLayoutClass) private var homeLayoutClass
    
    @State private var value: Float? = nil

    private var displayValue: String {
        guard let v = value, v.isFinite, audioEngine.engineStatus == .running else {
            return LevelFormatter.placeholder
        }
        if metricKey == "SONE" {
            return v.formatted(.number.precision(.fractionLength(2)).grouping(.never))
        }
        return LevelFormatter.value(v)
    }

    var body: some View {
        Group {
            if homeSpan != nil {
                homeBody
            } else {
                legacyBody
            }
        }
        .task(id: "\(metricKey)-\(refreshRate.rawValue)") {
            await ObservationTrackingLoop.observeThrottled(minimumInterval: refreshRate.minimumInterval) {
                live.currentSpectrogramData
            } onUpdate: { data in
                guard let data, audioEngine.engineStatus == .running else {
                    self.value = nil
                    return
                }
                // PHON and SONE are now populated by AcousticMetricsCalculator,
                // so all metrics including loudness use the same levels dict path.
                let raw = data.levels[metricKey] ?? 0.0
                let floor = WidgetSettings.noiseFloorDB(settings)
                // Suppress display when the signal is at or below the noise floor.
                self.value = (floor > -119 && raw <= floor) ? nil : raw
            }
        }
        .onChange(of: audioEngine.engineStatus) { _, status in
            if status != .running {
                self.value = nil
            }
        }
    }

    // MARK: Home Screen

    /// Home tile, laid out by span. 1×1: only the number and its unit (the
    /// metric stays in the VoiceOver label). One row: metric, number, unit
    /// on one line. Larger: metric on top, the number as the hero, unit.
    private var homeBody: some View {
        let layoutClass = homeLayoutClass ?? .compact
        let isRunning = audioEngine.engineStatus == .running
        return GeometryReader { geo in
            Group {
                switch layoutClass {
                case .icon:
                    VStack(spacing: 0) {
                        heroText(size: min(geo.size.height * 0.48, geo.size.width * 0.36, 34), isRunning: isRunning)
                        unitText
                    }
                    .padding(.horizontal, 2)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
                case .strip:
                    HStack(alignment: .firstTextBaseline, spacing: FerriteSpace.s) {
                        metricTitle
                        Spacer(minLength: FerriteSpace.xs)
                        heroText(size: min(geo.size.height * 0.55, 40), isRunning: isRunning)
                            .layoutPriority(1)
                        unitText
                    }
                    .padding(.horizontal, FerriteSpace.s)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
                case .column:
                    VStack(spacing: FerriteSpace.xs) {
                        metricTitle
                        Spacer(minLength: 0)
                        heroText(size: min(geo.size.width * 0.36, 34), isRunning: isRunning)
                        unitText
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, FerriteSpace.xs)
                    .padding(.horizontal, 2)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
                case .compact, .wide, .tall, .large:
                    VStack(alignment: .leading, spacing: 2) {
                        metricTitle
                        Spacer(minLength: 0)
                        heroText(size: min(geo.size.height * 0.36, geo.size.width * 0.32, 64), isRunning: isRunning)
                        unitText
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: accessibilityText))
        .homeWidgetState(for: audioEngine, tint: AudioWidgetType.singleValue.glassTint)
        .innerCanvas(cornerRadius: 0)
    }

    private var metricTitle: some View {
        Text(displayTitle)
            .font(.widgetTitle)
            .foregroundStyle(AudioWidgetType.singleValue.glassTint)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    /// The reading at a tile-derived display size (≥ 22pt, fixed: the tile
    /// geometry is fixed and the size is computed to fit it).
    private func heroText(size: CGFloat, isRunning: Bool) -> some View {
        Text(verbatim: displayValue)
            .font(.numerals(numerals, size: max(22, size), weight: .bold))
            .monospacedDigit()
            .foregroundStyle(isRunning ? Color.primary : Color.secondary)
            .minimumScaleFactor(0.5)
            .lineLimit(1)
            .contentTransition(.numericText(value: Double(value ?? 0)))
            .animation(.easeOut(duration: 0.2), value: value)
    }

    private var unitText: some View {
        Text(verbatim: unitLabel)
            .font(.widgetCaption(weight: .medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.9)
    }

    // MARK: Legacy (dashboard / non-Home)

    private var legacyBody: some View {
        let isRunning = (audioEngine.engineStatus == .running)
        // The card header is hidden for value widgets when idle, so the kernel
        // itself carries the value's designation (metric name + unit) — that is
        // what tells the otherwise-identical single-value cards apart.
        // Widget-style hierarchy: tinted designation on top, the reading as
        // the hero, unit underneath. Scales with the tile from 1×1 upwards.
        return GeometryReader { geo in
            let compact = geo.size.height < 110
            let heroSize = min(geo.size.height * (compact ? 0.40 : 0.36), geo.size.width * 0.32, 64)
            VStack(alignment: compact ? .center : .leading, spacing: compact ? 0 : 2) {
                Text(displayTitle)
                    .font(compact ? Font.widgetCaption(weight: .semibold) : Font.widgetTitle)
                    .foregroundStyle(AudioWidgetType.singleValue.glassTint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                if !compact { Spacer(minLength: 0) }

                Text(displayValue)
                    .font(.numerals(numerals, size: max(22, heroSize), weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(isRunning ? Color.primary : Color.secondary)
                    .minimumScaleFactor(0.4)
                    .lineLimit(1)
                    .contentTransition(.numericText(value: Double(value ?? 0)))
                    .animation(.easeOut(duration: 0.2), value: value)

                Text(unitLabel)
                    .font(.widgetCaption(weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, compact ? 4 : 8)
            .padding(.vertical, compact ? 2 : 6)
            .frame(width: geo.size.width, height: geo.size.height,
                   alignment: compact ? .center : .topLeading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: accessibilityText))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .innerCanvas(cornerRadius: 0)
    }
}
