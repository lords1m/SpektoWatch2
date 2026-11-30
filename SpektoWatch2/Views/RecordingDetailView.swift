import SwiftUI
import AVFoundation
import Accelerate
import PhotosUI
import OSLog

struct RecordingDetailView: View {
    enum DetailTab: String, Identifiable {
        case overview = "Details"
        case analysis = "Analyse"

        var id: String { rawValue }

        static let allCases: [DetailTab] = [.overview, .analysis]
    }

    private enum ExportKind: String {
        case csv = "CSV"
        case pdf = "PDF"
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(AppServices.self) private var services
    // Main shared AudioEngine — used for playback via PlaybackAnalyzer.
    // The second @StateObject vizAudioEngine was removed: constructing a new
    // AudioEngine per detail view allocated a full second DSP pipeline including
    // WatchConnectivityManager, BandstopFilterManager, and all @Published state.
    private var audioEngine: AudioEngine? { services.audioEngine }

    @State private var recording: Recording
    @State private var selectedTab: DetailTab = .overview
    /// User's global colormap preference (shared with the live spectrogram via
    /// the Design tweaks). Mapped to the Metal `ColormapType` raw value below so
    /// the playback spectrogram matches what the user sees live, instead of the
    /// previous hardcoded `0` (Turbo).
    @AppStorage("design.colormap") private var designColormap: String = Colormap.viridis.rawValue
    @AppStorage("recording.waterfallSpectrumMode") private var waterfallSpectrumModeRawValue: String = WaterfallSpectrumMode.continuous.rawValue
    @State private var audioPlayer = AudioPlayerManager()
    @State private var playbackAnalyzer = PlaybackAnalyzer()
    @State private var playbackFFTConfig = FFTConfiguration()

    @State private var isDraggingSlider = false
    /// Owns the stored-measurement spectrogram pipeline (loading, weighting,
    /// resolution promotion, level-of-detail tiles). Extracted from this view so
    /// the heavy DSP/model work no longer re-renders with the playhead.
    @State private var spectrogramModel = RecordingSpectrogramModel()
    @State private var spectrogramExportTask: Task<Void, Never>?
    @State private var selectedMetrics: Set<String> = []
    @State private var analysisStartTime: TimeInterval = 0
    @State private var analysisEndTime: TimeInterval = 0
    /// Cached result of `provider.rows(in:step:)` for the current analysis
    /// range. `rows(in:)` iterates the entire stored frame array, and the
    /// metrics table sits inside the same body that re-renders ~30×/s during
    /// playback (the playhead binding). Recomputing it per render pegged the
    /// CPU on long recordings, so we recompute only when the range actually
    /// changes (see `refreshMetricTableRows`).
    @State private var cachedMetricRows: [StoredMetricRow] = []
    @State private var playbackWidgets: [WidgetConfiguration] = []
    @State private var playbackWeighting: FrequencyWeighting = .z
    @State private var waterfallController = WaterfallPlaybackController()

    @State private var showShareSheet = false
    @State private var shareItems: [Any] = []
    @State private var exportTask: Task<Void, Never>?
    @State private var activeExportKind: ExportKind?
    @State private var exportAlertTitle = "Export fehlgeschlagen"
    @State private var isExportingSpectrogram = false
    @State private var isExportingWaterfall = false
    @State private var waterfallExportTask: Task<Void, Never>?
    @State private var spectrogramExportError: String?
    @State private var showSpectrogramExportError = false
    @State private var autoFitToastText: String?
    @State private var autoFitToastTask: Task<Void, Never>?
    @State private var showAudioEditor = false
    @State private var showExportOptions = false
    /// Format picked in the export sheet; started once the sheet has
    /// dismissed so the share sheet can present.
    @State private var pendingExportFormat: RecordingExportFormat?

    private var hasMeasurementMetadata: Bool {
        recording.assetKind == .measurement
    }

    private var visibleTabs: [DetailTab] {
        hasMeasurementMetadata ? DetailTab.allCases : [.overview]
    }

    init(recording: Recording) {
        _recording = State(initialValue: recording)
    }

    var body: some View {
        // No NavigationView/NavigationStack here: this view is always pushed
        // onto the recordings list's stack, so the title and toolbar attach to
        // the parent bar. Wrapping it again nested two navigation containers.
        VStack(spacing: 12) {
            if hasMeasurementMetadata {
                Picker("Tab", selection: $selectedTab) {
                    ForEach(visibleTabs) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
            }

            Group {
                switch selectedTab {
                case .overview:
                    overviewTab
                case .analysis:
                    if hasMeasurementMetadata {
                        analysisTab
                    } else {
                        overviewTab
                    }
                }
            }
            .background(GlassBackground())
            .navigationTitle(recording.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        audioPlayer.pause()
                        showAudioEditor = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .disabled(!audioPlayer.isLoaded)
                    .accessibilityLabel("Audio bearbeiten & konvertieren")

                    Button {
                        showExportOptions = true
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .disabled(isAnyExportRunning)
                    .accessibilityLabel("Exportieren")
                    .accessibilityIdentifier("recordingDetailExportButton")
                }
            }
        }
        .sheet(isPresented: $showShareSheet) {
            ActivityView(activityItems: shareItems)
        }
        .sheet(isPresented: $showExportOptions, onDismiss: runPendingExport) {
            RecordingExportOptionsSheet(
                recordingName: recording.name,
                options: exportOptions
            ) { format in
                pendingExportFormat = format
                showExportOptions = false
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .fullScreenCover(isPresented: $showAudioEditor) {
            AudioEditorView(source: services.recordingManager.audioAsset(for: recording)) { updated in
                recording = updated
                let updatedURL = services.recordingManager.url(for: updated)
                _ = audioPlayer.loadAudio(url: updatedURL)
                if updated.assetKind == .measurement {
                    spectrogramModel.load(
                        measurementURL: services.recordingManager.measurementURL(for: updated),
                        audioURL: updatedURL,
                        calibrationOffset: updated.calibrationOffset,
                        fftBlockSize: updated.fftBlockSize,
                        fallbackSampleRate: updated.sampleRate,
                        weighting: playbackWeighting
                    )
                } else {
                    playbackAnalyzer.stop()
                    audioPlayer.onAudioSamples = nil
                    spectrogramModel.cancel()
                    selectedTab = .overview
                }
            }
            .environment(services)
        }
        .alert(exportAlertTitle, isPresented: $showSpectrogramExportError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(spectrogramExportError ?? "Unbekannter Fehler")
        }
        // Non-blocking progress (Otter-style): the recording stays usable
        // while an export runs, and every export kind can be cancelled.
        .overlay(alignment: .top) {
            if let progress = exportProgress {
                ExportProgressBanner(title: progress.title, cancel: progress.cancel)
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.25), value: exportProgress?.title)
        .onAppear {
            reloadRecordingState()
            let audioURL = services.recordingManager.url(for: recording)
            if !audioPlayer.loadAudio(url: audioURL) {
                showExportError(
                    title: "Wiedergabe nicht möglich",
                    message: "Die Audiodatei dieser Aufnahme konnte nicht geladen werden. Sie ist möglicherweise beschädigt oder wurde verschoben."
                )
            }

            // PlaybackAnalyzer suspends the live mic engine and routes
            // playback samples through the shared pipeline.
            if hasMeasurementMetadata {
                if let audioEngine {
                    playbackAnalyzer.start(engine: audioEngine, recording: recording)
                }
                let analyzerRef = playbackAnalyzer
                audioPlayer.onAudioSamples = { [weak analyzerRef] samples, sampleRate in
                    analyzerRef?.processSamples(samples, sampleRate: sampleRate)
                }
            }
            if let weighting = FrequencyWeighting(rawValue: recording.frequencyWeighting) {
                playbackWeighting = weighting
            }
            if let blockSize = FFTBlockSize(rawValue: recording.fftBlockSize) {
                playbackFFTConfig.blockSize = blockSize
            }
            analysisEndTime = max(audioPlayer.duration, recording.duration)
            if let savedMode = WaterfallSpectrumMode(rawValue: waterfallSpectrumModeRawValue) {
                waterfallController.display.spectrumMode = savedMode
            }
            if hasMeasurementMetadata {
                loadPlaybackWidgets()
                configureSpectrogramModel()
                spectrogramModel.load(
                    measurementURL: services.recordingManager.measurementURL(for: recording),
                    audioURL: audioURL,
                    calibrationOffset: recording.calibrationOffset,
                    fftBlockSize: recording.fftBlockSize,
                    fallbackSampleRate: recording.sampleRate,
                    weighting: playbackWeighting
                )
            }
        }
        .onDisappear {
            audioPlayer.stop()
            // Restore main engine settings and resume live mic capture.
            playbackAnalyzer.stop()
            spectrogramModel.cancel()
            autoFitToastTask?.cancel()
            autoFitToastTask = nil
            waterfallController.cancel()
            spectrogramExportTask?.cancel()
            spectrogramExportTask = nil
            waterfallExportTask?.cancel()
            waterfallExportTask = nil
            isExportingWaterfall = false
            exportTask?.cancel()
            exportTask = nil
            activeExportKind = nil
        }
        .onChange(of: playbackWeighting) { _, newValue in
            spectrogramModel.applyWeighting(newValue)
        }
        .onChange(of: spectrogramModel.version) { _, _ in
            refreshWaterfallPlayback()
        }
        .onChange(of: spectrogramModel.axis) { _, _ in
            refreshWaterfallPlayback()
        }
        .onChange(of: audioPlayer.duration) { _, _ in
            refreshWaterfallPlayback()
        }
        .onChange(of: audioPlayer.currentTime) { _, time in
            spectrogramModel.scrub(to: time)
        }
        .onChange(of: waterfallController.display.spectrumMode) { _, newMode in
            waterfallSpectrumModeRawValue = newMode.rawValue
        }
    }

    private var overviewTab: some View {
        ScrollView {
            VStack(spacing: 20) {
                RecordingHeaderCard(name: recording.name, formattedDate: recording.formattedDate)
                audioPlayerCard
                if hasMeasurementMetadata {
                    playbackWidgetsCard
                    RecordingStatisticsCard(
                        laeqFast: recording.laeqFast,
                        peakLevel: recording.peakLevel,
                        minLevel: recording.minLevel,
                        formattedDuration: recording.formattedDuration
                    )
                    RecordingConfigurationCard(
                        timeWeighting: recording.timeWeighting,
                        frequencyWeighting: recording.frequencyWeighting,
                        sampleRate: recording.sampleRate,
                        fftBlockSize: recording.fftBlockSize,
                        calibrationOffset: recording.calibrationOffset
                    )
                }
                RecordingNotesCard(text: $recording.description) {
                    services.recordingManager.updateRecording(recording)
                }
                RecordingPhotosCard(
                    photoFileNames: recording.photoFileNames,
                    photoURL: { services.recordingManager.getPhotoURL(fileName: $0) },
                    onDelete: { fileName in
                        services.recordingManager.deletePhoto(fileName: fileName)
                        recording.photoFileNames.removeAll { $0 == fileName }
                        services.recordingManager.updateRecording(recording)
                    },
                    onAdd: { imageData in
                        guard let data = imageData else { return }
                        if let fileName = try? services.recordingManager.savePhoto(data, recordingID: recording.id) {
                            recording.photoFileNames.append(fileName)
                            services.recordingManager.updateRecording(recording)
                        }
                    }
                )
                overviewExportCard
            }
            .padding()
        }
    }

    private var overviewExportCard: some View {
        HStack(spacing: 10) {
            ExportActionButton(
                title: "Bearbeiten",
                systemImage: "slider.horizontal.3",
                isDisabled: !audioPlayer.isLoaded,
                disabledHint: "Audiodatei fehlt"
            ) {
                audioPlayer.pause()
                showAudioEditor = true
            }

            ExportActionButton(
                title: "Exportieren…",
                systemImage: "square.and.arrow.up",
                isLoading: isAnyExportRunning
            ) { showExportOptions = true }
        }
    }

    private var spectralFallbackBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "waveform.badge.exclamationmark")
                .foregroundStyle(FerriteStatus.warning)
            Text("In der Messdatei sind keine Terzband-Spektren gespeichert (z. B. ältere Watch-Aufnahme). Wasserfall und Frequenzansicht nutzen eine Neuberechnung aus der Audiodatei.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding()
        .glassCard(cornerRadius: 14)
    }

    private var analysisTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if spectrogramModel.usesAudioSpectralFallback {
                    spectralFallbackBanner
                }
                if let provider = spectrogramModel.provider {
                    analysisRangeCard(duration: provider.duration)
                    metricSelectionCard(metricKeys: provider.metricKeys)
                    lineHistoryCard(values: provider.levelHistory)
                    metricsTableCard(provider: provider)
                    exportCard
                } else {
                    Text("Keine .spekto-Messdaten vorhanden. Für tiefe Analyse bitte Messdatenaufzeichnung aktivieren.")
                        .foregroundStyle(.secondary)
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .glassCard(cornerRadius: 14)
                }
            }
            .padding()
        }
    }

    private var waterfallTab: some View {
        ScrollView {
            RecordingWaterfallSection(
                controller: waterfallController,
                playbackWeighting: $playbackWeighting,
                isLoadingSpectrogram: spectrogramModel.isLoading,
                isPromotingResolution: spectrogramModel.isPromotingResolution,
                spectrogramHistoryEmpty: spectrogramModel.history.isEmpty,
                usesAudioSpectralFallback: spectrogramModel.usesAudioSpectralFallback,
                highlightedTime: isDraggingSlider ? audioPlayer.scrubTime : audioPlayer.currentTime,
                autoFitToastText: autoFitToastText,
                onDisplaySettingsChanged: refreshWaterfallPlayback,
                onAutoFitDBRange: autoFitWaterfallDBRange
            )
            .padding()
        }
    }

    // MARK: - Cards

    /// Maps the design-token `Colormap` (viridis/inferno/magma) to the Metal
    /// `ColormapType` raw value the spectrogram views expect. Falls back to
    /// viridis (2) for any unknown stored value.
    private var playbackColormapType: Int {
        DesignColormap.metalRawValue(from: designColormap)
    }

    private var audioPlayerCard: some View {
        VStack(spacing: 16) {
            if hasMeasurementMetadata {
                playbackWeightingPicker
                if !spectrogramModel.history.isEmpty {
                    NavigableSpectrogramView(
                        magnitudeHistory: spectrogramModel.history,
                        dataVersion: spectrogramModel.version,
                        duration: max(audioPlayer.duration, recording.duration),
                        currentTime: isDraggingSlider ? audioPlayer.scrubTime : audioPlayer.currentTime,
                        colormapType: playbackColormapType,
                        sampleRate: Float(recording.sampleRate),
                        calibrationOffset: recording.calibrationOffset,
                        axisKind: spectrogramModel.axis,
                        markers: recording.markers ?? [],
                        onSeek: { time in
                            audioPlayer.scrubTime = time
                            audioPlayer.seek(to: time)
                        },
                        detailTileLoader: spectrogramModel.makeDetailTileLoader()
                    )
                } else if spectrogramModel.isLoading {
                    ZStack {
                        Color.black
                        ProgressView("Spektrogramm wird berechnet...")
                            .tint(.white)
                            .foregroundStyle(.white)
                    }
                    .frame(height: 280)
                    .clipShape(.rect(cornerRadius: 12))
                } else {
                    ZStack {
                        Color.black
                        Text("Spektrogramm nicht verfügbar")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(height: 280)
                    .clipShape(.rect(cornerRadius: 12))
                }
            } else {
                ZStack {
                    Color.black
                    Text("Audiodatei ohne Messdaten")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(height: 120)
                .clipShape(.rect(cornerRadius: 12))
            }

            if let provider = spectrogramModel.provider,
               let level = provider.currentSpectrogramData?.broadbandLevel,
               spectrogramModel.hasMeasurementData {
                Text(String(format: "Pegel bei %.1f s: %.1f dB", audioPlayer.currentTime, level))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 20) {
                Button(action: { audioPlayer.seek(by: -5) }) {
                    Image(systemName: "gobackward.5").font(.title2)
                }
                .disabled(!audioPlayer.isLoaded)
                .accessibilityLabel("5 Sekunden zurück")

                Button(action: togglePlayback) {
                    Image(systemName: audioPlayer.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 58))
                }
                .disabled(!audioPlayer.isLoaded)
                .accessibilityLabel(audioPlayer.isPlaying ? "Wiedergabe pausieren" : "Wiedergabe starten")

                Button(action: { audioPlayer.seek(by: 5) }) {
                    Image(systemName: "goforward.5").font(.title2)
                }
                .disabled(!audioPlayer.isLoaded)
                .accessibilityLabel("5 Sekunden vor")
            }
            .foregroundStyle(FerriteColor.label)

            Button {
                addMarkerAtCurrentTime()
            } label: {
                Label("Marker setzen", systemImage: "bookmark.fill")
            }
            .buttonStyle(.borderedProminent)
            .disabled(!audioPlayer.isLoaded)

            VStack(spacing: 4) {
                Slider(
                    value: Binding(
                        get: { isDraggingSlider ? audioPlayer.scrubTime : audioPlayer.currentTime },
                        set: {
                            audioPlayer.scrubTime = $0
                            audioPlayer.seek(to: $0)
                        }
                    ),
                    in: 0...max(audioPlayer.duration, 0.1),
                    onEditingChanged: { editing in
                        isDraggingSlider = editing
                        if editing { audioPlayer.beginScrubbing() } else { audioPlayer.endScrubbing() }
                    }
                )
                .disabled(!audioPlayer.isLoaded)

                HStack {
                    Text(formatTime(isDraggingSlider ? audioPlayer.scrubTime : audioPlayer.currentTime))
                        .font(.caption)
                        .monospacedDigit()
                    Spacer()
                    Text(formatTime(max(audioPlayer.duration, recording.duration)))
                        .font(.caption)
                        .monospacedDigit()
                }
                .foregroundStyle(.secondary)
            }
        }
        .padding()
        .glassCard(cornerRadius: 14)
    }

    private var playbackWeightingPicker: some View {
        HStack(spacing: 8) {
            Text("Frequenzbewertung")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Picker("Frequenzbewertung", selection: $playbackWeighting) {
                ForEach(FrequencyWeighting.allCases, id: \.self) { weighting in
                    Text(weighting.rawValue).tag(weighting)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 160)
            if spectrogramModel.isPromotingResolution {
                ProgressView()
                    .scaleEffect(0.7)
            }
        }
        .padding(.horizontal, 6)
    }

    @ViewBuilder
    private var playbackWidgetsCard: some View {
        let widgets = playbackWidgets.filter { $0.type != .spectrogram }
        if !widgets.isEmpty, let audioEngine {
            VStack(alignment: .leading, spacing: 12) {
                Text("Widgets")
                    .font(.headline)
                ForEach(widgets) { widget in
                    WidgetCardView(
                        widget: widget,
                        audioEngine: audioEngine,
                        fftConfig: playbackFFTConfig,
                        isEditMode: false,
                        columnWidth: 160,
                        onDelete: {},
                        onResize: { _ in },
                        onUpdateSettings: { _ in }
                    )
                }
            }
            .padding()
            .glassCard(cornerRadius: 14)
        }
    }

    private func analysisRangeCard(duration: TimeInterval) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Zeitraum")
                .font(.headline)

            Text("Start: \(formatTime(analysisStartTime))")
                .font(.caption)
            Slider(value: $analysisStartTime, in: 0...max(duration, 0.1))
                .onChange(of: analysisStartTime) { _, newValue in
                    if newValue > analysisEndTime {
                        analysisEndTime = newValue
                    }
                    refreshMetricTableRows()
                }

            Text("Ende: \(formatTime(analysisEndTime))")
                .font(.caption)
            Slider(value: $analysisEndTime, in: 0...max(duration, 0.1))
                .onChange(of: analysisEndTime) { _, newValue in
                    if newValue < analysisStartTime {
                        analysisStartTime = newValue
                    }
                    refreshMetricTableRows()
                }
        }
        .padding()
        .glassCard(cornerRadius: 14)
    }

    private func metricSelectionCard(metricKeys: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Metrik-Spalten")
                .font(.headline)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 8)], spacing: 8) {
                ForEach(metricKeys, id: \.self) { key in
                    Button {
                        if selectedMetrics.contains(key) {
                            selectedMetrics.remove(key)
                        } else {
                            selectedMetrics.insert(key)
                        }
                    } label: {
                        let isOn = selectedMetrics.contains(key)
                        Text(key)
                            .font(.caption.weight(isOn ? .bold : .regular))
                            .foregroundStyle(isOn ? FerriteColor.onAccent : FerriteColor.label)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity)
                            .background(isOn ? FerriteColor.accent : FerriteColor.surfaceSunken,
                                        in: RoundedRectangle(cornerRadius: FerriteRadius.tile, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: FerriteRadius.tile, style: .continuous)
                                .strokeBorder(FerriteColor.label, lineWidth: FerriteStroke.hairline))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding()
        .glassCard(cornerRadius: 14)
    }

    private func lineHistoryCard(values: [Float]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Pegelverlauf")
                .font(.headline)
            MiniLineChart(values: values)
                .frame(height: 130)
        }
        .padding()
        .glassCard(cornerRadius: 14)
    }

    /// Recomputes `cachedMetricRows` for the current analysis range. Called when
    /// the range changes or a provider becomes available — never from `body`.
    private func refreshMetricTableRows() {
        guard let provider = spectrogramModel.provider else {
            cachedMetricRows = []
            return
        }
        cachedMetricRows = provider.rows(in: analysisStartTime...analysisEndTime, step: 4)
    }

    private func metricsTableCard(provider: StoredDataProvider) -> some View {
        let effectiveMetrics = selectedMetrics.isEmpty ? Set(provider.metricKeys.prefix(6)) : selectedMetrics
        let orderedMetrics = Array(effectiveMetrics).sorted()
        let rows = cachedMetricRows
        let timeColumnWidth: CGFloat = 72
        let metricColumnWidth: CGFloat = 84
        let spacing: CGFloat = 12
        let tableMinWidth = timeColumnWidth + CGFloat(orderedMetrics.count) * metricColumnWidth + CGFloat(orderedMetrics.count + 1) * spacing

        return VStack(alignment: .leading, spacing: 10) {
            Text("Messwerttabelle")
                .font(.headline)

            ScrollView([.horizontal, .vertical]) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: spacing) {
                        Text("t [s]").bold().frame(width: timeColumnWidth, alignment: .leading)
                        ForEach(orderedMetrics, id: \.self) { metric in
                            Text(metric).bold().frame(width: metricColumnWidth, alignment: .leading)
                        }
                    }
                    .font(.caption)

                    Divider()

                    ForEach(rows.prefix(250)) { row in
                        HStack(spacing: spacing) {
                            Text(String(format: "%.2f", locale: .current, row.time))
                                .frame(width: timeColumnWidth, alignment: .leading)
                            ForEach(orderedMetrics, id: \.self) { metric in
                                Text(String(format: "%.1f", locale: .current, row.values[metric] ?? -120))
                                    .frame(width: metricColumnWidth, alignment: .leading)
                            }
                        }
                        .font(.caption2.monospacedDigit())
                    }
                }
                .frame(minWidth: tableMinWidth, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
            .frame(maxWidth: .infinity, minHeight: 220, maxHeight: 260, alignment: .topLeading)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.primary.opacity(0.45), lineWidth: 0.8)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .padding()
        .glassCard(cornerRadius: 14)
    }

    /// The analysis tab keeps one contextual export: CSV honours the metric
    /// selection made above. Everything else lives in the export sheet.
    private var exportCard: some View {
        ExportActionButton(
            title: selectedMetrics.isEmpty ? "Alle Kennwerte als CSV exportieren" : "Auswahl als CSV exportieren",
            systemImage: "tablecells",
            isLoading: activeExportKind == .csv,
            isDisabled: activeExportKind != nil
        ) { createCSVExport() }
    }

    // MARK: - Export options

    private var isAnyExportRunning: Bool {
        activeExportKind != nil || isExportingSpectrogram || isExportingWaterfall
    }

    private var exportOptions: [RecordingExportOption] {
        let hasMeasurement = spectrogramModel.hasMeasurementData
        var options: [RecordingExportOption] = [
            RecordingExportOption(
                format: .audio,
                fileType: services.recordingManager.url(for: recording).pathExtension.uppercased(),
                unavailableReason: audioPlayer.isLoaded ? nil : "Audiodatei fehlt"
            )
        ]
        if hasMeasurementMetadata {
            options.append(RecordingExportOption(format: .pdf, fileType: "PDF", unavailableReason: nil))
            options.append(RecordingExportOption(
                format: .spectrogram,
                fileType: "PNG",
                unavailableReason: (spectrogramModel.history.isEmpty && !audioPlayer.isLoaded) ? "Keine Daten" : nil
            ))
            options.append(RecordingExportOption(
                format: .csv,
                fileType: "CSV",
                unavailableReason: hasMeasurement ? nil : "Keine Messdaten"
            ))
            options.append(RecordingExportOption(
                format: .measurementData,
                fileType: "SPEKTO",
                unavailableReason: hasMeasurement ? nil : "Keine Messdaten"
            ))
        }
        return options
    }

    private func runPendingExport() {
        guard let format = pendingExportFormat else { return }
        pendingExportFormat = nil
        switch format {
        case .audio:
            shareItems = [services.recordingManager.url(for: recording)]
            showShareSheet = true
        case .pdf:
            createPDFReport()
        case .csv:
            createCSVExport()
        case .spectrogram:
            exportSpectrogramImage()
        case .measurementData:
            shareRawMeasurementData()
        }
    }

    private var exportProgress: (title: String, cancel: () -> Void)? {
        if let activeExportKind {
            return (String(localized: "\(activeExportKind.rawValue) wird erstellt…"), cancelActiveExport)
        }
        if isExportingSpectrogram {
            return (String(localized: "Spektrogramm wird exportiert…"), {
                spectrogramExportTask?.cancel()
                spectrogramExportTask = nil
                isExportingSpectrogram = false
            })
        }
        if isExportingWaterfall {
            return (String(localized: "Wasserfall wird exportiert…"), {
                waterfallExportTask?.cancel()
                waterfallExportTask = nil
                isExportingWaterfall = false
            })
        }
        return nil
    }

    // MARK: - Actions

    private func togglePlayback() {
        if audioPlayer.isPlaying {
            audioPlayer.pause()
            spectrogramModel.providerPause()
        } else {
            audioPlayer.play()
            spectrogramModel.providerPlay()
        }
    }

    private func addMarkerAtCurrentTime() {
        var markers = recording.markers ?? []
        let marker = MeasurementMarker(
            time: audioPlayer.currentTime,
            title: "Marker \(markers.count + 1)"
        )
        markers.append(marker)
        markers.sort { $0.time < $1.time }
        recording.markers = markers
        services.recordingManager.updateRecording(recording)
    }

    private func loadPlaybackWidgets() {
        guard let data = recording.widgetConfigurations else {
            playbackWidgets = []
            return
        }
        do {
            let decoded = try JSONDecoder().decode([LossyWidgetElement].self, from: data)
                .compactMap(\.widget)
            playbackWidgets = decoded.map { widget in
                var normalized = widget
                if normalized.type == .octaveBands {
                    normalized.type = .frequencyDisplay
                    if normalized.settings["frequencyBands"] == nil {
                        normalized.settings["frequencyBands"] = "terz"
                    }
                }
                return normalized
            }
        } catch {
            Logger.ui.error("Failed to decode widget configurations: \(error.localizedDescription)")
            playbackWidgets = []
        }
    }

    /// Wires the spectrogram model's callbacks back into view-owned state
    /// (spectral-availability flag persistence and analysis defaults).
    private func configureSpectrogramModel() {
        spectrogramModel.onSpectralFlagResolved = { spectralOK in
            persistSpectralFlagIfNeeded(spectralOK)
        }
        spectrogramModel.onMeasurementDataReady = { provider in
            if selectedMetrics.isEmpty {
                selectedMetrics = Set(provider.metricKeys.prefix(6))
            }
            analysisEndTime = max(analysisEndTime, provider.duration)
            refreshMetricTableRows()
        }
    }

    private func persistSpectralFlagIfNeeded(_ spectralOK: Bool) {
        guard recording.spectralDataAvailable != spectralOK else { return }
        var updated = recording
        updated.spectralDataAvailable = spectralOK
        recording = updated
        services.recordingManager.updateRecording(updated)
    }

    private func createCSVExport() {
        guard activeExportKind == nil else { return }
        guard let measurementURL = services.recordingManager.measurementURL(for: recording) else {
            showExportError(title: "Export fehlgeschlagen", message: "Keine Messdaten vorhanden.")
            return
        }

        let recordingID = recording.id.uuidString
        let selectedMetricsSnapshot = selectedMetrics
        activeExportKind = .csv
        exportTask = Task.detached(priority: .userInitiated) {
            do {
                let reader = try MeasurementDataReader(fileURL: measurementURL)
                let outputURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(recordingID)_analyse.csv")
                let metrics = selectedMetricsSnapshot.isEmpty
                    ? reader.header.metricKeys
                    : reader.header.metricKeys.filter { selectedMetricsSnapshot.contains($0) }
                try CSVExporter().export(reader: reader, to: outputURL, selectedMetrics: metrics, includeThirdOctaves: true)
                try Task.checkCancellation()
                await MainActor.run {
                    finishSuccessfulExport(outputURL)
                }
            } catch is CancellationError {
                await MainActor.run {
                    finishCancelledExport()
                }
            } catch {
                await MainActor.run {
                    showExportError(title: "Export fehlgeschlagen", message: error.localizedDescription)
                    finishExport()
                }
            }
        }
    }

    private func createPDFReport() {
        guard activeExportKind == nil else { return }

        let recordingSnapshot = recording
        let audioURL = services.recordingManager.url(for: recording)
        let measurementURL = services.recordingManager.measurementURL(for: recording)
        let photoURLs = recording.photoFileNames.map { services.recordingManager.getPhotoURL(fileName: $0) }

        activeExportKind = .pdf
        exportTask = Task.detached(priority: .userInitiated) {
            do {
                let pdfURL = try PDFReportGenerator().generateReport(
                    for: recordingSnapshot,
                    audioURL: audioURL,
                    measurementURL: measurementURL,
                    photoURLs: photoURLs
                )
                try Task.checkCancellation()
                await MainActor.run {
                    finishSuccessfulExport(pdfURL)
                }
            } catch is CancellationError {
                await MainActor.run {
                    finishCancelledExport()
                }
            } catch {
                await MainActor.run {
                    showExportError(title: "Export fehlgeschlagen", message: error.localizedDescription)
                    finishExport()
                }
            }
        }
    }

    private func cancelActiveExport() {
        exportTask?.cancel()
        activeExportKind = nil
    }

    private func finishSuccessfulExport(_ url: URL) {
        guard activeExportKind != nil else { return }
        shareItems = [url]
        showShareSheet = true
        finishExport()
    }

    private func finishCancelledExport() {
        let shouldShowAlert = activeExportKind != nil
        finishExport()
        if shouldShowAlert {
            showExportError(title: "Export abgebrochen", message: "Der laufende Export wurde abgebrochen.")
        }
    }

    private func finishExport() {
        activeExportKind = nil
        exportTask = nil
    }

    private func showExportError(title: String, message: String) {
        exportAlertTitle = title
        spectrogramExportError = message
        showSpectrogramExportError = true
    }

    private func exportSpectrogramImage() {
        spectrogramExportTask?.cancel()
        let audioURL = services.recordingManager.url(for: recording)
        let recordingID = recording.id.uuidString
        let historySnapshot = spectrogramModel.history
        let axisSnapshot = spectrogramModel.axis
        let sampleRate = spectrogramModel.sampleRate
        let calibrationOffset = recording.calibrationOffset
        let fftBlockSize = recording.fftBlockSize
        isExportingSpectrogram = true
        spectrogramExportTask = Task.detached(priority: .userInitiated) {
            let result: Result<URL, Error> = Result {
                let exporter = SpectrogramImageExporter()
                if !historySnapshot.isEmpty {
                    return try exporter.export(
                        history: historySnapshot,
                        axis: axisSnapshot,
                        sampleRate: sampleRate,
                        calibrationOffset: calibrationOffset,
                        recordingID: recordingID
                    )
                }
                return try exporter.export(
                    audioURL: audioURL,
                    recordingID: recordingID,
                    fftSize: fftBlockSize,
                    calibrationOffset: calibrationOffset
                )
            }
            if Task.isCancelled { return }
            await MainActor.run {
                guard !Task.isCancelled else {
                    isExportingSpectrogram = false
                    return
                }
                isExportingSpectrogram = false
                switch result {
                case .success(let url):
                    shareItems = [url]
                    showShareSheet = true
                case .failure(let error):
                    showExportError(title: "Export fehlgeschlagen", message: error.localizedDescription)
                }
            }
        }
    }

    private func exportWaterfallImage() {
        let dataSet = waterfallController.dataSet
        guard !dataSet.isEmpty else {
            showExportError(title: "Export fehlgeschlagen", message: "Keine Wasserfall-Daten zum Exportieren vorhanden.")
            return
        }
        let recordingID = recording.id.uuidString
        isExportingWaterfall = true
        waterfallExportTask?.cancel()
        waterfallExportTask = Task.detached(priority: .userInitiated) {
            let result: Result<URL, Error> = Result {
                try WaterfallImageExporter().export(dataSet: dataSet, recordingID: recordingID)
            }
            if Task.isCancelled { return }
            await MainActor.run {
                isExportingWaterfall = false
                switch result {
                case .success(let url):
                    shareItems = [url]
                    showShareSheet = true
                case .failure(let error):
                    showExportError(title: "Export fehlgeschlagen", message: error.localizedDescription)
                }
            }
        }
    }

    private func shareRawMeasurementData() {
        guard let measurementURL = services.recordingManager.measurementURL(for: recording),
              FileManager.default.fileExists(atPath: measurementURL.path) else { return }
        shareItems = [measurementURL]
        showShareSheet = true
    }

    private func reloadRecordingState() {
        if let updated = services.recordingManager.recordings.first(where: { $0.id == recording.id }) {
            recording = updated
        }
    }

    // MARK: - Helpers

    private func formatTime(_ time: TimeInterval) -> String {
        let minutes = Int(time) / 60
        let seconds = Int(time) % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }

    private func refreshWaterfallPlayback() {
        let duration = max(audioPlayer.duration, recording.duration, spectrogramModel.provider?.duration ?? 0)
        waterfallController.rebuild(
            history: spectrogramModel.history,
            axis: spectrogramModel.axis,
            sampleRate: spectrogramModel.sampleRate,
            duration: duration,
            storedProviderHasFullFFT: spectrogramModel.provider?.hasFullFFT == true,
            fftBinCount: spectrogramModel.provider?.fftBinCount ?? 0
        )
    }

    private func autoFitWaterfallDBRange() {
        let flattened = waterfallController.dataSet.slices.flatMap(\.magnitudes).filter(\.isFinite)
        guard !flattened.isEmpty else { return }
        let sorted = flattened.sorted()
        func percentile(_ p: Float) -> Float {
            let idx = Int((Float(sorted.count - 1) * p).rounded())
            return sorted[min(max(0, idx), sorted.count - 1)]
        }
        let lower = percentile(0.05)
        let upper = percentile(0.98)
        var minDB = floor(lower / 5) * 5
        var maxDB = ceil(upper / 5) * 5
        if maxDB - minDB < 20 {
            let mid = (maxDB + minDB) / 2
            minDB = floor((mid - 10) / 5) * 5
            maxDB = ceil((mid + 10) / 5) * 5
        }
        waterfallController.display.minDB = max(0, minDB)
        waterfallController.display.maxDB = min(140, maxDB)
        refreshWaterfallPlayback()
        autoFitToastTask?.cancel()
        withAnimation(.easeOut(duration: 0.15)) {
            autoFitToastText = "Automatisch angepasst: \(Int(waterfallController.display.minDB))…\(Int(waterfallController.display.maxDB)) dB SPL"
        }
        autoFitToastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                autoFitToastText = nil
            }
        }
    }

}

// MARK: - Extracted components
//
//   MiniLineChart, StatRow → Views/RecordingDetailComponents.swift
//   AudioPlayerManager     → Views/AudioPlayerManager.swift
//   PhotoPickerView        → Views/PhotoPickerView.swift
//
// The private ExportActionButton stays in this file because it's only
// used by RecordingDetailView.

// MARK: - Export progress banner

private struct ExportProgressBanner: View {
    let title: String
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            ProgressView()
            Text(verbatim: title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Spacer(minLength: 8)
            Button("Abbrechen", role: .cancel, action: cancel)
                .font(.subheadline.weight(.semibold))
                .accessibilityIdentifier("recordingExportCancelButton")
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .frame(height: 48)
        .floatingPill()
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Export options sheet

enum RecordingExportFormat: String, Identifiable {
    case audio, pdf, spectrogram, csv, measurementData

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .audio: return "Audio"
        case .pdf: return "PDF-Bericht"
        case .spectrogram: return "Spektrogramm"
        case .csv: return "Tabelle (CSV)"
        case .measurementData: return "Messdaten"
        }
    }

    var subtitle: LocalizedStringKey {
        switch self {
        case .audio: return "Originalaufnahme zum Anhören oder Weiterbearbeiten"
        case .pdf: return "Kennwerte, Verlauf und Fotos zum Weitergeben"
        case .spectrogram: return "Bild des gesamten Spektrogramms"
        case .csv: return "Alle Kennwerte und Terzbänder für Excel & Co."
        case .measurementData: return "Rohdaten zum Öffnen in SpektoWatch"
        }
    }

    var symbol: String {
        switch self {
        case .audio: return "waveform"
        case .pdf: return "doc.richtext"
        case .spectrogram: return "photo"
        case .csv: return "tablecells"
        case .measurementData: return "doc.badge.arrow.up"
        }
    }
}

struct RecordingExportOption: Identifiable {
    let format: RecordingExportFormat
    let fileType: String
    let unavailableReason: LocalizedStringKey?

    var id: String { format.id }
}

private struct RecordingExportOptionsSheet: View {
    let recordingName: String
    let options: [RecordingExportOption]
    let onSelect: (RecordingExportFormat) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.designAccent) private var accent

    var body: some View {
        NavigationStack {
            List(options) { option in
                Button {
                    onSelect(option.format)
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: option.format.symbol)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(accent)
                            .frame(width: 40, height: 40)
                            .background(Circle().fill(FerriteColor.surfaceSunken))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(option.format.title)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.primary)
                            if let reason = option.unavailableReason {
                                Text(reason)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text(option.format.subtitle)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 8)
                        Text(verbatim: option.fileType)
                            .font(.caption2.weight(.bold).monospaced())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(FerriteColor.surfaceSunken))
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(option.unavailableReason != nil)
                .opacity(option.unavailableReason != nil ? 0.45 : 1)
                .accessibilityIdentifier("recordingExportOption_\(option.format.rawValue)")
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Exportieren")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text("Exportieren").font(.headline)
                        Text(verbatim: recordingName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen") { dismiss() }
                }
            }
        }
    }
}

// MARK: - ExportActionButton

private struct ExportActionButton: View {
    let title: LocalizedStringKey
    let systemImage: String
    var isLoading: Bool = false
    var isDisabled: Bool = false
    var disabledHint: LocalizedStringKey? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isLoading {
                    ProgressView().scaleEffect(0.75)
                } else {
                    Image(systemName: systemImage)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.subheadline)
                    if isDisabled, let hint = disabledHint {
                        Text(hint)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .disabled(isDisabled || isLoading)
        .buttonStyle(.bordered)
        .opacity(isDisabled ? 0.45 : 1)
    }
}
