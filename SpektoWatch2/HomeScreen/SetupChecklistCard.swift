import SwiftUI
import WatchConnectivity

/// First-run setup checklist on the Home Screen (Preply-style "Get started"):
/// microphone → calibration → Apple Watch (only when one is paired) → first
/// measurement. Each step ticks itself off from live state; the card can be
/// hidden and disappears once everything is done.
struct SetupChecklistCard: View {
    /// Opens Settings (calibration and Watch steps live there).
    let onOpenSettings: () -> Void

    @Environment(AppServices.self) private var services
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.designAccent) private var accent

    @AppStorage(PersistenceKeys.SetupChecklist.calibrationReviewed) private var calibrationReviewed = false
    @AppStorage(PersistenceKeys.SetupChecklist.dismissed) private var dismissed = false

    @State private var isExpanded = false
    @State private var microphoneAccess = MicrophoneAccess.current
    @State private var watchState = WatchPairingState.current
    @State private var microphonePrompt: MicrophonePrompt?
    @State private var pendingMicrophoneAction: (() -> Void)?

    enum Step: String, CaseIterable, Identifiable {
        case microphone, calibration, watch, firstMeasurement
        var id: String { rawValue }
    }

    private var steps: [Step] {
        Step.allCases.filter { $0 != .watch || watchState != .notPaired }
    }

    private func isDone(_ step: Step) -> Bool {
        switch step {
        case .microphone:
            return microphoneAccess == .granted
        case .calibration:
            return calibrationReviewed || hasCustomCalibration
        case .watch:
            return watchState == .appInstalled
        case .firstMeasurement:
            return !services.recordingManager.recordings.isEmpty
        }
    }

    private var hasCustomCalibration: Bool {
        guard let offset = services.audioEngine?.calibrationOffset else { return false }
        return abs(offset - CalibrationProvider.recommendedOffset()) > 0.05
    }

    private var doneCount: Int { steps.filter(isDone).count }
    private var nextStep: Step? { steps.first { !isDone($0) } }

    /// Visible until hidden or complete.
    var isVisible: Bool { !dismissed && nextStep != nil }

    var body: some View {
        if isVisible {
            card
                .microphonePermissionGate(prompt: $microphonePrompt, pendingAction: $pendingMicrophoneAction)
                .onChange(of: scenePhase) { _, phase in
                    guard phase == .active else { return }
                    refresh()
                }
                .onChange(of: microphonePrompt) { _, prompt in
                    if prompt == nil { refresh() }
                }
                .onAppear(perform: refresh)
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Einrichtung")
                        .font(.headline)
                    Text("\(doneCount) von \(steps.count) erledigt")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button {
                    withAnimation(.snappy(duration: 0.25)) { isExpanded.toggle() }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .bold))
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(FerriteColor.surfaceSunken))
                }
                .accessibilityLabel(isExpanded ? "Weniger anzeigen" : "Alle Schritte anzeigen")

                Button {
                    withAnimation(.snappy(duration: 0.25)) { dismissed = true }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(FerriteColor.surfaceSunken))
                }
                .accessibilityLabel("Einrichtung ausblenden")
                .accessibilityIdentifier("setupChecklistDismissButton")
            }
            .buttonStyle(.plain)

            ProgressView(value: Double(doneCount), total: Double(max(1, steps.count)))
                .tint(accent)
                .accessibilityHidden(true)

            VStack(spacing: 4) {
                ForEach(isExpanded ? steps : (nextStep.map { [$0] } ?? [])) { step in
                    stepRow(step)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
        .padding(14)
        .ferriteGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("setupChecklistCard")
    }

    private func stepRow(_ step: Step) -> some View {
        let done = isDone(step)
        let isNext = step == nextStep
        return HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(done ? accent : FerriteColor.surfaceSunken)
                    .frame(width: 30, height: 30)
                if done {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(FerriteColor.onAccent)
                } else {
                    Image(systemName: symbol(for: step))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isNext ? accent : .secondary)
                }
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(title(for: step))
                    .font(.subheadline.weight(.semibold))
                    .strikethrough(done, color: .secondary)
                    .foregroundStyle(done ? .secondary : .primary)
                if !done {
                    Text(detail(for: step))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !done, let actionTitle = actionTitle(for: step) {
                Button(actionTitle) { perform(step) }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(accent)
                    .accessibilityIdentifier("setupChecklistAction_\(step.rawValue)")
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityValue(done ? Text("Erledigt") : Text(""))
    }

    // MARK: - Step content

    private func symbol(for step: Step) -> String {
        switch step {
        case .microphone: return "mic.fill"
        case .calibration: return "dial.medium"
        case .watch: return "applewatch"
        case .firstMeasurement: return "record.circle"
        }
    }

    private func title(for step: Step) -> LocalizedStringKey {
        switch step {
        case .microphone: return "Mikrofon erlauben"
        case .calibration: return "Kalibrierung prüfen"
        case .watch: return "Apple Watch einrichten"
        case .firstMeasurement: return "Erste Messung aufnehmen"
        }
    }

    private func detail(for step: Step) -> LocalizedStringKey {
        switch step {
        case .microphone:
            return microphoneAccess == .denied
                ? "Zugriff ist deaktiviert – in den Einstellungen erlauben."
                : "Nötig für Pegel, Spektrum und Aufnahmen."
        case .calibration:
            return "Geräte-Standard übernehmen oder mit Kalibrator abgleichen."
        case .watch:
            return "SpektoWatch auf der Watch installieren, um am Handgelenk zu messen."
        case .firstMeasurement:
            return "Unten auf Aufnehmen tippen – gespeichert wird automatisch."
        }
    }

    private func actionTitle(for step: Step) -> LocalizedStringKey? {
        switch step {
        case .microphone: return microphoneAccess == .denied ? "Öffnen" : "Erlauben"
        case .calibration: return "Prüfen"
        case .watch: return "Öffnen"
        case .firstMeasurement: return nil
        }
    }

    private func perform(_ step: Step) {
        switch step {
        case .microphone:
            microphonePrompt = microphoneAccess == .denied ? .denied : .primer
        case .calibration:
            calibrationReviewed = true
            onOpenSettings()
        case .watch:
            onOpenSettings()
        case .firstMeasurement:
            break
        }
    }

    private func refresh() {
        microphoneAccess = MicrophoneAccess.current
        watchState = WatchPairingState.current
    }
}

/// Coarse Watch state for the checklist; WCSession must already be activated
/// by `WatchConnectivityManager` for `isPaired` to be meaningful.
enum WatchPairingState: Equatable {
    case notPaired
    case pairedWithoutApp
    case appInstalled

    static var current: WatchPairingState {
        guard WCSession.isSupported() else { return .notPaired }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired else { return .notPaired }
        return session.isWatchAppInstalled ? .appInstalled : .pairedWithoutApp
    }
}
