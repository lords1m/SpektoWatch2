import AVFoundation
import SwiftUI
import UIKit

// MARK: - Access state

/// Thin wrapper over `AVAudioApplication` record permission so views can ask
/// *before* the engine triggers the system prompt (or fails silently).
enum MicrophoneAccess: Equatable {
    case undetermined
    case granted
    case denied

    static var current: MicrophoneAccess {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return .granted
        case .denied: return .denied
        default: return .undetermined
        }
    }

    /// UI tests and the synthetic test generator never touch the microphone.
    static var isBypassed: Bool {
#if DEBUG
        return UITestRuntime.useTestAudio
#else
        return false
#endif
    }

    static func request() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }
}

enum MicrophonePrompt: String, Identifiable {
    /// Explain why before the one-shot system prompt.
    case primer
    /// Access was denied earlier; only Settings can fix it.
    case denied

    var id: String { rawValue }
}

// MARK: - Sheet

/// Pre-permission explainer and denied-state recovery in one sheet. Flips from
/// `.primer` to `.denied` in place when the user declines the system prompt,
/// and calls `onGranted` as soon as access is available (including after the
/// user returns from Settings).
struct MicrophonePermissionSheet: View {
    let onGranted: () -> Void

    @State private var kind: MicrophonePrompt
    @State private var isRequesting = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.designAccent) private var accent
    @Environment(\.ferriteLine) private var ferriteLine

    init(kind: MicrophonePrompt, onGranted: @escaping () -> Void) {
        _kind = State(initialValue: kind)
        self.onGranted = onGranted
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Image(systemName: kind == .primer ? "mic.fill" : "mic.slash.fill")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(kind == .primer ? ferriteLine.onColor : Color.white)
                        .frame(width: 72, height: 72)
                        .background(Circle().fill(kind == .primer ? accent : FerriteStatus.recording))
                        .contentTransition(.symbolEffect(.replace))
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 8) {
                        Text(kind == .primer
                             ? LocalizedStringKey("Zum Messen braucht SpektoWatch das Mikrofon")
                             : LocalizedStringKey("Mikrofonzugriff ist deaktiviert"))
                            .font(.title2.weight(.bold))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(kind == .primer
                             ? LocalizedStringKey("Schallpegel und Spektrum werden live aus dem Mikrofonsignal berechnet.")
                             : LocalizedStringKey("Ohne Mikrofon kann SpektoWatch keine Pegel messen. Du kannst den Zugriff jederzeit in den Einstellungen erlauben."))
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if kind == .primer {
                        VStack(alignment: .leading, spacing: 16) {
                            reasonRow(symbol: "waveform", title: "Live-Messung", detail: "Pegel, Spektrum und Spektrogramm in Echtzeit.")
                            reasonRow(symbol: "lock.fill", title: "Bleibt auf dem Gerät", detail: "Audio wird nicht hochgeladen. Gespeichert wird nur, was du selbst aufnimmst.")
                            reasonRow(symbol: "applewatch", title: "Apple Watch optional", detail: "Messungen per Watch nutzen deren Mikrofon.")
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 16) {
                            stepRow(number: 1, text: "Einstellungen öffnen")
                            stepRow(number: 2, text: "„Mikrofon“ einschalten")
                            stepRow(number: 3, text: "Zurück zu SpektoWatch – die Messung startet automatisch.")
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 32)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)

            VStack(spacing: 8) {
                Button(action: primaryAction) {
                    HStack(spacing: 8) {
                        if isRequesting { ProgressView().tint(ferriteLine.onColor) }
                        Text(kind == .primer ? LocalizedStringKey("Mikrofon erlauben") : LocalizedStringKey("Einstellungen öffnen"))
                    }
                    .font(.body.weight(.semibold))
                    .foregroundStyle(ferriteLine.onColor)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Capsule().fill(accent))
                }
                .buttonStyle(.plain)
                .disabled(isRequesting)
                .accessibilityIdentifier("microphonePermissionPrimaryButton")

                Button("Nicht jetzt") { dismiss() }
                    .font(.body.weight(.medium))
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .accessibilityIdentifier("microphonePermissionDismissButton")
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 8)
        }
        .background(FerriteColor.background.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .animation(.snappy(duration: 0.25), value: kind)
        .onChange(of: scenePhase) { _, phase in
            // Back from Settings with access granted: continue right away.
            guard phase == .active, kind == .denied, MicrophoneAccess.current == .granted else { return }
            onGranted()
        }
    }

    private func primaryAction() {
        switch kind {
        case .primer:
            isRequesting = true
            Task { @MainActor in
                let granted = await MicrophoneAccess.request()
                isRequesting = false
                if granted {
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    onGranted()
                } else {
                    kind = .denied
                }
            }
        case .denied:
            if let url = URL(string: UIApplication.openSettingsURLString) {
                openURL(url)
            }
        }
    }

    private func reasonRow(symbol: String, title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 36, height: 36)
                .background(Circle().fill(FerriteColor.surfaceSunken))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func stepRow(number: Int, text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(verbatim: "\(number)")
                .font(.subheadline.weight(.bold).monospacedDigit())
                .frame(width: 28, height: 28)
                .background(Circle().fill(FerriteColor.surfaceSunken))
                .accessibilityHidden(true)
            Text(text)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Gate modifier

/// Presents `MicrophonePermissionSheet` for a `MicrophonePrompt` and runs the
/// deferred action once access is granted.
struct MicrophonePermissionGate: ViewModifier {
    @Binding var prompt: MicrophonePrompt?
    @Binding var pendingAction: (() -> Void)?

    func body(content: Content) -> some View {
        content.sheet(item: $prompt, onDismiss: { pendingAction = nil }) { kind in
            MicrophonePermissionSheet(kind: kind) {
                let action = pendingAction
                pendingAction = nil
                prompt = nil
                // Let the sheet start dismissing before audio startup work.
                DispatchQueue.main.async { action?() }
            }
        }
    }
}

extension View {
    func microphonePermissionGate(prompt: Binding<MicrophonePrompt?>, pendingAction: Binding<(() -> Void)?>) -> some View {
        modifier(MicrophonePermissionGate(prompt: prompt, pendingAction: pendingAction))
    }
}
