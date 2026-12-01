import SwiftUI

struct FeatureLauncherDestination: Identifiable, Equatable {
    let id: UUID
    let widget: WidgetConfiguration

    init(widget: WidgetConfiguration) {
        self.id = widget.id
        self.widget = widget
    }
}

struct FeatureFullScreenHostView: View {
    let destination: FeatureLauncherDestination
    let audioEngine: AudioEngine
    let fftConfig: FFTConfiguration
    @Binding var selectedMicrophoneSource: MicrophoneSource
    @Binding var watchGain: Float
    var onUpdateSettings: ([String: String]) -> Void = { _ in }

    @Environment(AppServices.self) private var services
    @Environment(\.dismiss) private var dismiss
    @AppStorage("design.colormap") private var designColormap: String = Colormap.viridis.rawValue

    private var widget: WidgetConfiguration { destination.widget }

    var body: some View {
        switch AudioToolCatalog.descriptor(for: widget.type)?.launchDestination {
        case .some(.audioEditor):
            AudioEditorLauncherView()
                .environment(services)
        case .some(.recordings):
            RecordingsListView()
                .environment(services)
        case .some(.settings):
            SettingsRootView(
                selectedMicrophoneSource: $selectedMicrophoneSource,
                watchGain: $watchGain,
                audioEngine: audioEngine
            )
            .environment(services)
        case .some(.analysis), .none:
            analysisHost
        }
    }

    private var analysisHost: some View {
        NavigationStack {
            launchedContent
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(GlassBackground().ignoresSafeArea())
                .overlay(alignment: .bottom) {
                    if supportsChartGestures {
                        ChartGestureHint(text: gestureHint)
                    }
                }
                .navigationTitle(widget.type.rawValue)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button {
                            dismiss()
                        } label: {
                            // Plain glyph: the iOS 26 toolbar already draws the glass circle.
                            Label("Schließen", systemImage: "xmark")
                        }
                        .accessibilityIdentifier("featureLauncherCloseButton")
                    }
                }
        }
        .accessibilityIdentifier("featureFullScreenHostView")
    }

    private var supportsChartGestures: Bool {
        switch widget.type {
        case .spectrogram, .levelHistory, .frequencyDisplay, .octaveBands,
             .levelMeter, .phaseMeter, .toneGenerator, .spektralanalyseLab:
            return true
        default:
            return false
        }
    }

    private var gestureHint: String {
        switch widget.type {
        case .levelHistory: return "Ziehen zum Navigieren • Doppeltippen zum Zurücksetzen"
        case .frequencyDisplay, .octaveBands, .levelMeter:
            return "Mit zwei Fingern zoomen • Doppeltippen zum Zurücksetzen"
        case .spectrogram: return "Vertikal zoomen • Ziehen zum Navigieren • Doppeltippen zum Zurücksetzen"
        case .phaseMeter: return "Mit zwei Fingern zoomen • Doppeltippen zum Zurücksetzen"
        case .toneGenerator: return "Mit zwei Fingern horizontal: Zeit • vertikal: Amplitude"
        case .spektralanalyseLab: return "Berühren und halten, um Diagrammwerte zu lesen"
        default: return "Mit zwei Fingern zoomen • Doppeltippen zum Zurücksetzen"
        }
    }

    @ViewBuilder
    private var launchedContent: some View {
        switch widget.type {
        case .spectrogram:
            let useOverrides = WidgetSettings.usesWidgetOverrides(widget.settings)
            let colormap = useOverrides
                ? (Int(widget.settings["colormap"] ?? "") ?? WidgetSettings.defaultSpectrogramColormap)
                : DesignColormap.metalRawValue(from: designColormap)
            let spanRaw = Int(widget.settings["timeSpan"] ?? "") ?? WidgetSettings.defaultTimeSpanSeconds
            let span = useOverrides ? (SpectrogramTimeSpan(rawValue: spanRaw) ?? .seconds5) : .seconds5
            let weighting = useOverrides
                ? (widget.settings["freqWeighting"] ?? audioEngine.frequencyWeighting.rawValue)
                : audioEngine.frequencyWeighting.rawValue
            let sensitivity = useOverrides
                ? (Float(widget.settings["sensitivity"] ?? "") ?? WidgetSettings.defaultSpectrogramSensitivity)
                : WidgetSettings.defaultSpectrogramSensitivity
            let smoothing = useOverrides
                ? (Float(widget.settings["frequencySmoothing"] ?? "") ?? 0.0)
                : audioEngine.spectrogramFrequencySmoothing

            InteractiveLiveSpectrogramView(
                audioEngine: audioEngine,
                colormapType: colormap,
                timeSpan: span,
                scrollSpeed: audioEngine.scrollSpeed,
                freqWeighting: weighting,
                sensitivity: sensitivity,
                frequencySmoothing: smoothing,
                noiseFloor: WidgetSettings.spectrogramNoiseFloorDB(widget.settings),
                engineStatus: audioEngine.engineStatus,
                gestureMode: .fullScreen
            )
        case .levelHistory:
            LevelHistoryWidget(
                audioEngine: audioEngine,
                settings: widget.settings,
                gestureMode: .fullScreen,
                onUpdateSettings: onUpdateSettings
            )
        case .frequencyDisplay, .octaveBands:
            FrequencySpectrumWidget(
                audioEngine: audioEngine,
                settings: widget.settings,
                modeOverride: widget.type == .octaveBands ? .thirdOctave : nil,
                gestureMode: .fullScreen,
                onUpdateSettings: onUpdateSettings
            )
        case .levelMeter:
            LevelMeterWidget(
                audioEngine: audioEngine,
                settings: widget.settings,
                gestureMode: .fullScreen,
                onUpdateSettings: onUpdateSettings
            )
        case .singleValue:
            SingleValueWidget(audioEngine: audioEngine, settings: widget.settings)
        case .toneGenerator:
            ToneGeneratorWidget(gestureMode: .fullScreen)
        case .spektralanalyseLab:
            SpektralanalyseLaborWidget(fftConfig: fftConfig, audioEngine: audioEngine, gestureMode: .fullScreen)
        case .waterfall:
            WaterfallWidget(audioEngine: audioEngine, settings: widget.settings)
        case .phaseMeter:
            PhaseMeterWidget(audioEngine: audioEngine, gestureMode: .fullScreen)
        case .audioEditor, .recordings, .settings:
            EmptyView()
        }
    }
}
