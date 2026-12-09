import SwiftUI
import AVFoundation
import CoreMotion
import Observation
import os.lock
import OSLog

private enum PhysicalScopeScale {
    // Fixed physical viewport size so the oscilloscope appears equally large on all iPhones.
    static let scopeWidthMM: CGFloat = 42.0
    static let scopeHeightMM: CGFloat = 14.0

    static func pointsPerMillimeter(for traitCollection: UITraitCollection) -> CGFloat {
        let ppi = estimatedPPI(for: traitCollection)
        let scale = traitCollection.displayScale
        return (ppi / 25.4) / scale
    }

    static func scopeSizePoints(for traitCollection: UITraitCollection) -> CGSize {
        let ppm = pointsPerMillimeter(for: traitCollection)
        return CGSize(
            width: scopeWidthMM * ppm,
            height: scopeHeightMM * ppm
        )
    }

    private static func estimatedPPI(for traitCollection: UITraitCollection) -> CGFloat {
        // Use trait collection's displayGamut as a proxy for device class
        // This is a best-effort approach for iOS 26+
        let scale = traitCollection.displayScale
        
        // Approximate PPI based on display scale
        switch scale {
        case 2.0:
            return 326.0  // Standard retina (iPhone 6/7/8, etc.)
        case 3.0:
            return 458.0  // Super retina (iPhone X and later)
        default:
            return 460.0  // Modern devices fallback
        }
    }
}

// MARK: - Tone Generator Engine

@Observable
final class ToneGenerator: @unchecked Sendable {
    @ObservationIgnored private var audioEngine: AVAudioEngine?
    @ObservationIgnored private var srcNode: AVAudioSourceNode?
    @ObservationIgnored private let audioSessionCoordinator: AudioSessionCoordinator

    var isPlaying = false

    // Observed properties are written on the main thread and drive SwiftUI.
    // didSet propagates each change into synthLock so the render callback always
    // reads a consistent, fresh snapshot without touching ObservationRegistrar.
    var frequency: Float = 1000.0 {
        didSet { synthLock.withLock { $0.frequency = frequency } }
    }
    var amplitude: Float = 0.5 {
        didSet { synthLock.withLock { $0.amplitude = amplitude } }
    }
    var waveform: Waveform = .sine {
        didSet { synthLock.withLock { $0.waveform = waveform } }
    }

    enum Waveform: String, CaseIterable {
        case sine = "Sinus"
        case square = "Rechteck"
        case sawtooth = "Sägezahn"
        case triangle = "Dreieck"
    }

    @ObservationIgnored private let sampleRate: Double = 44100.0

    // All synthesis parameters accessed from the AVAudioSourceNode render
    // callback are held under OSAllocatedUnfairLock so the render thread
    // never takes a blocking lock (NSLock was not real-time safe).
    // withLockUnchecked is used on the render path (no priority-inversion
    // check needed; the lock is always held briefly).
    private struct SynthState {
        var frequency: Float = 1000.0
        var amplitude: Float = 0.5
        var waveform: Waveform = .sine
        var phase: Double = 0.0
    }
    @ObservationIgnored private let synthLock = OSAllocatedUnfairLock<SynthState>(initialState: SynthState())

    init(audioSessionCoordinator: AudioSessionCoordinator = .shared) {
        self.audioSessionCoordinator = audioSessionCoordinator
    }

    func start() {
        guard !isPlaying else { return }

        do {
            try audioSessionCoordinator.activatePlayback(for: .toneGenerator)

            audioEngine = AVAudioEngine()
            guard let engine = audioEngine,
                  let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else { return }
            var currentPhase = 0.0
            let twoPi = 2.0 * Double.pi

            // Use AVAudioSourceNode for real-time synthesis (no buffer scheduling needed)
            srcNode = AVAudioSourceNode { [weak self] _, _, frameCount, audioBufferList -> OSStatus in
                guard let self = self else { return noErr }

                let ablPointer = UnsafeMutableAudioBufferListPointer(audioBufferList)
                guard let buffer = ablPointer.first?.mData?.assumingMemoryBound(to: Float.self) else {
                    return noErr
                }

                // Single non-blocking snapshot per render block; phase stays
                // local to this audio-thread closure (no second lock needed).
                let state = self.synthLock.withLockUnchecked { $0 }
                let rawFreq = Double(state.frequency)
                let freq = rawFreq.isFinite ? max(0.0, min(rawFreq, self.sampleRate * 0.49)) : 0.0
                let rawAmp = Double(state.amplitude)
                let amp = rawAmp.isFinite ? max(0.0, min(rawAmp, 1.0)) : 0.0
                let waveformType = state.waveform

                let phaseIncrement = twoPi * freq / self.sampleRate

                for frame in 0..<Int(frameCount) {
                    let sample: Double

                    switch waveformType {
                    case .sine:
                        sample = sin(currentPhase)
                    case .square:
                        sample = currentPhase < .pi ? 1.0 : -1.0
                    case .sawtooth:
                        sample = 2.0 * (currentPhase / twoPi) - 1.0
                    case .triangle:
                        let normalized = currentPhase / twoPi
                        sample = 4.0 * abs(normalized - 0.5) - 1.0
                    }

                    buffer[frame] = Float(sample * amp)

                    currentPhase += phaseIncrement
                    if currentPhase >= twoPi || currentPhase < 0 {
                        currentPhase = currentPhase.truncatingRemainder(dividingBy: twoPi)
                        if currentPhase < 0 { currentPhase += twoPi }
                    }
                }

                return noErr
            }

            guard let sourceNode = srcNode else { return }

            engine.attach(sourceNode)
            engine.connect(sourceNode, to: engine.mainMixerNode, format: format)

            try engine.start()
            isPlaying = true

        } catch {
            Logger.audioEngine.error("Tone generator failed to start: \(error.localizedDescription)")
        }
    }

    func stop() {
        srcNode = nil
        audioEngine?.stop()
        audioEngine = nil
        synthLock.withLock { $0.phase = 0.0 }
        isPlaying = false
    }

    func toggle() {
        if isPlaying {
            stop()
        } else {
            start()
        }
    }

    deinit {
        // Direkt stoppen ohne async dispatch (vermeidet Retain-Cycle im deinit)
        srcNode = nil
        audioEngine?.stop()
        audioEngine = nil
    }
}

// MARK: - Movement Manager for Oscilloscope

/// Maps translational device movement to a normalized horizontal scroll offset.
/// Uses linear acceleration (`userAcceleration`) and an inertial integration model.
@Observable
private final class OscilloscopeMovementManager {
    enum MotionAxis {
        case deviceX
        case deviceY
    }

    var scrollOffset: Float = 0.0  // -1.0 ... 1.0
    var isActive = false

    @ObservationIgnored private let motionManager = CMMotionManager()
    @ObservationIgnored private var lastTimestamp: TimeInterval?
    @ObservationIgnored private var velocity: Double = 0.0
    @ObservationIgnored private var position: Double = 0.0
    @ObservationIgnored private var axis: MotionAxis = .deviceX

    // Tuned for hand-held movement through room.
    @ObservationIgnored private let accelerationGain: Double = 2.8
    @ObservationIgnored private let deadZone: Double = 0.010
    @ObservationIgnored private let maxVelocity: Double = 1.8
    @ObservationIgnored private let dragPerSecond: Double = 2.2
    @ObservationIgnored private let recenterPerSecond: Double = 0.55

    var isAvailable: Bool {
        motionManager.isDeviceMotionAvailable
    }

    func setAxis(_ axis: MotionAxis) {
        self.axis = axis
    }

    func start() {
        guard motionManager.isDeviceMotionAvailable else { return }

        calibrate()
        motionManager.deviceMotionUpdateInterval = 1.0 / 60.0
        motionManager.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }

            let now = motion.timestamp
            let dt = self.clampedDeltaTime(now: now)

            let rawAcceleration: Double
            switch self.axis {
            case .deviceX:
                rawAcceleration = Double(motion.userAcceleration.x)
            case .deviceY:
                // Invert so rightward movement feels natural in forced-landscape presentation.
                rawAcceleration = -Double(motion.userAcceleration.y)
            }

            let filteredAcceleration = self.applyDeadZone(rawAcceleration)
            self.velocity += filteredAcceleration * self.accelerationGain * dt
            self.velocity = max(-self.maxVelocity, min(self.maxVelocity, self.velocity))

            // Friction-like drag.
            self.velocity *= exp(-self.dragPerSecond * dt)

            // Integrate to position and softly pull back toward center.
            self.position += self.velocity * dt
            self.position *= exp(-self.recenterPerSecond * dt)
            self.position = max(-1.0, min(1.0, self.position))

            self.scrollOffset = Float(self.position)
        }
        isActive = true
    }

    func stop() {
        motionManager.stopDeviceMotionUpdates()
        lastTimestamp = nil
        velocity = 0.0
        position = 0.0
        scrollOffset = 0.0
        isActive = false
    }

    func calibrate() {
        lastTimestamp = nil
        velocity = 0.0
        position = 0.0
        scrollOffset = 0.0
    }

    func toggle() {
        if isActive {
            stop()
        } else {
            start()
        }
    }

    private func clampedDeltaTime(now: TimeInterval) -> Double {
        defer { lastTimestamp = now }
        guard let lastTimestamp else { return 1.0 / 60.0 }
        return min(max(now - lastTimestamp, 1.0 / 120.0), 1.0 / 20.0)
    }

    private func applyDeadZone(_ value: Double) -> Double {
        if abs(value) <= deadZone { return 0.0 }
        return value - (value.sign == .minus ? -deadZone : deadZone)
    }
}

// MARK: - Oscilloscope View

struct OscilloscopeView: View {
    enum LayoutMode {
        case physicalFixed
        case fill
    }

    let frequency: Float
    let amplitude: Float
    let waveform: ToneGenerator.Waveform
    let isPlaying: Bool
    var layoutMode: LayoutMode = .fill
    var tiltOffsetNormalized: Float = 0.0

    @State private var accumulatedScrollPoints: Double = 0.0
    @State private var dragTranslationPoints: Double = 0.0
    /// Wall-clock time when playback last started. Phase = elapsed × frequency × 2π,
    /// derived at draw time rather than accumulated via timer ticks — no drift, no
    /// subscription-restart flicker when the parent view re-renders.
    @State private var animationStartDate: Date = .distantPast
    private let speedOfSoundMetersPerSecond: Double = 344.0

    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let traitCollection = UITraitCollection { mutableTraits in
            mutableTraits.displayScale = displayScale
        }
        let pointsPerMillimeter = Double(PhysicalScopeScale.pointsPerMillimeter(for: traitCollection))
        let cornerRadius: CGFloat = 10

        // TimelineView drives animation without a per-struct Combine subscription.
        // When the parent re-renders (e.g. isPlaying toggles), the TimelineView
        // schedule is preserved by the view graph — no subscription cancel/restart
        // = no dropped animation frame = no flicker. No minimumInterval cap:
        // the trace follows the display's native refresh rate (120 Hz ProMotion).
        return TimelineView(.animation(paused: !isPlaying)) { context in
            let phase = isPlaying
                ? context.date.timeIntervalSince(animationStartDate) * Double(frequency) * 2.0 * .pi
                : 0.0

            Group {
                switch layoutMode {
                case .physicalFixed:
                    let scopeSize = PhysicalScopeScale.scopeSizePoints(for: traitCollection)
                    scopeContent(phase: phase, viewportSize: scopeSize, pointsPerMillimeter: pointsPerMillimeter)
                        .frame(width: scopeSize.width, height: scopeSize.height)
                        .frame(maxWidth: .infinity)
                case .fill:
                    GeometryReader { geometry in
                        scopeContent(phase: phase, viewportSize: geometry.size, pointsPerMillimeter: pointsPerMillimeter)
                            .frame(width: geometry.size.width, height: geometry.size.height)
                    }
                }
            }
        }
        .background(scopeGlassBackground)
        .overlay(scopeScanlines)
        .overlay(scopeVignette)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.16),
                            Color.black.opacity(0.6)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.2
                )
        )
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 2)
                .onChanged { value in
                    dragTranslationPoints = Double(value.translation.width)
                }
                .onEnded { value in
                    accumulatedScrollPoints -= Double(value.translation.width)
                    dragTranslationPoints = 0
                }
        )
        .onChange(of: isPlaying) { _, playing in
            if playing { animationStartDate = Date() }
        }
    }

    private var scopeGlassBackground: some View {
        LinearGradient(
            colors: [
                Color(red: 0.015, green: 0.03, blue: 0.015),
                Color(red: 0.0, green: 0.01, blue: 0.0)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private var scopeScanlines: some View {
        Canvas { context, size in
            var y: CGFloat = 0
            while y <= size.height {
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                line.addLine(to: CGPoint(x: size.width, y: y))
                context.stroke(line, with: .color(Color.black.opacity(0.18)), lineWidth: 0.6)
                y += 2.0
            }
        }
        .blendMode(.overlay)
        .allowsHitTesting(false)
    }

    private var scopeVignette: some View {
        RadialGradient(
            colors: [
                .clear,
                Color.black.opacity(0.38)
            ],
            center: .center,
            startRadius: 8,
            endRadius: 260
        )
        .allowsHitTesting(false)
    }

    private func scopeContent(phase: Double, viewportSize: CGSize, pointsPerMillimeter: Double) -> some View {
        let totalDistanceMm = Double(viewportSize.width) / pointsPerMillimeter
        let tiltScrollPoints = Double(tiltOffsetNormalized) * Double(viewportSize.width) * 1.5
        let scrollPoints = accumulatedScrollPoints - dragTranslationPoints + tiltScrollPoints
        let startDistanceMm = scrollPoints / pointsPerMillimeter

        return ZStack(alignment: .topLeading) {
            Canvas { context, size in
                let midY = size.height / 2
                drawDistanceGrid(
                    context: context,
                    size: size,
                    pointsPerMillimeter: CGFloat(pointsPerMillimeter),
                    totalDistanceMm: totalDistanceMm,
                    startDistanceMm: startDistanceMm
                )
                let wavelengthMeters = speedOfSoundMetersPerSecond / max(Double(frequency), 1)
                let wavelengthPoints = wavelengthMeters * 1000.0 * pointsPerMillimeter

                var path = Path()

                let twoPi = 2.0 * Double.pi
                for x in stride(from: 0, to: Double(size.width), by: 1) {
                    let sampleX = x + scrollPoints
                    let cyclePosition = sampleX / wavelengthPoints
                    let currentPhase = (cyclePosition * twoPi) + phase

                    let sample: Double
                    switch waveform {
                    case .sine:
                        sample = sin(currentPhase)
                    case .square:
                        var normalizedPhase = currentPhase.truncatingRemainder(dividingBy: twoPi)
                        if normalizedPhase < 0 { normalizedPhase += twoPi }
                        sample = normalizedPhase < .pi ? 1.0 : -1.0
                    case .sawtooth:
                        var normalizedPhase = currentPhase.truncatingRemainder(dividingBy: twoPi)
                        if normalizedPhase < 0 { normalizedPhase += twoPi }
                        sample = 2.0 * (normalizedPhase / twoPi) - 1.0
                    case .triangle:
                        var normalizedPhase = currentPhase.truncatingRemainder(dividingBy: twoPi)
                        if normalizedPhase < 0 { normalizedPhase += twoPi }
                        let normalized = normalizedPhase / twoPi
                        sample = 4.0 * abs(normalized - 0.5) - 1.0
                    }

                    let y = midY - CGFloat(sample * Double(amplitude)) * (size.height * 0.4)

                    if x == 0 {
                        path.move(to: CGPoint(x: x, y: y))
                    } else {
                        path.addLine(to: CGPoint(x: CGFloat(x), y: y))
                    }
                }

                let traceColor = isPlaying
                    ? Color(red: 0.45, green: 1.0, blue: 0.55)
                    : Color(red: 0.35, green: 0.65, blue: 0.40)

                // Multi-pass stroke for analog phosphor glow.
                context.stroke(path, with: .color(traceColor.opacity(0.16)), lineWidth: 7.0)
                context.stroke(path, with: .color(traceColor.opacity(0.45)), lineWidth: 3.2)
                context.stroke(path, with: .color(traceColor.opacity(0.95)), lineWidth: 1.3)
                drawWavelengthIndicator(context: context, size: size, wavelengthPoints: CGFloat(wavelengthPoints))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(wavelengthText)
                    .font(.readout(size: 9, weight: .medium))
                    .foregroundStyle(.green.opacity(0.9))
            }
            .padding(4)
        }
    }

    private var wavelengthText: String {
        let wavelengthMeters = speedOfSoundMetersPerSecond / max(Double(frequency), 1)
        if wavelengthMeters >= 1.0 {
            return "λ = \(wavelengthMeters.formatted(.number.precision(.fractionLength(2)))) m"
        }
        let wavelengthCm = wavelengthMeters * 100
        if wavelengthCm >= 1.0 {
            return "λ = \(wavelengthCm.formatted(.number.precision(.fractionLength(1)))) cm"
        }
        return "λ = \((wavelengthMeters * 1000).formatted(.number.precision(.fractionLength(1)))) mm"
    }

    private func drawDistanceGrid(
        context: GraphicsContext,
        size: CGSize,
        pointsPerMillimeter: CGFloat,
        totalDistanceMm: Double,
        startDistanceMm: Double
    ) {
        let gridMinor = Color.green.opacity(0.10)
        let gridMajor = Color.green.opacity(0.24)
        let centerLineColor = Color.green.opacity(0.34)
        let midY = size.height / 2

        // Horizontal center line.
        var hPath = Path()
        hPath.move(to: CGPoint(x: 0, y: midY))
        hPath.addLine(to: CGPoint(x: size.width, y: midY))
        context.stroke(hPath, with: .color(centerLineColor), lineWidth: 1.1)

        // Distance-based vertical grid (major + minor divisions).
        let majorIntervalMm: Double
        if totalDistanceMm <= 20 {
            majorIntervalMm = 2.0
        } else if totalDistanceMm <= 60 {
            majorIntervalMm = 5.0
        } else if totalDistanceMm <= 120 {
            majorIntervalMm = 10.0
        } else {
            majorIntervalMm = 20.0
        }
        let minorIntervalMm = majorIntervalMm / 5.0

        let firstIndex = floor(startDistanceMm / minorIntervalMm)
        var gridDistanceMm = firstIndex * minorIntervalMm
        while gridDistanceMm <= startDistanceMm + totalDistanceMm {
            let xMm = gridDistanceMm - startDistanceMm
            let x = CGFloat(xMm) * pointsPerMillimeter
            guard x >= 0 && x <= size.width else {
                gridDistanceMm += minorIntervalMm
                continue
            }
            let majorRatio = gridDistanceMm / majorIntervalMm
            let isMajor = abs(majorRatio.rounded() - majorRatio) < 0.001
            var vPath = Path()
            vPath.move(to: CGPoint(x: x, y: 0))
            vPath.addLine(to: CGPoint(x: x, y: size.height))
            context.stroke(vPath, with: .color(isMajor ? gridMajor : gridMinor), lineWidth: isMajor ? 0.75 : 0.4)
            gridDistanceMm += minorIntervalMm
        }

        // Horizontal divisions (8 major rows, each split into 5 minor rows).
        let majorRows = 8
        let majorStep = size.height / CGFloat(majorRows)
        let minorStep = majorStep / 5.0
        var y = minorStep
        while y < size.height {
            let rowRatio = y / majorStep
            let isMajor = abs(rowRatio.rounded() - rowRatio) < 0.001
            var hLinePath = Path()
            hLinePath.move(to: CGPoint(x: 0, y: y))
            hLinePath.addLine(to: CGPoint(x: size.width, y: y))
            context.stroke(hLinePath, with: .color(isMajor ? gridMajor : gridMinor), lineWidth: isMajor ? 0.7 : 0.35)
            y += minorStep
        }
    }

    private func drawWavelengthIndicator(context: GraphicsContext, size: CGSize, wavelengthPoints: CGFloat) {
        // Draw a wavelength indicator at the bottom if wavelength fits in view
        guard wavelengthPoints > 20 && wavelengthPoints < size.width else { return }

        let indicatorY = size.height - 8
        let startX: CGFloat = 10

        // Arrow line for one wavelength
        var arrowPath = Path()
        arrowPath.move(to: CGPoint(x: startX, y: indicatorY))
        arrowPath.addLine(to: CGPoint(x: startX + wavelengthPoints, y: indicatorY))

        // Left arrow head
        arrowPath.move(to: CGPoint(x: startX + 4, y: indicatorY - 3))
        arrowPath.addLine(to: CGPoint(x: startX, y: indicatorY))
        arrowPath.addLine(to: CGPoint(x: startX + 4, y: indicatorY + 3))

        // Right arrow head
        arrowPath.move(to: CGPoint(x: startX + wavelengthPoints - 4, y: indicatorY - 3))
        arrowPath.addLine(to: CGPoint(x: startX + wavelengthPoints, y: indicatorY))
        arrowPath.addLine(to: CGPoint(x: startX + wavelengthPoints - 4, y: indicatorY + 3))

        context.stroke(arrowPath, with: .color(.green.opacity(0.75)), lineWidth: 1)
    }
}

// MARK: - Piano Input View

/// Compact one-octave piano keyboard. White keys fill the full width;
/// black keys overlay at 60 % height. Tapping any key calls `onNoteSelected`.
private struct PianoInputView: View {
    let octave: Int
    let selectedNote: MusicalNote?
    var accent: Color = .green
    let onNoteSelected: (MusicalNote) -> Void

    private let whiteNames: [MusicalNote.Name] = [.C, .D, .E, .F, .G, .A, .B]
    // (index of white key to the left, note name)
    private let blackKeys: [(Int, MusicalNote.Name)] = [
        (0, .Cs), (1, .Ds), (3, .Fs), (4, .Gs), (5, .As)
    ]

    var body: some View {
        GeometryReader { geo in
            let spacing: CGFloat = 1
            let whiteW = (geo.size.width - spacing * 6) / 7
            let blackW = whiteW * 0.62
            let blackH = geo.size.height * 0.60

            // Canvas renders all keys in one pass — avoids the ZStack+offset
            // hit-testing bug where .offset moves pixels but not the tap region.
            Canvas { ctx, size in
                for i in 0..<7 {
                    let note = MusicalNote(name: whiteNames[i], octave: octave)
                    let isSelected = selectedNote == note
                    let x = CGFloat(i) * (whiteW + spacing)
                    let rect = CGRect(x: x, y: 0, width: whiteW, height: size.height)
                    let path = Path(roundedRect: rect, cornerRadius: 3, style: .continuous)
                    ctx.fill(path, with: .color(isSelected ? accent.opacity(0.75) : Color.white))
                    ctx.stroke(path, with: .color(.black.opacity(0.25)), lineWidth: 0.5)
                    if isSelected {
                        let r: CGFloat = 3
                        let dot = Path(ellipseIn: CGRect(
                            x: x + whiteW / 2 - r, y: size.height - 4 - r * 2,
                            width: r * 2, height: r * 2))
                        ctx.fill(dot, with: .color(.black))
                    }
                }
                for (leftIdx, name) in blackKeys {
                    let note = MusicalNote(name: name, octave: octave)
                    let isSelected = selectedNote == note
                    let xPos = CGFloat(leftIdx) * (whiteW + spacing) + whiteW + spacing / 2 - blackW / 2
                    let rect = CGRect(x: xPos, y: 0, width: blackW, height: blackH)
                    let path = Path(roundedRect: rect, cornerRadius: 2, style: .continuous)
                    ctx.fill(path, with: .color(isSelected ? accent : Color.black))
                }
            }
            // Single gesture checks black keys first (they sit on top visually).
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onEnded { value in
                        let hit = value.location
                        for (leftIdx, name) in blackKeys {
                            let xPos = CGFloat(leftIdx) * (whiteW + spacing) + whiteW + spacing / 2 - blackW / 2
                            if CGRect(x: xPos, y: 0, width: blackW, height: blackH).contains(hit) {
                                onNoteSelected(MusicalNote(name: name, octave: octave))
                                return
                            }
                        }
                        for i in 0..<7 {
                            let xPos = CGFloat(i) * (whiteW + spacing)
                            if CGRect(x: xPos, y: 0, width: whiteW, height: geo.size.height).contains(hit) {
                                onNoteSelected(MusicalNote(name: whiteNames[i], octave: octave))
                                return
                            }
                        }
                    }
            )
        }
    }
}

// MARK: - Tone Generator Widget View

struct ToneGeneratorWidget: View {
    @State private var toneGenerator = ToneGenerator()
    @Environment(\.designAccent) private var accent
    @Environment(\.ferriteLine) private var ferriteLine
    @State private var showFullscreenOscilloscope = false
    @State private var gestureZoomX: CGFloat = 1
    @State private var gestureZoomY: CGFloat = 1
    @State private var gestureStartZoomX: CGFloat?
    @State private var gestureStartZoomY: CGFloat?
    var gestureMode: ChartGestureMode = .passive
    var onOpenFullScreen: () -> Void = {}
    private let outerPadding: CGFloat = 10
    private let minOscilloscopeHeight: CGFloat = 50

    private enum InputMode: String {
        case hz = "Hz"
        case piano = "Piano"
    }

    // Persistence: survive app re-launches, follow the TweaksPanelView raw-value pattern.
    @AppStorage(PersistenceKeys.ToneGenerator.inputMode)   private var inputModeRaw: String = InputMode.hz.rawValue
    @AppStorage(PersistenceKeys.ToneGenerator.pianoOctave) private var pianoOctave: Int = 4
    @AppStorage(PersistenceKeys.ToneGenerator.selectedMidi) private var selectedMidi: Int = -1
    @AppStorage(PersistenceKeys.ToneGenerator.frequency)   private var storedFrequency: Double = 1000.0
    @AppStorage(PersistenceKeys.ToneGenerator.amplitude)   private var storedAmplitude: Double = 0.5
    @AppStorage(PersistenceKeys.ToneGenerator.waveform)    private var storedWaveformRaw: String = ToneGenerator.Waveform.sine.rawValue

    // Runtime-only: restored from selectedMidi on onAppear.
    @State private var selectedNote: MusicalNote? = nil

    /// Computed access to the typed enum backed by @AppStorage.
    private var inputMode: InputMode { InputMode(rawValue: inputModeRaw) ?? .hz }

    /// Explicit Binding used by Picker so the set path can run side-effects
    /// (pre-select nearest note when switching to piano mode).
    private var inputModeBinding: Binding<InputMode> {
        Binding(
            get: { InputMode(rawValue: inputModeRaw) ?? .hz },
            set: { [self] newMode in
                inputModeRaw = newMode.rawValue
                if newMode == .piano {
                    let nearest = MusicalNote.nearest(to: toneGenerator.frequency)
                    selectedNote = nearest
                    selectedMidi = nearest.midiNote
                    pianoOctave  = nearest.octave
                }
            }
        )
    }

    // Preset frequencies
    private let presetFrequencies: [(String, Float)] = [
        (String(format: "%.1f", locale: .current, 31.5), 31.5),
        ("63", 63),
        ("125", 125),
        ("250", 250),
        ("500", 500),
        ("1k", 1000),
        ("2k", 2000),
        ("4k", 4000),
        ("8k", 8000),
        ("16k", 16000)
    ]

    /// Which controls fit. The frequency and the play button always do;
    /// the rest arrives step by step as the card grows.
    private struct ToneLayout: Equatable {
        var showsScope: Bool
        var showsInput: Bool
        var showsPresetsOnly: Bool
        var showsWaveVolume: Bool
        var numberSize: CGFloat

        init(_ s: CGSize) {
            showsScope = s.height >= 360
            showsInput = s.height >= 300
            showsPresetsOnly = !showsInput && s.height >= 170
            showsWaveVolume = s.height >= 220 && s.width >= 240
            numberSize = s.height >= 150 ? 30 : 24
        }
    }

    /// Span of the Home Screen tile, `nil` anywhere else. The full-screen
    /// and dashboard tone generator keep the legacy UI below.
    @Environment(\.homeSpan) private var homeSpan
    /// When the current playback started (for the elapsed-time readout).
    @State private var playStartedAt: Date? = nil

    var body: some View {
        Group {
            if let span = homeSpan, gestureMode != .fullScreen {
                homeContent(span: span)
            } else {
                GeometryReader { geo in
                    let layout = ToneLayout(geo.size)
                    content(layout)
                        .animation(.widgetReflow, value: layout)
                }
            }
        }
        .onAppear {
            // Restore synthesis parameters from last session.
            toneGenerator.frequency = Float(storedFrequency)
            toneGenerator.amplitude = Float(storedAmplitude)
            toneGenerator.waveform  = ToneGenerator.Waveform(rawValue: storedWaveformRaw) ?? .sine
            // Restore the last tapped piano note from its persisted MIDI number.
            if selectedMidi >= 12 && selectedMidi <= 119 {
                let octave   = selectedMidi / 12 - 1
                let semitone = selectedMidi % 12
                if let name = MusicalNote.Name(rawValue: semitone) {
                    selectedNote = MusicalNote(name: name, octave: octave)
                }
            }
        }
        .onChange(of: toneGenerator.frequency) { _, v in storedFrequency = Double(v) }
        .onChange(of: toneGenerator.amplitude) { _, v in storedAmplitude = Double(v) }
        .onChange(of: toneGenerator.waveform)  { _, v in storedWaveformRaw = v.rawValue }
        .onChange(of: toneGenerator.isPlaying) { _, playing in
            playStartedAt = playing ? Date() : nil
        }
        .onDisappear {
            toneGenerator.stop()
        }
        .fullScreenCover(isPresented: $showFullscreenOscilloscope) {
            WaveformFullscreenView(
                frequency: toneGenerator.frequency,
                amplitude: toneGenerator.amplitude,
                waveform: toneGenerator.waveform,
                isPlaying: toneGenerator.isPlaying
            )
        }
    }

    private var presetRow: some View {
                // Preset Buttons — octave centers. Trailing fade signals that the
                // row scrolls past the visible edge (16k lives off-screen).
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(presetFrequencies, id: \.1) { preset in
                            // 5 % relative tolerance so drag-release near a preset
                            // highlights correctly (1 Hz was too tight on the
                            // log-scaled slider).
                            let isSelected = abs(toneGenerator.frequency - preset.1) / preset.1 < 0.05
                            Button(action: {
                                toneGenerator.frequency = preset.1
                            }) {
                                Text(preset.0)
                                    .font(.caption2.weight(isSelected ? .semibold : .regular))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .background(Capsule().fill(isSelected ? AnyShapeStyle(toneTint) : AnyShapeStyle(Color.primary.opacity(0.07))))
                                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                                    .contentShape(Capsule())
                            }
                            .accessibilityLabel("\(preset.0) Hertz")
                        }
                    }
                    .padding(.trailing, 12)
                }
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black, location: 0.9),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .scrollIndicators(.hidden)
    }

    private func content(_ layout: ToneLayout) -> some View {
        VStack(spacing: 6) {
            // Oscilloscope
            if layout.showsScope {
            ZStack(alignment: .topTrailing) {
                OscilloscopeView(
                    frequency: toneGenerator.frequency,
                    amplitude: toneGenerator.amplitude,
                    waveform: toneGenerator.waveform,
                    isPlaying: toneGenerator.isPlaying
                )
                .frame(maxWidth: .infinity)
                .scaleEffect(x: gestureZoomX, y: gestureZoomY)
                // Grows into spare height on tall widgets instead of
                // leaving an empty band under the controls.
                .frame(minHeight: minOscilloscopeHeight, maxHeight: .infinity)
                .overlay {
                    ChartGestureOverlay(
                        mode: gestureMode,
                        onTap: {
                            if gestureMode == .homeScreen { onOpenFullScreen() }
                        },
                        onDoubleTap: {
                            gestureZoomX = 1
                            gestureZoomY = 1
                            gestureStartZoomX = nil
                            gestureStartZoomY = nil
                        },
                        onTouch: { value in
                            guard gestureMode == .fullScreen, value.touchCount == 2 else { return }
                            guard value.phase == .began || value.phase == .changed else {
                                if value.phase == .cancelled {
                                    gestureZoomX = gestureStartZoomX ?? gestureZoomX
                                    gestureZoomY = gestureStartZoomY ?? gestureZoomY
                                }
                                gestureStartZoomX = nil
                                gestureStartZoomY = nil
                                return
                            }
                            if value.phase == .began {
                                gestureStartZoomX = gestureZoomX
                                gestureStartZoomY = gestureZoomY
                            }
                            if value.kind == .horizontalPinch || value.kind == .pinch {
                                gestureZoomX = min(5, max(1, (gestureStartZoomX ?? gestureZoomX) * value.scaleX))
                            }
                            if value.kind == .verticalPinch || value.kind == .pinch {
                                gestureZoomY = min(5, max(1, (gestureStartZoomY ?? gestureZoomY) * value.scaleY))
                            }
                        }
                    )
                    .accessibilityHidden(true)
                }
                .overlay(alignment: .bottomTrailing) {
                    if gestureZoomX > 1.001 || gestureZoomY > 1.001 {
                        Button("Zurücksetzen") {
                            gestureZoomX = 1
                            gestureZoomY = 1
                            gestureStartZoomX = nil
                            gestureStartZoomY = nil
                        }
                        .font(.caption2.weight(.semibold))
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .padding(6)
                    }
                }
                .accessibilityAction(named: Text("Zurücksetzen")) {
                    gestureZoomX = 1
                    gestureZoomY = 1
                }
                .accessibilityAction(named: Text("Zeitbereich vergrößern")) {
                    gestureZoomX = min(5, gestureZoomX * 1.2)
                }
                .accessibilityAction(named: Text("Zeitbereich verkleinern")) {
                    gestureZoomX = max(1, gestureZoomX / 1.2)
                }
                .accessibilityAction(named: Text("Amplitudenbereich vergrößern")) {
                    gestureZoomY = min(5, gestureZoomY * 1.2)
                }
                .accessibilityAction(named: Text("Amplitudenbereich verkleinern")) {
                    gestureZoomY = max(1, gestureZoomY / 1.2)
                }
                MediaExpandButton(label: "Wellenansicht vergrößern") { showFullscreenOscilloscope = true }
                    .padding(2)
            }
            .transition(.widgetElement)
            }

            // Frequency Display — value and unit are a single typographic unit:
            // big mono number + small unit ("Hz" / "kHz"), no stray "k Hz" split.
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(frequencyValueText)
                    .font(.system(size: layout.numberSize, weight: .bold).monospacedDigit())
                    .foregroundStyle(toneGenerator.isPlaying ? toneTint : .primary)
                    .contentTransition(.numericText())
                Text(frequencyUnitText)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if !layout.showsInput || !layout.showsWaveVolume {
                    Button(action: onOpenFullScreen) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(toneTint)
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(toneTint.opacity(0.12)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Anpassen")
                }
            }

            if layout.showsPresetsOnly {
                presetRow.transition(.widgetElement)
            }

            if layout.showsInput {
            Group {
            // Input mode switch: Hz direct entry  /  Piano keyboard
            Picker("Eingabemodus", selection: inputModeBinding) {
                Text("Hz").tag(InputMode.hz)
                Text("Piano").tag(InputMode.piano)
            }
            .pickerStyle(.segmented)
            .frame(minHeight: 44)

            if inputMode == .hz {
                // Frequency Slider
                VStack(spacing: 4) {
                    Slider(
                        value: Binding(
                            get: { log10(toneGenerator.frequency) },
                            set: { toneGenerator.frequency = pow(10, $0) }
                        ),
                        in: log10(20)...log10(20000)
                    )
                    .tint(toneTint)

                    HStack {
                        Text("20")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("20k")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                presetRow
            } else {
                // Piano keyboard input
                VStack(spacing: 6) {
                    // Octave selector + selected-note label
                    HStack(spacing: 6) {
                        Text("Oct")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text("\(pianoOctave)")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .frame(minWidth: 14, alignment: .center)
                        Stepper("", value: $pianoOctave, in: 0...8)
                            .labelsHidden()
                            .onChange(of: pianoOctave) { _, newOctave in
                                // Clear highlight when the octave changes away from
                                // the note the user last tapped.
                                if selectedNote?.octave != newOctave {
                                    selectedNote = nil
                                    selectedMidi = -1
                                }
                            }
                        Spacer()
                        if let note = selectedNote {
                            Text(note.label)
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(accent)
                        }
                    }

                    // One-octave piano keyboard
                    PianoInputView(octave: pianoOctave, selectedNote: selectedNote, accent: accent) { note in
                        selectedNote  = note
                        selectedMidi  = note.midiNote   // persist across relaunches
                        toneGenerator.frequency = note.frequency
                    }
                    .frame(height: 64)
                }
            }
            }
            .transition(.widgetElement)
            }

            // Waveform and Volume
            if layout.showsWaveVolume {
            HStack(spacing: 12) {
                // Waveform Picker
                Picker("", selection: $toneGenerator.waveform) {
                    ForEach(ToneGenerator.Waveform.allCases, id: \.self) { waveform in
                        Text(waveform.rawValue).tag(waveform)
                    }
                }
                .pickerStyle(.menu)
                .frame(width: 100)

                // Volume Slider
                HStack(spacing: 4) {
                    Image(systemName: "speaker.fill")
                        .font(.caption)
                        .foregroundStyle(.gray)
                    // sqrt/square mapping: slider position is perceptually linear
                    // (loudness ≈ amplitude²); stored value remains 0…1 amplitude
                    Slider(
                        value: Binding(
                            get: { sqrt(max(0, toneGenerator.amplitude)) },
                            set: { toneGenerator.amplitude = $0 * $0 }
                        ),
                        in: 0...1
                    )
                    .tint(toneTint)
                    .frame(width: 80)
                    .accessibilityLabel("Lautstärke")
                    Image(systemName: "speaker.wave.3.fill")
                        .font(.caption)
                        .foregroundStyle(.gray)
                }
            }
            .transition(.widgetElement)
            }

            Spacer(minLength: 0)

            // Play/Stop Button
            Button(action: {
                toneGenerator.toggle()
            }) {
                if layout.showsWaveVolume {
                    Label(toneGenerator.isPlaying ? "Stopp" : "Abspielen",
                          systemImage: toneGenerator.isPlaying ? "stop.fill" : "play.fill")
                        .contentTransition(.symbolEffect(.replace))
                } else {
                    VStack(spacing: 1) {
                        Label(toneGenerator.isPlaying ? "Stopp" : "Abspielen",
                              systemImage: toneGenerator.isPlaying ? "stop.fill" : "play.fill")
                            .contentTransition(.symbolEffect(.replace))
                        Text("\(toneGenerator.waveform.rawValue) · \(Int((toneGenerator.amplitude * 100).rounded()))%")
                            .font(.caption2.weight(.medium))
                            .lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .buttonStyle(.glassWidget(toneGenerator.isPlaying ? FerriteStatus.recording : toneTint, prominent: true))
        }
        .padding(.horizontal, outerPadding)
        .padding(.vertical, outerPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - Home Screen

    /// At most three presets on the Home tile (from the regular preset list).
    private static let homePresetFrequencies: [Float] = [125, 1000, 4000]

    /// Home tile, laid out by span. Frequency hero with title block (waveform name as subtitle), one
    /// Start/Stopp button; from 2×3 a capped wave drawing; tall sizes add
    /// output level, elapsed time and up to three preset rows. No piano,
    /// volume slider or waveform picker here (they live in the full-screen
    /// tone generator).
    private func homeContent(span: HomeSpan) -> some View {
        let layoutClass = span.layoutClass
        return Group {
            switch layoutClass {
            case .icon:
                homePlayButton(iconOnly: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .strip:
                HStack(spacing: FerriteSpace.s) {
                    homeFrequencyHero(size: 22)
                    Spacer(minLength: FerriteSpace.xs)
                    homePlayButton(iconOnly: true)
                }
                .padding(.horizontal, FerriteSpace.s)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .column:
                VStack(spacing: FerriteSpace.xs) {
                    homeFrequencyHero(size: 22)
                    homeWaveformName
                    Spacer(minLength: 0)
                    homePlayButton(iconOnly: true)
                }
                .padding(FerriteSpace.xs)
            case .compact:
                VStack(spacing: FerriteSpace.s) {
                    homeHeroRow(size: 28)
                    if span.rows >= 3 {
                        homeScope
                    } else {
                        Spacer(minLength: 0)
                    }
                    homePlayButton(iconOnly: false)
                }
                .padding(FerriteSpace.s)
            case .wide:
                HStack(alignment: .center, spacing: FerriteSpace.m) {
                    VStack(alignment: .leading, spacing: FerriteSpace.xxs) {
                        HomeWidgetTitleCaption(title: homeTitle, subtitle: toneGenerator.waveform.homeDisplayName, tint: toneTint)
                            .accessibilityHidden(true)
                        homeFrequencyHero(size: 30)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    homeScope
                    homePlayButton(iconOnly: false)
                        .frame(width: 112)
                }
                .padding(FerriteSpace.s)
            case .tall, .large:
                VStack(spacing: FerriteSpace.s) {
                    homeHeroRow(size: 34)
                    // A 4-row column is filled with readouts and presets;
                    // the wave drawing joins from 5 rows (or on the wide
                    // large tile), capped so it never just stretches.
                    if layoutClass == .large || span.rows >= 5 {
                        homeScope
                    }
                    homeInfoSection(horizontal: layoutClass == .large)
                    homePresetList(horizontal: layoutClass == .large)
                    Spacer(minLength: 0)
                    homePlayButton(iconOnly: false)
                }
                .padding(outerPadding)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.widgetReflow, value: layoutClass)
        // .contain keeps Start/Stopp and the presets as their own buttons.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: homeAccessibilityLabel))
    }

    /// "440" + "Hz" / "1,0" + "kHz" for the current frequency.
    private var homeFrequency: (value: String, unit: String) {
        Self.homeFrequencyParts(Double(toneGenerator.frequency))
    }

    /// Home frequency formatting: whole Hz below 1 kHz (one decimal only for
    /// fractional values under 100 Hz, e.g. "31,5"), kHz with one decimal
    /// from 1 kHz. Locale decimal separator, no grouping.
    static func homeFrequencyParts(_ hz: Double, locale: Locale = .autoupdatingCurrent) -> (value: String, unit: String) {
        guard hz.isFinite, hz > 0 else { return (LevelFormatter.placeholder, "Hz") }
        if hz.rounded() >= 1000 {
            let kHz = (hz / 100).rounded() / 10
            let text = kHz.formatted(.number.precision(.fractionLength(1)).grouping(.never).locale(locale))
            return (text, "kHz")
        }
        let digits = (hz < 100 && hz.rounded() != hz) ? 1 : 0
        let text = hz.formatted(.number.precision(.fractionLength(digits)).grouping(.never).locale(locale))
        return (text, "Hz")
    }

    /// "Tongenerator, 440 Hertz, Sinus, gestoppt".
    private var homeAccessibilityLabel: String {
        let frequency = homeFrequency
        let spokenFrequency = frequency.value == LevelFormatter.placeholder
            ? frequency.value
            : "\(frequency.value) \(LevelFormatter.spokenUnit(frequency.unit))"
        let state = toneGenerator.isPlaying
            ? String(localized: "home_widget.tone_generator.state.playing", defaultValue: "spielt")
            : String(localized: "home_widget.tone_generator.state.stopped", defaultValue: "gestoppt")
        return [
            homeTitle,
            spokenFrequency,
            toneGenerator.waveform.homeDisplayName,
            state,
        ].joined(separator: ", ")
    }

    private func homeFrequencyHero(size: CGFloat) -> some View {
        let frequency = homeFrequency
        return HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(verbatim: frequency.value)
                .widgetHeroFont(size: size)
                .foregroundStyle(toneGenerator.isPlaying ? toneTint : Color.primary)
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(verbatim: frequency.unit)
                .font(.widgetUnit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .accessibilityHidden(true)
    }

    private var homeWaveformName: some View {
        Text(verbatim: toneGenerator.waveform.homeDisplayName)
            .font(.widgetCaption(weight: .medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .accessibilityHidden(true)
    }

    private var homeTitle: String {
        String(localized: "home_widget.tone_generator.title", defaultValue: "Tongenerator")
    }

    /// Frequency hero leading; title block trailing with the waveform name as
    /// subtitle (caption line above the hero when it does not fit).
    private func homeHeroRow(size: CGFloat) -> some View {
        HomeWidgetHeroRow(title: homeTitle, subtitle: toneGenerator.waveform.homeDisplayName, tint: toneTint) {
            homeFrequencyHero(size: size)
        }
        .accessibilityHidden(true)
    }

    /// Start (play.fill) while stopped, Stopp (stop.fill) while playing,
    /// bound to the generator's real state.
    private func homePlayButton(iconOnly: Bool) -> some View {
        let isPlaying = toneGenerator.isPlaying
        let title = isPlaying
            ? String(localized: "home_widget.tone_generator.stop", defaultValue: "Stopp")
            : String(localized: "home_widget.tone_generator.start", defaultValue: "Start")
        let symbol = isPlaying ? "stop.fill" : "play.fill"
        let tint = isPlaying ? FerriteStatus.recording : toneTint
        return Group {
            if iconOnly {
                Button {
                    toneGenerator.toggle()
                } label: {
                    Image(systemName: symbol)
                        .font(.system(.body, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(tint.gradient))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    toneGenerator.toggle()
                } label: {
                    Label(title, systemImage: symbol)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.glassWidget(tint, prominent: true))
            }
        }
        .accessibilityLabel(Text(verbatim: title))
    }

    /// Decorative wave drawing, capped at 120pt; a tap opens the feature.
    private var homeScope: some View {
        OscilloscopeView(
            frequency: toneGenerator.frequency,
            amplitude: toneGenerator.amplitude,
            waveform: toneGenerator.waveform,
            isPlaying: toneGenerator.isPlaying
        )
        .frame(maxWidth: .infinity)
        .frame(minHeight: 44, maxHeight: 120)
        .overlay {
            ChartGestureOverlay(
                mode: gestureMode,
                onTap: {
                    if gestureMode == .homeScreen { onOpenFullScreen() }
                }
            )
        }
        .accessibilityHidden(true)
        .transition(.widgetElement)
    }

    /// Output level (dBFS of the set amplitude) and elapsed play time.
    @ViewBuilder
    private func homeInfoSection(horizontal: Bool) -> some View {
        if horizontal {
            HStack(spacing: FerriteSpace.l) {
                homeOutputLevelRow
                homeElapsedRow
            }
        } else {
            VStack(spacing: FerriteSpace.xs) {
                homeOutputLevelRow
                homeElapsedRow
            }
        }
    }

    private var homeOutputLevelText: String {
        let amplitude = toneGenerator.amplitude
        let level: Float? = amplitude > 0 ? 20 * log10(amplitude) : nil
        return LevelFormatter.value(level, unit: "dBFS")
    }

    private var homeOutputLevelRow: some View {
        homeInfoRow(String(localized: "home_widget.tone_generator.output_level", defaultValue: "Ausgangspegel")) {
            Text(verbatim: homeOutputLevelText)
        }
    }

    private var homeElapsedRow: some View {
        homeInfoRow(String(localized: "home_widget.tone_generator.elapsed", defaultValue: "Laufzeit")) {
            if let start = playStartedAt, toneGenerator.isPlaying {
                Text(start, style: .timer)
            } else {
                Text(verbatim: LevelFormatter.placeholder)
            }
        }
    }

    private func homeInfoRow<Value: View>(_ title: String, @ViewBuilder value: () -> Value) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: FerriteSpace.s) {
            Text(verbatim: title)
                .font(.widgetCaption())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Spacer(minLength: FerriteSpace.xs)
            // The value outranks the caption so "-6,0 dBFS" is never cut to
            // "-6,0 dB…"; the caption scales down first.
            value()
                .font(.widgetCaption(weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .layoutPriority(1)
        }
        .accessibilityElement(children: .combine)
    }

    /// Up to three preset frequencies: rows on the tall column, a single
    /// row of chips on the large tile.
    @ViewBuilder
    private func homePresetList(horizontal: Bool) -> some View {
        if horizontal {
            HStack(spacing: FerriteSpace.s) {
                ForEach(Self.homePresetFrequencies, id: \.self) { frequency in
                    homePresetButton(frequency, isRow: false)
                }
            }
        } else {
            VStack(spacing: FerriteSpace.xs) {
                ForEach(Self.homePresetFrequencies, id: \.self) { frequency in
                    homePresetButton(frequency, isRow: true)
                }
            }
        }
    }

    private func homePresetButton(_ frequency: Float, isRow: Bool) -> some View {
        let isSelected = abs(toneGenerator.frequency - frequency) / frequency < 0.005
        let parts = Self.homeFrequencyParts(Double(frequency))
        return Button {
            toneGenerator.frequency = frequency
        } label: {
            HStack(spacing: FerriteSpace.xs) {
                Text(verbatim: parts.value + LevelFormatter.valueUnitSeparator + parts.unit)
                    .font(.widgetCaption(weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if isRow {
                    Spacer(minLength: 0)
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.widgetCaption(weight: .semibold))
                    }
                }
            }
            .padding(.horizontal, FerriteSpace.m)
            .frame(maxWidth: .infinity, minHeight: 32)
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .background(Capsule().fill(isSelected ? AnyShapeStyle(toneTint) : AnyShapeStyle(Color.primary.opacity(0.07))))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: "\(parts.value) \(LevelFormatter.spokenUnit(parts.unit))"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var frequencyValueText: String {
        if toneGenerator.frequency >= 1000 {
            return (toneGenerator.frequency / 1000).formatted(.number.precision(.fractionLength(2)))
        } else if toneGenerator.frequency >= 100 {
            return toneGenerator.frequency.formatted(.number.precision(.fractionLength(1)))
        } else {
            return toneGenerator.frequency.formatted(.number.precision(.fractionLength(2)))
        }
    }

    private var toneTint: Color { AudioWidgetType.toneGenerator.glassTint }

    private var frequencyUnitText: String {
        toneGenerator.frequency >= 1000 ? "kHz" : "Hz"
    }
}

private struct WaveformFullscreenView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var movementManager = OscilloscopeMovementManager()
    @State private var zoomX: CGFloat = 1
    @State private var zoomY: CGFloat = 1
    @State private var startZoomX: CGFloat?
    @State private var startZoomY: CGFloat?

    let frequency: Float
    let amplitude: Float
    let waveform: ToneGenerator.Waveform
    let isPlaying: Bool

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()

            GeometryReader { geometry in
                let isPortrait = geometry.size.height > geometry.size.width
                let landscapeWidth = isPortrait ? geometry.size.height : geometry.size.width
                let landscapeHeight = isPortrait ? geometry.size.width : geometry.size.height
                let axis: OscilloscopeMovementManager.MotionAxis = isPortrait ? .deviceY : .deviceX

                OscilloscopeView(
                    frequency: frequency,
                    amplitude: amplitude,
                    waveform: waveform,
                    isPlaying: isPlaying,
                    layoutMode: .fill,
                    tiltOffsetNormalized: movementManager.isActive ? movementManager.scrollOffset : 0
                )
                .scaleEffect(x: zoomX, y: zoomY)
                .frame(width: landscapeWidth, height: landscapeHeight)
                .overlay {
                    ChartGestureOverlay(
                        mode: .fullScreen,
                        onDoubleTap: {
                            zoomX = 1
                            zoomY = 1
                            startZoomX = nil
                            startZoomY = nil
                        },
                        onTouch: { value in
                            guard value.touchCount == 2 else { return }
                            guard value.phase == .began || value.phase == .changed else {
                                if value.phase == .cancelled {
                                    zoomX = startZoomX ?? zoomX
                                    zoomY = startZoomY ?? zoomY
                                }
                                startZoomX = nil
                                startZoomY = nil
                                return
                            }
                            if value.phase == .began {
                                startZoomX = zoomX
                                startZoomY = zoomY
                            }
                            if value.kind == .horizontalPinch || value.kind == .pinch {
                                zoomX = min(5, max(1, (startZoomX ?? zoomX) * value.scaleX))
                            }
                            if value.kind == .verticalPinch || value.kind == .pinch {
                                zoomY = min(5, max(1, (startZoomY ?? zoomY) * value.scaleY))
                            }
                        }
                    )
                    .accessibilityHidden(true)
                }
                .overlay(alignment: .bottomTrailing) {
                    if zoomX > 1.001 || zoomY > 1.001 {
                        Button("Zurücksetzen") {
                            zoomX = 1
                            zoomY = 1
                            startZoomX = nil
                            startZoomY = nil
                        }
                        .font(.caption2.weight(.semibold))
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .padding(6)
                    }
                }
                .accessibilityAction(named: Text("Zurücksetzen")) {
                    zoomX = 1
                    zoomY = 1
                }
                .accessibilityAction(named: Text("Zeitbereich vergrößern")) {
                    zoomX = min(5, zoomX * 1.2)
                }
                .accessibilityAction(named: Text("Zeitbereich verkleinern")) {
                    zoomX = max(1, zoomX / 1.2)
                }
                .accessibilityAction(named: Text("Amplitudenbereich vergrößern")) {
                    zoomY = min(5, zoomY * 1.2)
                }
                .accessibilityAction(named: Text("Amplitudenbereich verkleinern")) {
                    zoomY = max(1, zoomY / 1.2)
                }
                .rotationEffect(.degrees(isPortrait ? 90 : 0))
                .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                .onAppear {
                    movementManager.setAxis(axis)
                }
                .onChange(of: isPortrait) { _, newValue in
                    movementManager.setAxis(newValue ? .deviceY : .deviceX)
                }
            }
            .ignoresSafeArea()

            HStack(spacing: 8) {
                if movementManager.isAvailable {
                    if movementManager.isActive {
                        Button(action: { movementManager.calibrate() }) {
                            Image(systemName: "scope")
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.85))
                                .frame(width: 28, height: 28)
                                .background(Circle().fill(Color.black.opacity(0.55)))
                        }
                        .accessibilityLabel("Bewegungssteuerung kalibrieren")

                        ZStack {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color.white.opacity(0.15))
                                .frame(width: 30, height: 4)

                            Circle()
                                .fill(Color.orange)
                                .frame(width: 5, height: 5)
                                .offset(x: CGFloat(movementManager.scrollOffset) * 12)
                        }
                        .frame(width: 30, height: 10)
                    }

                    Button(action: { movementManager.toggle() }) {
                        Image(systemName: "figure.walk.motion")
                            .font(.caption2)
                            .foregroundStyle(movementManager.isActive ? .orange : .white.opacity(0.55))
                            .frame(width: 28, height: 28)
                            .background(
                                Circle()
                                    .fill(movementManager.isActive
                                          ? Color.orange.opacity(0.22)
                                          : Color.black.opacity(0.55))
                            )
                            .overlay(
                                Circle()
                                    .stroke(movementManager.isActive ? Color.orange.opacity(0.6) : Color.clear, lineWidth: 1)
                            )
                    }
                    .accessibilityLabel(movementManager.isActive ? "Bewegungssteuerung deaktivieren" : "Bewegungssteuerung aktivieren")
                }

                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(.white.opacity(0.9))
                }
                .accessibilityLabel("Vollbild schließen")
            }
            .padding(.top, 16)
            .padding(.trailing, 16)
        }
        .statusBarHidden(true)
        .onDisappear {
            movementManager.stop()
        }
    }
}

// MARK: - Waveform display name

extension ToneGenerator.Waveform {
    /// Localized name for display. `rawValue` stays the persisted German
    /// identifier (`PersistenceKeys.ToneGenerator.waveform`).
    var homeDisplayName: String {
        switch self {
        case .sine:     return String(localized: "home_widget.tone_generator.waveform.sine", defaultValue: "Sinus")
        case .square:   return String(localized: "home_widget.tone_generator.waveform.square", defaultValue: "Rechteck")
        case .sawtooth: return String(localized: "home_widget.tone_generator.waveform.sawtooth", defaultValue: "Sägezahn")
        case .triangle: return String(localized: "home_widget.tone_generator.waveform.triangle", defaultValue: "Dreieck")
        }
    }
}
