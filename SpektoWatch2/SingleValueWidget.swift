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
        switch metricKey {
        case "PHON": return "Phon"
        case "SONE": return "Sone"
        default:
            if metricKey.hasPrefix("LA") { return "dB(A)" }
            if metricKey.hasPrefix("LC") { return "dB(C)" }
            if metricKey.hasPrefix("LZ") { return "dB(Z)" }
            return "dB"
        }
    }
    
    @State private var value: Float? = nil

    private var displayValue: String {
        guard let v = value, audioEngine.engineStatus == .running else {
            return "—"
        }
        if metricKey == "SONE" {
            return String(format: "%.2f", locale: .current, v)
        }
        return String(format: "%.1f", locale: .current, v)
    }

    var body: some View {
        let isRunning = (audioEngine.engineStatus == .running)
        // The card header is hidden for value widgets when idle, so the kernel
        // itself carries the value's designation (metric name + unit) — that is
        // what tells the otherwise-identical single-value cards apart.
        // Widget-style hierarchy: tinted designation on top, the reading as
        // the hero, unit underneath. Scales with the tile from 1×1 upwards.
        GeometryReader { geo in
            let compact = geo.size.height < 110
            let heroSize = min(geo.size.height * (compact ? 0.40 : 0.36), geo.size.width * 0.32, 64)
            VStack(alignment: compact ? .center : .leading, spacing: compact ? 0 : 2) {
                Text(displayTitle)
                    .font(.system(size: compact ? compactTitleSize : titleSize, weight: .semibold))
                    .foregroundStyle(AudioWidgetType.singleValue.glassTint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)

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
                    .font(.system(size: compact ? compactUnitSize : unitSize, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, compact ? 4 : 8)
            .padding(.vertical, compact ? 2 : 6)
            .frame(width: geo.size.width, height: geo.size.height,
                   alignment: compact ? .center : .topLeading)
        }
        .accessibilityElement(children: .combine)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .innerCanvas(cornerRadius: 0)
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
}
