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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let latest = recordings.first {
                HStack(spacing: 10) {
                    // Leading glyph: the measured level for measurements,
                    // a waveform for plain audio.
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
                            .truncationMode(.middle)
                        Text("\(latest.formattedDate) · \(latest.formattedDuration)")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }

                Spacer(minLength: 0)

                HStack(spacing: 8) {
                    Button {
                        selectedRecording = latest
                    } label: {
                        ViewThatFits(in: .horizontal) {
                            Label("Öffnen", systemImage: "play.fill")
                            Image(systemName: "play.fill")
                        }
                    }
                    .buttonStyle(.glassWidget(tint, prominent: true))
                    .accessibilityLabel("Öffnen")

                    Button {
                        showRecordingsList = true
                    } label: {
                        ViewThatFits(in: .horizontal) {
                            Label("Alle \(recordings.count)", systemImage: "list.bullet")
                            Image(systemName: "list.bullet")
                        }
                    }
                    .buttonStyle(.glassWidget(tint))
                    .accessibilityLabel("Alle \(recordings.count)")
                }
            } else {
                Spacer(minLength: 0)
                VStack(spacing: 8) {
                    Image(systemName: "waveform.badge.mic")
                        .font(.system(size: 20, weight: .semibold))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(tint)
                        .frame(width: 44, height: 44)
                        .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    Text("Noch keine Aufnahmen")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
                Button("Liste öffnen") { showRecordingsList = true }
                    .buttonStyle(.glassWidget(tint))
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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

    private var sourceAndCalibration: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                sourceChip
                Spacer(minLength: 4)
                calibrationLabel
            }
            VStack(alignment: .leading, spacing: 6) {
                sourceChip
                calibrationLabel
            }
        }
    }

    private var sourceChip: some View {
        GlassChip(
            text: activeSourceLabel,
            symbol: audioEngine.activeMicrophoneSource == .appleWatch ? "applewatch" : "iphone",
            tint: .primary
        )
    }

    private var calibrationLabel: some View {
        Text(String(format: "Kal. %+.1f dB", audioEngine.calibrationOffset))
            .font(.system(size: 12, weight: .medium).monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            sourceAndCalibration

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                Picker("Bewertung", selection: Binding(
                    get: { audioEngine.frequencyWeighting },
                    set: { audioEngine.setFrequencyWeighting($0) }
                )) {
                    ForEach(FrequencyWeighting.allCases, id: \.self) { w in
                        Text(w.rawValue)
                            .accessibilityLabel("dB(\(w.rawValue))")
                            .tag(w)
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
}
