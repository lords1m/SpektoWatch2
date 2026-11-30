import Observation
import SwiftUI

/// Single container for the long-lived service graph.
///
/// Consumer views read sub-services via `@Environment(AppServices.self)`;
/// the deferred audio engine is exposed as `services.audioEngine`
/// after `startAudio()`.
@Observable
@MainActor
final class AppServices {

    // MARK: - Sub-services (eager)

    let filterManager: BandstopFilterManager
    let connectivityManager: WatchConnectivityManager
    let recordingManager: RecordingManager
    let fftConfiguration: FFTConfiguration
    let audioSessionCoordinator: AudioSessionCoordinator

    // MARK: - Deferred audio surfaces
    //
    // AudioEngine needs the Metal device touched + FFT config applied
    // after the first frame is on screen, so it constructs
    // asynchronously via `startAudio()`. This mirrors the previous
    // `AudioEngineContainer` behavior.

    private(set) var audioEngine: AudioEngine?

    /// True once `startAudio()` has produced the audio engine.
    var isAudioReady: Bool { audioEngine != nil }

    // MARK: - Init

    init(
        filterManager: BandstopFilterManager,
        connectivityManager: WatchConnectivityManager,
        recordingManager: RecordingManager,
        fftConfiguration: FFTConfiguration,
        audioSessionCoordinator: AudioSessionCoordinator = .shared
    ) {
        self.filterManager = filterManager
        self.connectivityManager = connectivityManager
        self.recordingManager = recordingManager
        self.fftConfiguration = fftConfiguration
        self.audioSessionCoordinator = audioSessionCoordinator

        // Phone-side ingest of standalone watch recordings (M21 task-5).
        // Runs on the main actor; idempotent by recording id.
        connectivityManager.onWatchRecordingReceived = { [weak recordingManager] recording in
            MainActor.assumeIsolated {
                recordingManager?.ingestWatchRecording(recording) ?? false
            }
        }
    }

    /// Convenience no-arg initializer that constructs every sub-service
    /// with its default initializer. Defined inside the MainActor-
    /// isolated class so the sub-service initializers (most of which
    /// are also MainActor) compile cleanly.
    convenience init() {
        self.init(
            filterManager: BandstopFilterManager(),
            connectivityManager: WatchConnectivityManager(),
            recordingManager: RecordingManager(),
            fftConfiguration: FFTConfiguration()
        )
    }

    /// Construct the audio engine after the first frame.
    /// Idempotent — calling twice is a no-op.
    func startAudio() {
        guard audioEngine == nil else { return }

        Task.detached(priority: .userInitiated) { [weak self] in
            MetalWidgetManager.shared.prewarmSharedDevice()

            await MainActor.run { [weak self] in
                guard let self, self.audioEngine == nil else { return }

                let engine = AudioEngine(
                    filterManager: self.filterManager,
                    connectivityManager: self.connectivityManager,
                    audioSessionCoordinator: self.audioSessionCoordinator
                )
                engine.applyFFTConfiguration(self.fftConfiguration)
                engine.applyRealtimeHop(from: self.fftConfiguration)
                self.observeRealtimeHopSettings(of: engine)

                self.audioEngine = engine

                if Self.shouldPrewarmCaptureGraph {
                    // Defer graph prewarm so published engine state reaches
                    // SwiftUI before AVAudioEngine graph work on the main actor.
                    Task { @MainActor in
                        engine.prewarmCaptureGraph()
                    }
                }
            }
        }
    }
}

// MARK: - Realtime hop

extension AppServices {
    /// Keeps the engine's live hop in sync with the FFT settings wherever they
    /// are edited (settings, lab widget, advanced analysis).
    fileprivate func observeRealtimeHopSettings(of engine: AudioEngine) {
        let cfg = fftConfiguration
        cfg.onConfigurationChanged = { [weak engine, weak cfg] in
            guard let engine, let cfg else { return }
            engine.applyRealtimeHop(
                configuredHop: cfg.hopSize,
                matchDisplayRefreshRate: cfg.matchDisplayRefreshRate
            )
        }
    }
}

// MARK: - Test fixture

extension AppServices {
    /// Synchronous fixture for unit / snapshot tests. Constructs every
    /// service, including AudioEngine immediately
    /// (no deferred startup). Callers can override individual services
    /// by passing in pre-configured instances.
    static func testFixture(
        filterManager: BandstopFilterManager? = nil,
        connectivityManager: WatchConnectivityManager? = nil,
        recordingManager: RecordingManager? = nil,
        fftConfiguration: FFTConfiguration? = nil,
        audioEngine: AudioEngine? = nil,
        audioSessionCoordinator: AudioSessionCoordinator = .shared
    ) -> AppServices {
        let fm = filterManager ?? BandstopFilterManager()
        let cm = connectivityManager ?? WatchConnectivityManager()
        let rm = recordingManager ?? RecordingManager()
        let cfg = fftConfiguration ?? FFTConfiguration()

        let services = AppServices(
            filterManager: fm,
            connectivityManager: cm,
            recordingManager: rm,
            fftConfiguration: cfg,
            audioSessionCoordinator: audioSessionCoordinator
        )

        // Tests want audio engines available synchronously.
        MetalWidgetManager.shared.prewarmSharedDevice()
        let engine = audioEngine ?? AudioEngine(
            filterManager: fm,
            connectivityManager: cm,
            audioSessionCoordinator: audioSessionCoordinator
        )
        if shouldPrewarmCaptureGraph {
            engine.prewarmCaptureGraph()
        }
        services.audioEngine = engine
        return services
    }

    /// AVAudioEngine prewarm can block the main thread on Simulator; UI tests
    /// use the synthetic generator and never need the real graph.
    private static var shouldPrewarmCaptureGraph: Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        #if DEBUG
        if UITestRuntime.useTestAudio { return false }
        #endif
        return true
        #endif
    }
}
