import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

struct AudioEditorView: View {
    let source: AudioAsset
    var onRecordingReplaced: (Recording) -> Void = { _ in }

    @Environment(AppServices.self) private var services
    @Environment(\.dismiss) private var dismiss
    @Environment(\.designAccent) private var accent

    @State private var engine = AudioEditorEngine()
    @State private var history = AudioEditHistory(sourceDuration: 0)
    @State private var waveform: WaveformData?
    @State private var isLoadingWaveform = true
    @State private var loadError: String?

    @State private var activeTab: AudioEditorToolTab = .time
    @State private var selectionMode: WaveformSelectionMode = .trim
    @State private var zoomScale: CGFloat = 1.0
    @State private var scrollOffsetRatio: CGFloat = 0.0
    @State private var selectionStart: TimeInterval = 0
    @State private var selectionEnd: TimeInterval = 0

    @State private var showExportSheet = false
    @State private var showDiscardAlert = false
    @State private var waveformTask: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            Group {
                if let loadError {
                    ContentUnavailableView(
                        "Audio nicht ladbar",
                        systemImage: "exclamationmark.triangle",
                        description: Text(loadError)
                    )
                } else if let waveform {
                    editorLayout(waveform: waveform)
                } else {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Wellenform wird analysiert…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(GlassBackground().ignoresSafeArea())
            .navigationTitle(source.displayTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text(source.displayTitle)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(verbatim: "\(AudioTimeFormatting.timestamp(history.current.effectiveDuration)) · \(source.fileURL.pathExtension.uppercased())")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") {
                        if history.current.hasChanges {
                            showDiscardAlert = true
                        } else {
                            dismiss()
                        }
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        history.undo()
                        syncEngineAndSelectionAfterRecipeChange()
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    .disabled(!history.canUndo)
                    .accessibilityLabel("Rückgängig")

                    Button {
                        history.redo()
                        syncEngineAndSelectionAfterRecipeChange()
                    } label: {
                        Image(systemName: "arrow.uturn.forward")
                    }
                    .disabled(!history.canRedo)
                    .accessibilityLabel("Wiederholen")

                    Button("Export") {
                        engine.pause()
                        showExportSheet = true
                    }
                    .fontWeight(.semibold)
                    .buttonStyle(.glassProminent)
                    .tint(accent)
                    .disabled(waveform == nil)
                    .accessibilityIdentifier("audioEditorExportButton")
                }
            }
            .sheet(isPresented: $showExportSheet) {
                AudioExportSheet(
                    source: source,
                    recipe: history.current,
                    sourceSampleRate: waveform?.sampleRate ?? 44100,
                    sourceChannels: waveform?.channelCount ?? 1,
                    onFinishedReplacingOriginal: onRecordingReplaced
                )
                .environment(services)
                .polishedSheetChrome()
            }
            .alert("Änderungen verwerfen?", isPresented: $showDiscardAlert) {
                Button("Weiter bearbeiten", role: .cancel) {}
                Button("Verwerfen", role: .destructive) { dismiss() }
            } message: {
                Text("Ungespeicherte Bearbeitungen gehen verloren.")
            }
        }
        .accessibilityIdentifier("audioEditorView")
        .onAppear {
            engine.suspendLiveCaptureIfNeeded(audioEngine: services.audioEngine)
            startLoading()
        }
        .onDisappear {
            waveformTask?.cancel()
            waveformTask = nil
            engine.restoreLiveCaptureIfNeeded()
        }
        .onChange(of: selectionStart) { _, _ in
            engine.loopRange = AudioTimeRange(start: selectionStart, end: selectionEnd)
        }
        .onChange(of: selectionEnd) { _, _ in
            engine.loopRange = AudioTimeRange(start: selectionStart, end: selectionEnd)
        }
    }

    /// Stage on top (waveform + transport), adjustable tool panel below,
    /// floating tool switcher in the thumb zone.
    private func editorLayout(waveform: WaveformData) -> some View {
        VStack(spacing: 0) {
            waveformSection(waveform: waveform)
                .padding(.top, 4)

            AudioEditorTransportBar(
                engine: engine,
                selectionStart: selectionStart,
                selectionEnd: selectionEnd,
                selectionMode: selectionMode
            )
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 12)

            Rectangle()
                .fill(FerriteColor.separator)
                .frame(height: 0.5)

            ScrollView {
                toolPanel
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
                    .padding(.bottom, 24)
                    .animation(.snappy(duration: 0.22), value: activeTab)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            AudioEditorToolSwitcher(activeTab: $activeTab, recipe: history.current)
                .padding(.horizontal, 16)
                .padding(.bottom, 4)
        }
    }

    @ViewBuilder
    private func waveformSection(waveform: WaveformData) -> some View {
        let effectiveDur = max(0.05, history.current.effectiveDuration)
        let visWindow = visibleWindow(duration: effectiveDur)
        let displayedBins = activeWaveformBins(from: waveform)

        VStack(spacing: 10) {
            WaveformDetailCanvas(
                bins: displayedBins,
                totalDuration: effectiveDur,
                currentTime: engine.currentTime,
                zoomScale: $zoomScale,
                scrollOffsetRatio: $scrollOffsetRatio,
                selectionStart: $selectionStart,
                selectionEnd: $selectionEnd,
                selectionMode: selectionMode,
                onBeginScrub: { engine.beginScrubbing() },
                onScrub: { engine.seek(to: $0) },
                onEndScrub: { engine.endScrubbing() }
            )

            WaveformOverviewMinimap(
                bins: displayedBins,
                totalDuration: effectiveDur,
                currentTime: engine.currentTime,
                visibleStart: visWindow.start,
                visibleEnd: visWindow.end,
                selectionStart: selectionStart,
                selectionEnd: selectionEnd,
                selectionMode: selectionMode,
                onScrub: { time in
                    engine.seek(to: time)
                }
            )
            .padding(.horizontal, 16)
        }
    }

    @ViewBuilder
    private var toolPanel: some View {
        switch activeTab {
        case .time:
            TimeEditPanel(
                selectionMode: $selectionMode,
                selectionStart: selectionStart,
                selectionEnd: selectionEnd,
                recipe: history.current,
                onTrim: {
                    let next = history.current.applyingTrim(editedStart: selectionStart, editedEnd: selectionEnd)
                    history.apply(next)
                    syncEngineAndSelectionAfterRecipeChange()
                },
                onCut: {
                    let next = history.current.applyingCut(editedStart: selectionStart, editedEnd: selectionEnd)
                    history.apply(next)
                    syncEngineAndSelectionAfterRecipeChange()
                },
                onUpdateRecipe: { updated in
                    history.apply(updated)
                    engine.updateRecipe(updated)
                }
            )
        case .eq:
            EQEditorPanel(recipe: history.current) { updated in
                history.apply(updated)
                engine.updateRecipe(updated)
            }
        case .filter:
            FilterEditorPanel(recipe: history.current) { updated in
                history.apply(updated)
                engine.updateRecipe(updated)
            }
        }
    }

    private func startLoading() {
        let url = source.fileURL
        waveformTask?.cancel()
        waveformTask = Task {
            do {
                let data = try await WaveformAnalyzer.shared.extractWaveform(url: url, targetBins: 1200)
                try Task.checkCancellation()
                let initialRecipe = AudioEditRecipe(sourceDuration: data.duration)
                await MainActor.run {
                    self.waveform = data
                    self.history = AudioEditHistory(sourceDuration: data.duration)
                    self.selectionStart = 0
                    self.selectionEnd = data.duration
                    self.isLoadingWaveform = false
                    do {
                        try self.engine.load(url: url, recipe: initialRecipe)
                        self.engine.loopRange = AudioTimeRange(start: 0, end: data.duration)
                    } catch {
                        self.loadError = error.localizedDescription
                    }
                }
            } catch is CancellationError {
                // Ignore
            } catch {
                await MainActor.run {
                    self.isLoadingWaveform = false
                    self.loadError = error.localizedDescription
                }
            }
        }
    }

    private func syncEngineAndSelectionAfterRecipeChange() {
        let dur = max(0.05, history.current.effectiveDuration)
        selectionStart = 0
        selectionEnd = dur
        zoomScale = 1.0
        scrollOffsetRatio = 0.0
        engine.updateRecipe(history.current)
        engine.loopRange = AudioTimeRange(start: 0, end: dur)
    }

    private func visibleWindow(duration: TimeInterval) -> AudioTimeRange {
        let winDur = duration / Double(max(1, zoomScale))
        let maxStart = max(0, duration - winDur)
        let start = max(0, min(maxStart, Double(scrollOffsetRatio) * maxStart))
        return AudioTimeRange(start: start, end: min(duration, start + winDur))
    }

    /// Maps the source waveform bins onto the edited timeline `keptRanges` so
    /// trims/cuts immediately reflect in the waveform view without re-reading disk.
    private func activeWaveformBins(from data: WaveformData) -> [WaveformBin] {
        guard history.current.hasTimeEdits, data.duration > 0, !data.bins.isEmpty else {
            return data.bins
        }
        var sliced: [WaveformBin] = []
        let totalCount = data.bins.count
        for range in history.current.keptRanges {
            let startIdx = max(0, min(totalCount - 1, Int((range.start / data.duration) * Double(totalCount))))
            let endIdx = max(startIdx, min(totalCount - 1, Int((range.end / data.duration) * Double(totalCount))))
            sliced.append(contentsOf: data.bins[startIdx...endIdx])
        }
        return sliced.isEmpty ? data.bins : sliced
    }
}

// MARK: - Launcher & Home Screen Widget

struct AudioEditorLauncherView: View {
    @Environment(AppServices.self) private var services
    @Environment(\.dismiss) private var dismiss

    @State private var activeSource: AudioAsset?
    @State private var showFileImporter = false
    @State private var importError: String?

    var body: some View {
        NavigationStack {
            List {
                Section("Externe Audiodatei") {
                    Button {
                        showFileImporter = true
                    } label: {
                        Label("Audiodatei importieren (WAV, MP3, M4A, FLAC…)", systemImage: "folder.badge.plus")
                    }
                    .accessibilityIdentifier("audioEditorLauncherImportButton")
                }

                Section("Aufnahmen bearbeiten & konvertieren") {
                    if services.recordingManager.recordings.isEmpty {
                        Text("Noch keine Aufnahmen vorhanden.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(services.recordingManager.audioAssets) { asset in
                            Button {
                                activeSource = asset
                            } label: {
                                HStack(spacing: 12) {
                                    if let measurement = asset.measurement {
                                        LevelChip(level: measurement.laeqFast)
                                    } else {
                                        Image(systemName: "waveform")
                                            .foregroundStyle(.secondary)
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(asset.displayTitle).lineLimit(1)
                                        Text(asset.createdAt.map {
                                            "\($0.formatted(date: .abbreviated, time: .shortened)) · \(asset.formattedDuration ?? "")"
                                        } ?? asset.formattedDuration ?? "Audiodatei")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "slider.horizontal.3")
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .polishedFormChrome()
            .navigationTitle("Audio-Editor & Konverter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen") { dismiss() }
                }
            }
            .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.audio]) { result in
                handleImport(result)
            }
            .fullScreenCover(item: $activeSource) { source in
                AudioEditorView(source: source)
                    .environment(services)
            }
            .alert("Import fehlgeschlagen", isPresented: Binding(
                get: { importError != nil },
                set: { if !$0 { importError = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(importError ?? "")
            }
        }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            let ext = url.pathExtension.isEmpty ? "wav" : url.pathExtension
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("sw2_import_\(UUID().uuidString).\(ext)")
            do {
                try FileManager.default.copyItem(at: url, to: tempURL)
                activeSource = AudioAsset(externalFile: tempURL)
            } catch {
                importError = error.localizedDescription
            }
        case .failure(let error):
            importError = error.localizedDescription
        }
    }
}

struct AudioEditorHomeWidget: View {
    @Environment(AppServices.self) private var services
    @Environment(\.designAccent) private var accent

    @State private var activeSource: AudioAsset?
    @State private var showLauncher = false
    @State private var showFileImporter = false
    @State private var importError: String?

    private var latestAudioAsset: AudioAsset? {
        services.recordingManager.audioAssets.first
    }

    private var tint: Color { AudioWidgetType.audioEditor.glassTint }

    var body: some View {
        GeometryReader { geo in
            // Narrow: icon-only buttons instead of truncated titles.
            let narrow = geo.size.width < 250
            // Tall: further audio files to open directly.
            let listCount = max(0, min(services.recordingManager.audioAssets.count - 1,
                                       Int((geo.size.height - 44 - 36 - 30) / 38)))
            widgetContent(narrow: narrow, listCount: listCount)
                .animation(.widgetReflow, value: narrow)
                .animation(.widgetReflow, value: listCount)
        }
        .fullScreenCover(item: $activeSource) { source in
            AudioEditorView(source: source)
                .environment(services)
        }
        .sheet(isPresented: $showLauncher) {
            AudioEditorLauncherView()
                .environment(services)
                .polishedSheetChrome()
        }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.audio]) { result in
            handleImport(result)
        }
        .alert("Import fehlgeschlagen", isPresented: Binding(
            get: { importError != nil },
            set: { if !$0 { importError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
    }

    private func assetRow(_ asset: AudioAsset) -> some View {
        Button {
            activeSource = asset
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "waveform")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint.opacity(0.12)))
                VStack(alignment: .leading, spacing: 0) {
                    Text(asset.displayTitle)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text("\(asset.formattedDuration ?? "—") · \(asset.fileURL.pathExtension.uppercased())")
                        .font(.system(size: 11).monospacedDigit())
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

    private var latestSummary: some View {
        HStack(spacing: 10) {
            Image(systemName: "waveform")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 44, height: 44)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tint.opacity(0.15)))
            VStack(alignment: .leading, spacing: 2) {
                if let latest = latestAudioAsset {
                    Text(latest.displayTitle)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                    Text("\(latest.formattedDuration ?? "—") · \(latest.fileURL.pathExtension.uppercased())")
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text("Schneiden & konvertieren")
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                    Text("WAV → MP3, EQ & Filter")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func editButton(iconOnly: Bool) -> some View {
        Button {
            if let latest = latestAudioAsset {
                activeSource = latest
            } else {
                showLauncher = true
            }
        } label: {
            Label("Bearbeiten", systemImage: "slider.horizontal.3")
                .labelStyle(AdaptiveLabelStyle(iconOnly: iconOnly))
        }
        .buttonStyle(.glassWidget(tint, prominent: true))
        .accessibilityLabel("Bearbeiten")
    }

    private func importButton(iconOnly: Bool) -> some View {
        Button {
            showFileImporter = true
        } label: {
            Label("Import", systemImage: "square.and.arrow.down")
                .labelStyle(AdaptiveLabelStyle(iconOnly: iconOnly))
        }
        .buttonStyle(.glassWidget(tint))
        .accessibilityLabel("Import")
    }

    private func widgetContent(narrow: Bool, listCount: Int) -> some View {
        // Full layout first; when the card is too short for summary, list
        // and a button row, fall back to a single row so the actions are
        // never clipped.
        ViewThatFits(in: .vertical) {
            VStack(alignment: .leading, spacing: 10) {
                latestSummary

                if listCount > 0 {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(services.recordingManager.audioAssets.dropFirst().prefix(listCount)) { asset in
                            assetRow(asset).transition(.widgetElement)
                        }
                    }
                }

                Spacer(minLength: 0)

                HStack(spacing: 8) {
                    editButton(iconOnly: narrow)
                    importButton(iconOnly: narrow)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            // One row: summary on the left, icon-only actions on the right.
            HStack(spacing: 8) {
                latestSummary
                editButton(iconOnly: true).frame(width: 44)
                importButton(iconOnly: true).frame(width: 44)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
    }

    private func handleImport(_ result: Result<URL, Error>) {
            switch result {
            case .success(let url):
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                let ext = url.pathExtension.isEmpty ? "wav" : url.pathExtension
                let tempURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("sw2_import_\(UUID().uuidString).\(ext)")
                do {
                    try FileManager.default.copyItem(at: url, to: tempURL)
                    activeSource = AudioAsset(externalFile: tempURL)
                } catch {
                    importError = error.localizedDescription
                }
            case .failure(let error):
                importError = error.localizedDescription
            }
    }
}
