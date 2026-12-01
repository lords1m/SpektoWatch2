import SwiftUI

// MARK: - Recordings Home Live Widget

struct RecordingsHomeWidget: View {
    @Environment(AppServices.self) private var services
    @Environment(\.designAccent) private var accent

    @State private var showRecordingsList = false
    @State private var selectedRecording: Recording?

    private var recordings: [Recording] {
        services.recordingManager.recordings
    }

    private var tint: Color { AudioWidgetType.recordings.glassTint }

    /// Narrow cards get icon-only buttons; tall cards list the next few
    /// recordings under the latest one.
    private struct Layout: Equatable {
        var iconOnlyButtons: Bool
        var listCount: Int

        init(_ s: CGSize, available: Int) {
            iconOnlyButtons = s.width < 190
            // Latest row 44 + button row 36 + spacing; each further row ~38.
            let room = s.height - 44 - 36 - 30
            listCount = max(0, min(available, Int(room / 38)))
        }
    }

    var body: some View {
        GeometryReader { geo in
            let layout = Layout(CGSize(width: geo.size.width - 12, height: geo.size.height - 4),
                                available: max(0, recordings.count - 1))
            content(layout)
                .animation(.widgetReflow, value: layout)
        }
        .sheet(isPresented: $showRecordingsList) {
            RecordingsListView()
                .environment(services)
                .polishedSheetChrome()
        }
        .sheet(item: $selectedRecording) { rec in
            NavigationStack {
                RecordingDetailView(recording: rec)
                    .environment(services)
            }
            .polishedSheetChrome()
        }
    }

    private func recentRow(_ recording: Recording) -> some View {
        Button {
            selectedRecording = recording
        } label: {
            HStack(spacing: 10) {
                Image(systemName: recording.assetKind == .measurement ? "gauge.with.dots.needle.33percent" : "waveform")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint.opacity(0.12)))
                VStack(alignment: .leading, spacing: 0) {
                    Text(recording.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text("\(recording.formattedDate) · \(recording.formattedDuration)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .frame(height: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Glyph (measured level or waveform) plus name and date/duration.
    private func latestSummary(_ latest: Recording) -> some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(tint.opacity(0.15))
                if latest.assetKind == .measurement {
                    VStack(spacing: -2) {
                        Text(latest.laeqFast > -119 ? "\(Int(latest.laeqFast.rounded()))" : "—")
                            .font(.system(size: 16, weight: .bold).monospacedDigit())
                        Text("dB")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .foregroundStyle(tint)
                } else {
                    Image(systemName: "waveform")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(tint)
                }
            }
            .frame(width: 44, height: 44)

            VStack(alignment: .leading, spacing: 2) {
                Text(latest.name)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                Text("\(latest.formattedDate) · \(latest.formattedDuration)")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    private func openButton(_ latest: Recording, iconOnly: Bool) -> some View {
        Button {
            selectedRecording = latest
        } label: {
            Label("Öffnen", systemImage: "play.fill")
                .labelStyle(AdaptiveLabelStyle(iconOnly: iconOnly))
        }
        .buttonStyle(.glassWidget(tint, prominent: true))
        .accessibilityLabel("Öffnen")
    }

    private func allButton(iconOnly: Bool) -> some View {
        Button {
            showRecordingsList = true
        } label: {
            Label("Alle \(recordings.count)", systemImage: "list.bullet")
                .labelStyle(AdaptiveLabelStyle(iconOnly: iconOnly))
        }
        .buttonStyle(.glassWidget(tint))
        .accessibilityLabel("Alle \(recordings.count) Aufnahmen")
    }

    @ViewBuilder
    private func content(_ layout: Layout) -> some View {
        if let latest = recordings.first {
            // Full layout first; when the card is too short for summary,
            // list and a button row, fall back to a single row so the
            // actions are never clipped.
            ViewThatFits(in: .vertical) {
                regularContent(latest, layout)
                compactContent(latest)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
        } else {
            emptyContent
        }
    }

    private func regularContent(_ latest: Recording, _ layout: Layout) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            latestSummary(latest)

            if layout.listCount > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(recordings.dropFirst().prefix(layout.listCount)) { recording in
                        recentRow(recording)
                            .transition(.widgetElement)
                    }
                }
            }

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                openButton(latest, iconOnly: layout.iconOnlyButtons)
                allButton(iconOnly: layout.iconOnlyButtons)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// One row: summary on the left, icon-only actions on the right.
    private func compactContent(_ latest: Recording) -> some View {
        HStack(spacing: 8) {
            latestSummary(latest)
            openButton(latest, iconOnly: true).frame(width: 44)
            allButton(iconOnly: true).frame(width: 44)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var emptyContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                Image(systemName: "waveform.badge.mic")
                    .font(.system(size: 20, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(tint)
                Text("Noch keine Aufnahmen")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            Spacer(minLength: 0)
            Button("Liste öffnen") { showRecordingsList = true }
                .buttonStyle(.glassWidget(tint))
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Title and icon, or the icon alone in a narrow widget; the switch
/// cross-fades instead of truncating the title mid-word.
struct AdaptiveLabelStyle: LabelStyle {
    var iconOnly: Bool

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon
            if !iconOnly {
                configuration.title
                    .transition(.opacity)
            }
        }
    }
}

// MARK: - Settings Quick Live Widget

struct SettingsQuickWidget: View {
    var audioEngine: AudioEngine
    @Environment(AppServices.self) private var services
    @Environment(\.designAccent) private var accent

    @State private var showSettings = false
    @State private var selectedSource: MicrophoneSource = .iPhone
    @State private var watchGain: Float = 1.0

    private var activeSourceLabel: String {
        audioEngine.activeMicrophoneSource == .appleWatch ? "Apple Watch" : "iPhone"
    }

    var body: some View {
        GeometryReader { geo in
            // Narrow: calibration on its own line, short segment titles.
            let narrow = geo.size.width < 230
            // Tall: the current measurement setup as a short status list.
            let showsStatus = geo.size.height >= 210 && geo.size.width >= 200
            content(narrow: narrow, showsStatus: showsStatus)
                .animation(.widgetReflow, value: narrow)
                .animation(.widgetReflow, value: showsStatus)
        }
        .sheet(isPresented: $showSettings) {
            SettingsRootView(
                selectedMicrophoneSource: $selectedSource,
                watchGain: $watchGain,
                audioEngine: audioEngine
            )
            .environment(services)
            .polishedSheetChrome()
        }
    }

    private var calibrationText: some View {
        Text(String(format: "Kal. %+.1f dB", audioEngine.calibrationOffset))
            .font(.system(size: 12, weight: .medium).monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    private func statusRow(_ label: LocalizedStringKey, _ value: String, symbol: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 20)
            Text(label)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 6)
            Text(value)
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .frame(minHeight: 28)
    }

    private func content(narrow: Bool, showsStatus: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                GlassChip(
                    text: activeSourceLabel,
                    symbol: audioEngine.activeMicrophoneSource == .appleWatch ? "applewatch" : "iphone",
                    tint: .primary
                )
                Spacer(minLength: 4)
                if !narrow && !showsStatus {
                    calibrationText.transition(.widgetElement)
                }
            }
            if narrow && !showsStatus {
                calibrationText.transition(.widgetElement)
            }

            if showsStatus {
                VStack(spacing: 2) {
                    statusRow("Mikrofon", activeSourceLabel, symbol: "mic.fill")
                    statusRow("Kalibrierung", String(format: "%+.1f dB", audioEngine.calibrationOffset), symbol: "tuningfork")
                    statusRow("Bewertung", "dB(\(audioEngine.frequencyWeighting.rawValue))", symbol: "waveform.path")
                    statusRow("Zeit", audioEngine.timeWeighting.rawValue, symbol: "timer")
                }
                .padding(.vertical, 4)
                .transition(.widgetElement)
            }

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                Picker("Bewertung", selection: Binding(
                    get: { audioEngine.frequencyWeighting },
                    set: { audioEngine.setFrequencyWeighting($0) }
                )) {
                    ForEach(FrequencyWeighting.allCases, id: \.self) { w in
                        Text(narrow ? w.rawValue : "dB(\(w.rawValue))").tag(w)
                    }
                }
                .pickerStyle(.segmented)

                Button {
                    selectedSource = audioEngine.activeMicrophoneSource ?? .iPhone
                    watchGain = UserDefaults.standard.object(forKey: PersistenceKeys.Watch.gain) as? Float ?? 1.0
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 44, height: 36)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Einstellungen öffnen")
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
