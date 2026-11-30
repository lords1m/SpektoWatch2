import SwiftUI

enum AudioEditorToolTab: String, CaseIterable, Identifiable {
    case time = "Zeit"
    case eq = "EQ"
    case filter = "Filter"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .time:   return "scissors"
        case .eq:     return "slider.vertical.3"
        case .filter: return "waveform.badge.magnifyingglass"
        }
    }
}

// MARK: - Shared editor building blocks

/// Grouped container for editor controls: sunken fill, no outline, so the
/// waveform stays the loudest element on screen.
struct EditorControlGroup<Content: View>: View {
    var title: LocalizedStringKey?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                    .padding(.horizontal, 4)
            }
            VStack(spacing: 0) {
                content
            }
            .background(FerriteColor.surfaceSunken, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }
}

/// Title + live value on one line, full-width slider below. Double-tap the
/// value to reset to the neutral position.
struct EditorSliderRow: View {
    let title: Text
    let valueText: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    var neutralValue: Double = 0
    var showsDivider: Bool = true

    @Environment(\.designAccent) private var accent

    private var isNeutral: Bool { abs(value - neutralValue) < step / 2 }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    title
                        .font(.subheadline)
                    Spacer()
                    Text(verbatim: valueText)
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .foregroundStyle(isNeutral ? .secondary : .primary)
                        .contentTransition(.numericText())
                        .onTapGesture(count: 2) { value = neutralValue }
                        .accessibilityHidden(true)
                }
                Slider(value: $value, in: range, step: step)
                    .tint(accent)
                    .accessibilityLabel(title)
                    .accessibilityValue(Text(verbatim: valueText))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            if showsDivider {
                Rectangle()
                    .fill(FerriteColor.separator)
                    .frame(height: 0.5)
                    .padding(.leading, 14)
            }
        }
    }
}

// MARK: - Transport

struct AudioEditorTransportBar: View {
    var engine: AudioEditorEngine
    let selectionStart: TimeInterval
    let selectionEnd: TimeInterval
    let selectionMode: WaveformSelectionMode

    @Environment(\.ferriteLine) private var ferriteLine
    @Environment(\.designAccent) private var accent
    @Environment(\.designNumerals) private var numerals

    private var selectionDuration: TimeInterval { max(0, selectionEnd - selectionStart) }
    private var isFullSelection: Bool {
        selectionStart < 0.01 && abs(selectionEnd - engine.duration) < 0.01
    }

    var body: some View {
        VStack(spacing: 14) {
            // Readout: big current time, total and selection range underneath.
            VStack(spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: AudioTimeFormatting.timestamp(engine.currentTime))
                        .font(.numerals(numerals, size: 30, weight: .semibold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text(verbatim: "/ \(AudioTimeFormatting.timestamp(engine.duration))")
                        .font(.numerals(numerals, size: 15, weight: .regular))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                selectionChip
            }
            .accessibilityElement(children: .combine)

            HStack {
                Button {
                    engine.isLoopingSelection.toggle()
                } label: {
                    Image(systemName: "repeat")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(engine.isLoopingSelection ? ferriteLine.onColor : .primary)
                        .frame(width: 44, height: 44)
                        .background(
                            Circle().fill(engine.isLoopingSelection ? accent : FerriteColor.surfaceSunken)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Auswahl in Schleife abspielen")
                .accessibilityAddTraits(engine.isLoopingSelection ? .isSelected : [])

                Spacer()

                Button {
                    engine.seek(by: -15)
                } label: {
                    Image(systemName: "gobackward.15")
                        .font(.system(size: 22, weight: .medium))
                        .frame(width: 48, height: 48)
                }
                .buttonStyle(.plain)
                .disabled(!engine.isLoaded)
                .accessibilityLabel("15 Sekunden zurück")

                Button {
                    if engine.isPlaying { engine.pause() } else { engine.play() }
                } label: {
                    Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(ferriteLine.onColor)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 68, height: 68)
                        .background(Circle().fill(accent))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .disabled(!engine.isLoaded)
                .accessibilityLabel(engine.isPlaying ? "Pause" : "Abspielen")
                .accessibilityIdentifier("audioEditorPlayPauseButton")

                Button {
                    engine.seek(by: 15)
                } label: {
                    Image(systemName: "goforward.15")
                        .font(.system(size: 22, weight: .medium))
                        .frame(width: 48, height: 48)
                }
                .buttonStyle(.plain)
                .disabled(!engine.isLoaded)
                .accessibilityLabel("15 Sekunden vor")

                Spacer()

                Button {
                    engine.isBypassed.toggle()
                } label: {
                    VStack(spacing: 1) {
                        Text(verbatim: "A/B")
                            .font(.system(size: 13, weight: .bold))
                        Text(engine.isBypassed ? "Original" : "Bearbeitet")
                            .font(.system(size: 8, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(engine.isBypassed ? Color.black : .primary)
                    .frame(width: 44, height: 44)
                    .background(
                        Circle().fill(engine.isBypassed ? FerriteStatus.warning : FerriteColor.surfaceSunken)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("A/B Vergleich: Original gegen Bearbeitet")
                .accessibilityValue(engine.isBypassed ? "Original" : "Bearbeitet")
            }
        }
    }

    private var selectionChip: some View {
        let tint: Color = selectionMode == .trim ? accent : FerriteStatus.recording
        return HStack(spacing: 6) {
            Image(systemName: selectionMode == .trim ? "arrow.left.and.right" : "scissors")
                .font(.system(size: 10, weight: .bold))
            if isFullSelection {
                Text("Gesamte Aufnahme")
            } else {
                Text(verbatim: "\(AudioTimeFormatting.timestamp(selectionStart)) – \(AudioTimeFormatting.timestamp(selectionEnd))")
                Text(verbatim: "·")
                Text(verbatim: AudioTimeFormatting.timestamp(selectionDuration))
                    .fontWeight(.semibold)
            }
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(isFullSelection ? Color.secondary : tint)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(Capsule().fill(isFullSelection ? FerriteColor.surfaceSunken : tint.opacity(0.16)))
        .animation(.snappy(duration: 0.2), value: isFullSelection)
    }
}

// MARK: - Floating Tool Switcher (thumb zone)

struct AudioEditorToolSwitcher: View {
    @Binding var activeTab: AudioEditorToolTab
    let recipe: AudioEditRecipe

    @Environment(\.designAccent) private var accent
    @Namespace private var selectionNamespace

    var body: some View {
        HStack(spacing: 4) {
            ForEach(AudioEditorToolTab.allCases) { tab in
                let isActive = tab == activeTab
                Button {
                    withAnimation(.snappy(duration: 0.25)) { activeTab = tab }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 18, weight: .semibold))
                            .frame(height: 22)
                            .overlay(alignment: .topTrailing) {
                                if hasEdits(tab) {
                                    Circle()
                                        .fill(accent)
                                        .frame(width: 7, height: 7)
                                        .offset(x: 6, y: -2)
                                }
                            }
                        Text(LocalizedStringKey(tab.rawValue))
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(isActive ? .primary : .secondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background {
                        if isActive {
                            Capsule()
                                .fill(FerriteColor.surfaceSunken)
                                .matchedGeometryEffect(id: "activeTool", in: selectionNamespace)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(LocalizedStringKey(tab.rawValue)))
                .accessibilityAddTraits(isActive ? .isSelected : [])
            }
        }
        .padding(5)
        .floatingPill()
        .sensoryFeedback(.selection, trigger: activeTab)
    }

    private func hasEdits(_ tab: AudioEditorToolTab) -> Bool {
        switch tab {
        case .time:
            return recipe.hasTimeEdits || recipe.fadeInDuration > 0.001 || recipe.fadeOutDuration > 0.001
                || abs(recipe.gainDB) > 0.05 || recipe.normalizeEnabled
        case .eq:
            return recipe.eqBands.contains { abs($0.gainDB) > 0.05 }
        case .filter:
            return recipe.filters.hasActiveFilters
        }
    }
}

// MARK: - Time Edit Panel

struct TimeEditPanel: View {
    @Binding var selectionMode: WaveformSelectionMode
    let selectionStart: TimeInterval
    let selectionEnd: TimeInterval
    let recipe: AudioEditRecipe
    let onTrim: () -> Void
    let onCut: () -> Void
    let onUpdateRecipe: (AudioEditRecipe) -> Void

    @Environment(\.designAccent) private var accent
    @Environment(\.ferriteLine) private var ferriteLine

    private var isFullSelection: Bool {
        selectionStart < 0.01 && abs(selectionEnd - recipe.effectiveDuration) < 0.01
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            selectionSection
            adjustSection
        }
    }

    // One mode switch + one action that matches it (instead of a mode
    // picker and two competing buttons).
    private var selectionSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Auswahlmodus", selection: $selectionMode) {
                ForEach(WaveformSelectionMode.allCases) { mode in
                    Text(LocalizedStringKey(mode.rawValue)).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            Text(selectionMode == .trim
                 ? LocalizedStringKey("Griffe ziehen: Nur der markierte Bereich bleibt erhalten.")
                 : LocalizedStringKey("Griffe ziehen: Der markierte Bereich wird entfernt."))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            Button(action: selectionMode == .trim ? onTrim : onCut) {
                Label {
                    if selectionMode == .trim {
                        Text("Auf Auswahl zuschneiden")
                    } else {
                        Text("Auswahl löschen")
                    }
                } icon: {
                    Image(systemName: selectionMode == .trim ? "crop" : "scissors")
                }
                .font(.body.weight(.semibold))
                .foregroundStyle(selectionMode == .trim ? ferriteLine.onColor : .white)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(selectionMode == .trim ? accent : FerriteStatus.recording)
                )
                .opacity(isFullSelection ? 0.4 : 1)
            }
            .buttonStyle(.plain)
            .disabled(isFullSelection)
            .accessibilityIdentifier(selectionMode == .trim ? "audioEditorTrimButton" : "audioEditorCutButton")
        }
    }

    private var adjustSection: some View {
        EditorControlGroup(title: "Anpassen") {
            EditorSliderRow(
                title: Text("Fade-In"),
                valueText: String(format: "%.1f s", locale: .current, recipe.fadeInDuration),
                value: Binding(
                    get: { recipe.fadeInDuration },
                    set: { newVal in
                        var copy = recipe
                        copy.fadeInDuration = newVal
                        onUpdateRecipe(copy)
                    }
                ),
                range: 0...3.0,
                step: 0.1
            )

            EditorSliderRow(
                title: Text("Fade-Out"),
                valueText: String(format: "%.1f s", locale: .current, recipe.fadeOutDuration),
                value: Binding(
                    get: { recipe.fadeOutDuration },
                    set: { newVal in
                        var copy = recipe
                        copy.fadeOutDuration = newVal
                        onUpdateRecipe(copy)
                    }
                ),
                range: 0...3.0,
                step: 0.1
            )

            EditorSliderRow(
                title: Text("Lautstärke"),
                valueText: String(format: "%+.1f dB", recipe.gainDB),
                value: Binding(
                    get: { Double(recipe.gainDB) },
                    set: { newVal in
                        var copy = recipe
                        copy.gainDB = Float(newVal)
                        onUpdateRecipe(copy)
                    }
                ),
                range: -12...12,
                step: 0.5
            )

            Toggle(isOn: Binding(
                get: { recipe.normalizeEnabled },
                set: { newVal in
                    var copy = recipe
                    copy.normalizeEnabled = newVal
                    onUpdateRecipe(copy)
                }
            )) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Pegel normalisieren")
                        .font(.subheadline)
                    Text(verbatim: "−1 dBFS")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .tint(accent)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }
}

// MARK: - 5-Band EQ Panel

struct EQEditorPanel: View {
    let recipe: AudioEditRecipe
    let onUpdateRecipe: (AudioEditRecipe) -> Void
    @Environment(\.designAccent) private var accent

    private var isFlat: Bool { !recipe.eqBands.contains { abs($0.gainDB) > 0.05 } }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 12) {
                eqResponseCurve
                    .frame(height: 110)
                    .background(FerriteColor.surfaceSunken, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .accessibilityHidden(true)

                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(EQPreset.allCases) { preset in
                            let isSelected = preset.apply(to: recipe.eqBands) == recipe.eqBands
                            Button {
                                var copy = recipe
                                copy.eqBands = preset.apply(to: copy.eqBands)
                                onUpdateRecipe(copy)
                            } label: {
                                Text(LocalizedStringKey(preset.rawValue))
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(isSelected ? FerriteColor.onAccent : .primary)
                                    .padding(.horizontal, 14)
                                    .frame(height: 34)
                                    .background(Capsule().fill(isSelected ? FerriteColor.accent : FerriteColor.surfaceSunken))
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }

            EditorControlGroup(title: "Bänder") {
                ForEach(Array(recipe.eqBands.enumerated()), id: \.element.id) { index, band in
                    EditorSliderRow(
                        title: Text(verbatim: freqLabel(band.frequency)),
                        valueText: String(format: "%+.1f dB", band.gainDB),
                        value: Binding(
                            get: { Double(band.gainDB) },
                            set: { val in
                                var copy = recipe
                                if let idx = copy.eqBands.firstIndex(where: { $0.id == band.id }) {
                                    copy.eqBands[idx].gainDB = Float(val)
                                    onUpdateRecipe(copy)
                                }
                            }
                        ),
                        range: -12...12,
                        step: 0.5,
                        showsDivider: index < recipe.eqBands.count - 1
                    )
                }
            }
        }
    }

    private var eqResponseCurve: some View {
        Canvas { ctx, size in
            let inset: CGFloat = 10
            let plot = CGRect(x: 0, y: inset, width: size.width, height: size.height - inset * 2)
            let midY = plot.midY

            // Decade grid (100 Hz, 1 kHz, 10 kHz) + ±6 dB guides.
            for hz: Float in [100, 1000, 10000] {
                let x = CGFloat(log10f(hz / 20) / 3) * size.width
                var v = Path()
                v.move(to: CGPoint(x: x, y: plot.minY))
                v.addLine(to: CGPoint(x: x, y: plot.maxY))
                ctx.stroke(v, with: .color(.primary.opacity(0.08)), lineWidth: 0.5)
                let label = Text(verbatim: hz >= 1000 ? "\(Int(hz / 1000))k" : "\(Int(hz))")
                    .font(.system(size: 9).monospacedDigit())
                    .foregroundStyle(.secondary)
                ctx.draw(label, at: CGPoint(x: x + 3, y: plot.maxY - 2), anchor: .bottomLeading)
            }
            for db: Float in [-6, 6] {
                let y = midY - CGFloat(db / 18.0) * (plot.height * 0.5)
                var h = Path()
                h.move(to: CGPoint(x: 0, y: y))
                h.addLine(to: CGPoint(x: size.width, y: y))
                ctx.stroke(h, with: .color(.primary.opacity(0.06)), lineWidth: 0.5)
            }
            var zeroLine = Path()
            zeroLine.move(to: CGPoint(x: 0, y: midY))
            zeroLine.addLine(to: CGPoint(x: size.width, y: midY))
            ctx.stroke(zeroLine, with: .color(.primary.opacity(0.18)), style: StrokeStyle(lineWidth: 0.5, dash: [4, 4]))

            let samples = 120
            var curve = Path()
            for i in 0..<samples {
                let frac = Float(i) / Float(samples - 1)
                let hz = 20.0 * powf(1000.0, frac) // 20 Hz .. 20 kHz log sweep
                let db = recipe.frequencyResponseDB(at: hz)
                let x = CGFloat(frac) * size.width
                let y = midY - CGFloat(db / 18.0) * (plot.height * 0.5)
                let clampedY = max(plot.minY, min(plot.maxY, y))
                if i == 0 {
                    curve.move(to: CGPoint(x: x, y: clampedY))
                } else {
                    curve.addLine(to: CGPoint(x: x, y: clampedY))
                }
            }
            if !isFlat {
                var fill = curve
                fill.addLine(to: CGPoint(x: size.width, y: midY))
                fill.addLine(to: CGPoint(x: 0, y: midY))
                fill.closeSubpath()
                ctx.fill(fill, with: .color(accent.opacity(0.14)))
            }
            ctx.stroke(curve, with: .color(accent), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

            // Band nodes.
            for band in recipe.eqBands {
                let frac = CGFloat(log10f(max(20, band.frequency) / 20) / 3)
                let x = frac * size.width
                let y = max(plot.minY, min(plot.maxY, midY - CGFloat(band.gainDB / 18.0) * (plot.height * 0.5)))
                let r: CGFloat = 4
                ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(accent))
            }
        }
    }

    private func freqLabel(_ hz: Float) -> String {
        hz >= 1000 ? String(format: "%g kHz", hz / 1000) : String(format: "%.0f Hz", hz)
    }
}

// MARK: - Filter Panel (HPF, LPF, Notch, Enhance Voice)

struct FilterEditorPanel: View {
    let recipe: AudioEditRecipe
    let onUpdateRecipe: (AudioEditRecipe) -> Void
    @Environment(\.designAccent) private var accent
    @Environment(\.ferriteLine) private var ferriteLine

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            enhanceVoiceCard

            EditorControlGroup(title: "Filter") {
                filterRow(
                    title: "Hochpass",
                    subtitle: "Trittschall & Rumpeln",
                    symbol: "line.diagonal.arrow",
                    isOn: \.highPassEnabled,
                    valueText: "\(Int(recipe.filters.highPassCutoffHz)) Hz"
                ) {
                    cutoffSlider(\.highPassCutoffHz, range: 20...500, step: 5)
                }

                divider

                filterRow(
                    title: "Tiefpass",
                    subtitle: "Zischen & Rauschen",
                    symbol: "line.diagonal",
                    isOn: \.lowPassEnabled,
                    valueText: "\(Int(recipe.filters.lowPassCutoffHz)) Hz"
                ) {
                    cutoffSlider(\.lowPassCutoffHz, range: 1000...20000, step: 100)
                }

                divider

                filterRow(
                    title: "Notch",
                    subtitle: "Netzbrummen",
                    symbol: "bolt.horizontal",
                    isOn: \.notchEnabled,
                    valueText: "\(Int(recipe.filters.notchCenterHz)) Hz"
                ) {
                    VStack(spacing: 10) {
                        HStack(spacing: 8) {
                            ForEach([50, 60, 100, 120], id: \.self) { hz in
                                let isSelected = Int(recipe.filters.notchCenterHz) == hz
                                Button {
                                    update { $0.filters.notchCenterHz = Float(hz) }
                                } label: {
                                    Text(verbatim: "\(hz) Hz")
                                        .font(.caption.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(isSelected ? FerriteColor.onAccent : .primary)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 32)
                                        .background(Capsule().fill(isSelected ? FerriteColor.accent : FerriteColor.background))
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(isSelected ? .isSelected : [])
                            }
                        }
                        cutoffSlider(\.notchCenterHz, range: 20...4000, step: 5)
                    }
                }
            }
        }
        .animation(.snappy(duration: 0.22), value: recipe.filters)
    }

    private var enhanceVoiceCard: some View {
        let isOn = recipe.filters.enhanceVoiceEnabled
        return Button {
            update { $0.filters.enhanceVoiceEnabled.toggle() }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(isOn ? ferriteLine.onColor : accent)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(isOn ? accent : accent.opacity(0.14)))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sprache verbessern")
                        .font(.body.weight(.semibold))
                    Text("Rauschen & Hall reduzieren")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isOn ? accent : .secondary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .padding(14)
            .background(FerriteColor.surfaceSunken, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("audioEditorEnhanceButton")
    }

    private var divider: some View {
        Rectangle()
            .fill(FerriteColor.separator)
            .frame(height: 0.5)
            .padding(.leading, 14)
    }

    @ViewBuilder
    private func filterRow<Detail: View>(
        title: LocalizedStringKey,
        subtitle: LocalizedStringKey,
        symbol: String,
        isOn keyPath: WritableKeyPath<FilterChainSettings, Bool>,
        valueText: String,
        @ViewBuilder detail: () -> Detail
    ) -> some View {
        let isOn = recipe.filters[keyPath: keyPath]
        VStack(spacing: 10) {
            Toggle(isOn: Binding(
                get: { recipe.filters[keyPath: keyPath] },
                set: { val in update { $0.filters[keyPath: keyPath] = val } }
            )) {
                HStack(spacing: 10) {
                    Image(systemName: symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isOn ? accent : .secondary)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(title).font(.subheadline)
                            if isOn {
                                Text(verbatim: valueText)
                                    .font(.subheadline.monospacedDigit().weight(.semibold))
                                    .contentTransition(.numericText())
                            }
                        }
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .tint(accent)

            if isOn {
                detail()
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func cutoffSlider(
        _ keyPath: WritableKeyPath<FilterChainSettings, Float>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        Slider(
            value: Binding(
                get: { Double(recipe.filters[keyPath: keyPath]) },
                set: { val in update { $0.filters[keyPath: keyPath] = Float(val) } }
            ),
            in: range,
            step: step
        )
        .tint(accent)
    }

    private func update(_ mutate: (inout AudioEditRecipe) -> Void) {
        var copy = recipe
        mutate(&copy)
        onUpdateRecipe(copy)
    }
}
