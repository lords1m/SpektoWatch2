import SwiftUI
import Charts

/// Kombiniertes Spektralanalyse-Labor Widget
/// Vereint FFT-Parameter, Fensterfunktion, Heisenberg-Visualisierung und A/B-Vergleich
struct SpektralanalyseLaborWidget: View {
    var fftConfig: FFTConfiguration
    var audioEngine: AudioEngine
    var gestureMode: ChartGestureMode = .passive
    var onOpenFullScreen: () -> Void = {}
    @Environment(\.designAccent) private var accent

    @State private var selectedTab: LabTab = .parameters

    enum LabTab: String, CaseIterable {
        case parameters = "Parameter"
        case window = "Fenster"
        case resolution = "Auflösung"

        /// Localised tab title; `rawValue` stays the stable German identifier.
        var title: String {
            switch self {
            case .parameters: return String(localized: "Parameter")
            case .window: return String(localized: "Fenster")
            case .resolution: return String(localized: "Auflösung")
            }
        }

        var icon: String {
            switch self {
            case .parameters: return "slider.horizontal.3"
            case .window: return "waveform.path"
            case .resolution: return "atom"
            }
        }
    }

    private var labTint: Color { AudioWidgetType.spektralanalyseLab.glassTint }

    var body: some View {
        GeometryReader { geo in
            // Use a single 44pt menu when three accessible tab targets cannot fit.
            let usesMenu = geo.size.width < 150
            let iconTabs = geo.size.width < 230
            labContent(iconTabs: iconTabs, usesMenu: usesMenu, width: geo.size.width)
                .animation(.widgetReflow, value: iconTabs)
                .animation(.widgetReflow, value: usesMenu)
        }
        .innerCanvas(cornerRadius: 0)
    }

    private func labContent(iconTabs: Bool, usesMenu: Bool, width: CGFloat) -> some View {
        VStack(spacing: 0) {
            // Tab bar: segmented capsule with a soft tinted selection.
            Group {
                if usesMenu {
                    Picker(selectedTab.title, selection: $selectedTab) {
                        ForEach(LabTab.allCases, id: \.self) { tab in
                            Text(tab.title).tag(tab)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(maxWidth: .infinity, minHeight: 44)
                } else {
                    HStack(spacing: 2) {
                        ForEach(LabTab.allCases, id: \.self) { tab in
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    selectedTab = tab
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: tab.icon)
                                        .font(.system(size: 11, weight: .semibold))
                                    if !iconTabs {
                                        Text(tab.title)
                                            .font(.system(size: 12, weight: .semibold))
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.7)
                                            .transition(.opacity)
                                    }
                                }
                                .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44)
                                .foregroundStyle(selectedTab == tab ? labTint : .secondary)
                                .background {
                                    if selectedTab == tab {
                                        Capsule().fill(labTint.opacity(0.16))
                                    }
                                }
                                .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(tab.title)
                            .accessibilityAddTraits(selectedTab == tab ? .isSelected : [])
                        }
                    }
                }
            }
            .padding(3)
            .background(Capsule().fill(Color.primary.opacity(0.06)))
            .padding(.bottom, 6)

            // Content
            ScrollView {
                switch selectedTab {
                case .parameters:
                    ParametersTabView(fftConfig: fftConfig, audioEngine: audioEngine, width: width)
                case .window:
                    WindowTabView(
                        fftConfig: fftConfig,
                        narrow: width < 230,
                        gestureMode: gestureMode,
                        onOpenFullScreen: onOpenFullScreen
                    )
                case .resolution:
                    ResolutionTabView(
                        fftConfig: fftConfig,
                        gestureMode: gestureMode,
                        onOpenFullScreen: onOpenFullScreen
                    )
                }
            }
        }
    }
}

// MARK: - Parameters Tab

private struct ParametersTabView: View {
    @Bindable var fftConfig: FFTConfiguration
    var audioEngine: AudioEngine
    /// Card content width: six block sizes need ~320pt as segments, the
    /// four overlap steps ~200pt; below that they become menus.
    var width: CGFloat = 400

    private var compactBlockSize: Bool { width < 320 }
    private var compactOverlap: Bool { width < 200 }

    private var overlapSelection: Binding<Int> {
        Binding(
            get: {
                // Snap to nearest valid option — default is 87.5 % which
                // falls outside the picker range, so it maps to 75 %.
                let v = fftConfig.overlapPercent
                let valid: [Float] = [0, 25, 50, 75]
                return Int(valid.min(by: { abs($0 - v) < abs($1 - v) }) ?? 75)
            },
            set: { fftConfig.overlapPercent = Float($0) }
        )
    }

    /// Capsule menu, the same look as the window-function chooser.
    private func menuCapsule<Content: View>(_ title: String, @ViewBuilder items: () -> Content) -> some View {
        Menu {
            items()
        } label: {
            HStack {
                Text(title)
                    .font(.caption)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Capsule().fill(Color.primary.opacity(0.06)))
        }
        .buttonStyle(.plain)
    }

    private func sectionLabel(_ title: LocalizedStringKey, symbol: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .font(.caption)
            Text(title)
                .font(.caption)
                .fontWeight(.medium)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Block Size
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    sectionLabel("Blockgröße", symbol: "square.grid.3x3", color: .blue)
                    Spacer(minLength: 4)
                    if !compactBlockSize {
                        Text("\(fftConfig.blockSize.rawValue)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if compactBlockSize {
                    menuCapsule("\(fftConfig.blockSize.rawValue)") {
                        Picker("Blockgröße", selection: $fftConfig.blockSize) {
                            ForEach(FFTBlockSize.allCases) { size in
                                Text("\(size.rawValue)").tag(size)
                            }
                        }
                    }
                    .transition(.widgetElement)
                } else {
                    Picker("", selection: $fftConfig.blockSize) {
                        ForEach(FFTBlockSize.allCases) { size in
                            Text(size.shortDescription).tag(size)
                        }
                    }
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                    .transition(.widgetElement)
                }
            }

            Divider()

            // Window Function
            VStack(alignment: .leading, spacing: 6) {
                sectionLabel("Fensterfunktion", symbol: "waveform.path", color: .green)

                Menu {
                    ForEach(WindowFunction.allCases) { window in
                        Button {
                            fftConfig.windowFunction = window
                        } label: {
                            HStack {
                                Text(window.localizedName)
                                if window == fftConfig.windowFunction {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack {
                        Text(fftConfig.windowFunction.localizedName)
                            .font(.caption)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
            }

            Divider()

            // Overlap — only 4 discrete positions (0/25/50/75 %); use a
            // segmented picker so the UI matches the actual discrete values.
            VStack(alignment: .leading, spacing: 6) {
                sectionLabel("Overlap", symbol: "square.on.square", color: .orange)

                if compactOverlap {
                    menuCapsule("\(overlapSelection.wrappedValue) %") {
                        Picker("Overlap", selection: overlapSelection) {
                            ForEach([0, 25, 50, 75], id: \.self) { Text("\($0) %").tag($0) }
                        }
                    }
                    .transition(.widgetElement)
                } else {
                    Picker("Overlap", selection: overlapSelection) {
                        Text("0%").tag(0)
                        Text("25%").tag(25)
                        Text("50%").tag(50)
                        Text("75%").tag(75)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .transition(.widgetElement)
                }
            }

            Divider()

            // Resolution Summary: three badges side by side, or rows when
            // a badge would be narrower than its number.
            let badges = Group {
                ResolutionBadge(value: fftConfig.frequencyResolution.formatted(.number.precision(.fractionLength(1))), unit: "Hz", label: "Δf", color: .blue)
                ResolutionBadge(value: fftConfig.timeResolutionMs.formatted(.number.precision(.fractionLength(0))), unit: "ms", label: "Δt", color: .orange)
                ResolutionBadge(value: "\(fftConfig.binCount)", unit: "", label: "Bins", color: .green)
            }
            if width < 230 {
                VStack(spacing: 6) { badges }
                    .transition(.widgetElement)
            } else {
                HStack(spacing: 8) { badges }
                    .frame(maxWidth: .infinity)
                    .transition(.widgetElement)
            }

            Divider()

            // Reset to defaults
            Button {
                fftConfig.windowFunction = .blackmanHarris
                fftConfig.blockSize = .size2048
                fftConfig.overlapPercent = 75.0
                audioEngine.setWindowFunction(.blackmanHarris)
                audioEngine.setBlockSize(.size2048)
            } label: {
                Label("Zurücksetzen", systemImage: "arrow.uturn.backward")
                    .font(.caption)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassWidget(.secondary))
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 8)
        .onChange(of: fftConfig.windowFunction) { _, newValue in
            audioEngine.setWindowFunction(newValue)
        }
        .onChange(of: fftConfig.blockSize) { _, newValue in
            audioEngine.setBlockSize(newValue)
        }
    }
}

// MARK: - Window Tab

private struct WindowTabView: View {
    var fftConfig: FFTConfiguration
    var narrow: Bool = false
    var gestureMode: ChartGestureMode = .passive
    var onOpenFullScreen: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Window Shape Chart
            VStack(alignment: .leading, spacing: 6) {
                Text(fftConfig.windowFunction.localizedName)
                    .font(.caption)
                    .fontWeight(.medium)

                WindowShapeChart(
                    windowFunction: fftConfig.windowFunction,
                    gestureMode: gestureMode,
                    onOpenFullScreen: onOpenFullScreen
                )
                    .frame(height: 80)
            }

            // Stats
            let stats = Group {
                StatBadge(label: "Hauptlappen", value: "\(fftConfig.windowFunction.mainLobeWidth.formatted(.number.precision(.fractionLength(1))))×", color: .blue)
                StatBadge(label: "Seitenlappen", value: "\(Int(fftConfig.windowFunction.sidelobeAttenuation)) dB", color: .orange)
                StatBadge(label: "Gain", value: fftConfig.windowFunction.coherentGain.formatted(.number.precision(.fractionLength(2))), color: .green)
            }
            if narrow {
                VStack(spacing: 8) { stats }
            } else {
                HStack(spacing: 12) { stats }
            }

            Divider()

            // Description
            Text(fftConfig.windowFunction.description)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(12)
    }
}

// MARK: - Resolution Tab

private struct ResolutionTabView: View {
    var fftConfig: FFTConfiguration
    var gestureMode: ChartGestureMode = .passive
    var onOpenFullScreen: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Heisenberg Chart
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: "atom")
                        .foregroundStyle(.purple)
                    Text("Zeit-Frequenz-Unsicherheit")
                        .font(.caption)
                        .fontWeight(.medium)
                }

                HeisenbergChart(
                    blockSize: fftConfig.blockSize,
                    allSizes: FFTBlockSize.allCases,
                    gestureMode: gestureMode,
                    onOpenFullScreen: onOpenFullScreen
                )
                    .frame(height: 120)
            }

            Divider()

            // Current Resolution
            VStack(spacing: 8) {
                ResolutionRow(icon: "waveform", label: "Frequenzauflösung", value: "\(fftConfig.frequencyResolution.formatted(.number.precision(.fractionLength(2)))) Hz", color: .blue)
                ResolutionRow(icon: "clock", label: "Zeitauflösung", value: "\(fftConfig.timeResolutionMs.formatted(.number.precision(.fractionLength(1)))) ms", color: .orange)
                ResolutionRow(icon: "number", label: "Frequenzbins", value: "\(fftConfig.binCount)", color: .green)
            }
        }
        .padding(12)
    }
}

// MARK: - Helper Views

private struct ResolutionBadge: View {
    let value: String
    let unit: String
    let label: String
    let color: Color

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 2) {
                Text(value)
                    .font(.system(size: 15, weight: .bold).monospacedDigit())
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .fixedSize()
                if !unit.isEmpty {
                    Text(unit)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(color.opacity(0.12)))
    }
}

private struct StatBadge: View {
    let label: String
    let value: String
    let color: Color

    var body: some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(color)
                .lineLimit(1)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct WindowShapeChart: View {
    let windowFunction: WindowFunction
    var gestureMode: ChartGestureMode = .passive
    var onOpenFullScreen: () -> Void = {}
    @State private var selectedSample: Int?

    var body: some View {
        let values = windowFunction.generate(size: 128)
        let data = values.enumerated().map { (index: $0.offset, value: $0.element) }

        Chart(data, id: \.index) { point in
            LineMark(
                x: .value("Sample", point.index),
                y: .value("Amplitude", point.value)
            )
            .foregroundStyle(.green.gradient)

            AreaMark(
                x: .value("Sample", point.index),
                y: .value("Amplitude", point.value)
            )
            .foregroundStyle(.green.opacity(0.2))

            if selectedSample == point.index {
                RuleMark(x: .value("Sample", point.index))
                    .foregroundStyle(.primary.opacity(0.65))
            }
        }
        .chartYScale(domain: 0...1.1)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartXSelection(value: $selectedSample)
        .overlay(alignment: .top) {
            if let selectedSample {
                let value = values.indices.contains(selectedSample) ? values[selectedSample] : 0
                Text("Sample \(selectedSample) • \(value.formatted(.number.precision(.fractionLength(2))))")
                    .font(.caption2.monospacedDigit())
                    .padding(4)
                    .background(.regularMaterial, in: Capsule())
            }
        }
        .overlay {
            if gestureMode == .homeScreen {
                ChartGestureOverlay(
                    mode: gestureMode,
                    onTap: onOpenFullScreen,
                    onDoubleTap: { selectedSample = nil }
                )
                .accessibilityHidden(true)
            }
        }
    }
}

private struct HeisenbergChart: View {
    let blockSize: FFTBlockSize
    let allSizes: [FFTBlockSize]
    var gestureMode: ChartGestureMode = .passive
    var onOpenFullScreen: () -> Void = {}
    @State private var selectedTimeResolution: Float?

    var body: some View {
        let data = allSizes.map { size in
            (
                size: size,
                freqRes: 44100.0 / Float(size.rawValue),
                timeRes: Float(size.rawValue) / 44100.0 * 1000.0
            )
        }

        Chart(data, id: \.size) { point in
            PointMark(
                x: .value("Δt (ms)", point.timeRes),
                y: .value("Δf (Hz)", point.freqRes)
            )
            .foregroundStyle(point.size == blockSize ? .purple : .gray.opacity(0.4))
            .symbolSize(point.size == blockSize ? 120 : 50)

            if point.size == blockSize {
                RuleMark(x: .value("Δt", point.timeRes))
                    .foregroundStyle(.purple.opacity(0.3))
                    .lineStyle(StrokeStyle(dash: [4, 4]))
                RuleMark(y: .value("Δf", point.freqRes))
                    .foregroundStyle(.purple.opacity(0.3))
                    .lineStyle(StrokeStyle(dash: [4, 4]))
            }
        }
        .chartXScale(type: .log)
        .chartYScale(type: .log)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine()
                AxisValueLabel()
            }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine()
                AxisValueLabel()
            }
        }
        .chartXSelection(value: $selectedTimeResolution)
        .overlay {
            if gestureMode == .homeScreen {
                ChartGestureOverlay(
                    mode: gestureMode,
                    onTap: onOpenFullScreen,
                    onDoubleTap: { selectedTimeResolution = nil }
                )
                .accessibilityHidden(true)
            }
        }
    }
}

private struct ResolutionRow: View {
    let icon: String
    let label: String
    let value: String
    let color: Color

    var body: some View {
        HStack {
            Image(systemName: icon)
                .foregroundStyle(color)
                .font(.caption)
                .frame(width: 20)
            Text(label)
                .font(.caption)
            Spacer()
            Text(value)
                .font(.caption)
                .fontWeight(.medium)
        }
    }
}

