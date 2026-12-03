import AVFoundation
import SwiftUI
import UIKit

// MARK: - Home widget live state
//
// Live widgets show nothing useful while the engine is stopped or the
// microphone is blocked. Instead of a frozen chart or a bare "0", they show
// a placeholder that says why and offers the next step. All state is read
// on the main actor from `AudioEngine.engineStatus` (observable) and
// `AVAudioApplication.shared.recordPermission` (re-read on appear, on engine
// status changes and when the app becomes active, e.g. back from Settings).
// Nothing here touches the audio render thread and nothing requests
// permission; starting uses the existing `AudioEngine.startLiveMode()` path,
// which is what the control bar does.

/// What a live Home widget should show.
enum HomeWidgetLiveState: Equatable, Sendable {
    /// Engine running (or starting): show live content.
    case live
    /// Engine stopped (idle, or failed for a reason other than permission).
    case paused
    /// Microphone access denied in Settings.
    case microphoneDenied
    /// Running, but this widget has nothing to show (no recordings, no data
    /// for the selected source …). Set by the widget itself.
    case empty

    /// Derives the state from the engine status and the record permission.
    /// `.starting` counts as live so the placeholder doesn't flash while
    /// capture spins up. An engine that runs (test capture, Apple Watch
    /// source) is live even when the iPhone microphone is denied.
    init(engineStatus: EngineStatus, recordPermission: AVAudioApplication.recordPermission) {
        switch engineStatus {
        case .running, .starting:
            self = .live
        case .idle, .error:
            self = recordPermission == .denied ? .microphoneDenied : .paused
        }
    }

    /// Reads the current state. Main actor only (reads observable engine
    /// state and the system permission; cheap, no I/O, no prompt).
    @MainActor
    static func current(for audioEngine: AudioEngine) -> HomeWidgetLiveState {
        HomeWidgetLiveState(
            engineStatus: audioEngine.engineStatus,
            recordPermission: AVAudioApplication.shared.recordPermission
        )
    }

    var isLive: Bool { self == .live }
}

// MARK: - Placeholder

/// Compact placeholder for a Home widget that has no live content. Adapts
/// to the tile's layout class (`\.homeWidgetLayoutClass`; `nil` off the Home
/// Screen is treated like `.compact`).
///
///     HomeWidgetPlaceholder(.paused(onStart: { audioEngine.startLiveMode() }))
///     HomeWidgetPlaceholder(.microphoneDenied)
///     HomeWidgetPlaceholder(.empty(symbol: "waveform",
///                                  title: String(localized: "home_widget.recordings.empty.title"),
///                                  action: .init(title: …) { … }))
struct HomeWidgetPlaceholder: View {
    struct Action {
        let title: String
        let handler: () -> Void

        init(title: String, handler: @escaping () -> Void) {
            self.title = title
            self.handler = handler
        }
    }

    enum Kind {
        /// Engine stopped. With `onStart`, the whole placeholder is a button
        /// ("Tap to start"); without, it only says "Paused".
        case paused(onStart: (() -> Void)?)
        /// Microphone denied: message plus a button that opens Settings.
        case microphoneDenied
        /// Generic empty state: SF Symbol, title, optional message and action.
        case empty(symbol: String, title: String, message: String? = nil, action: Action? = nil)
    }

    let kind: Kind
    /// Tint for the symbol and the action button (the widget's glass tint).
    var tint: Color = .accentColor

    init(_ kind: Kind, tint: Color = .accentColor) {
        self.kind = kind
        self.tint = tint
    }

    @Environment(\.homeWidgetLayoutClass) private var layoutClass
    @Environment(\.openURL) private var openURL

    private var resolvedClass: HomeWidgetLayoutClass { layoutClass ?? .compact }

    var body: some View {
        Group {
            switch kind {
            case .paused(let onStart):
                if let onStart {
                    Button(action: onStart) { pausedContent(canStart: true) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("home_widget.state.paused.title"))
                        .accessibilityHint(Text("home_widget.state.paused.tap_to_start"))
                } else {
                    pausedContent(canStart: false)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text("home_widget.state.paused.title"))
                }
            case .microphoneDenied:
                messageContent(
                    symbol: "mic.slash",
                    title: String(localized: "home_widget.state.mic_denied.title"),
                    message: String(localized: "home_widget.state.mic_denied.message"),
                    action: Action(title: String(localized: "home_widget.state.mic_denied.open_settings")) {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                )
            case .empty(let symbol, let title, let message, let action):
                messageContent(symbol: symbol, title: title, message: message, action: action)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    // MARK: Paused

    @ViewBuilder
    private func pausedContent(canStart: Bool) -> some View {
        let caption = canStart
            ? String(localized: "home_widget.state.paused.tap_to_start")
            : String(localized: "home_widget.state.paused.title")
        switch resolvedClass {
        case .icon:
            Image(systemName: canStart ? "play.fill" : "pause.fill")
                .font(.system(.title3, weight: .semibold))
                .foregroundStyle(tint)
        case .strip:
            HStack(spacing: FerriteSpace.s) {
                heroDash(size: 28)
                captionText(caption)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, FerriteSpace.s)
        case .column:
            VStack(spacing: FerriteSpace.xs) {
                heroDash(size: 28)
                Image(systemName: canStart ? "play.fill" : "pause.fill")
                    .font(.widgetCaption(weight: .semibold))
                    .foregroundStyle(tint)
            }
        case .wide:
            HStack(spacing: FerriteSpace.l) {
                heroDash(size: 44)
                VStack(alignment: .leading, spacing: FerriteSpace.xs) {
                    if canStart { startGlyph }
                    captionText(caption)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, FerriteSpace.m)
        case .compact, .tall, .large:
            VStack(spacing: FerriteSpace.xs) {
                heroDash(size: resolvedClass == .compact ? 34 : 44)
                HStack(spacing: FerriteSpace.xs) {
                    if canStart { startGlyph }
                    captionText(caption)
                }
            }
            .padding(FerriteSpace.s)
        }
    }

    private func heroDash(size: CGFloat) -> some View {
        Text(verbatim: LevelFormatter.placeholder)
            .widgetHeroFont(size: size)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .accessibilityHidden(true)
    }

    private var startGlyph: some View {
        Image(systemName: "play.fill")
            .font(.widgetCaption(weight: .semibold))
            .foregroundStyle(tint)
            .accessibilityHidden(true)
    }

    private func captionText(_ text: String) -> some View {
        Text(text)
            .font(.widgetCaption())
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
            .multilineTextAlignment(resolvedClass == .wide || resolvedClass == .strip ? .leading : .center)
    }

    // MARK: Message (denied / empty)

    @ViewBuilder
    private func messageContent(symbol: String, title: String, message: String?, action: Action?) -> some View {
        switch resolvedClass {
        case .icon:
            // One cell: symbol only; the whole tile triggers the action.
            iconButton(symbol: symbol, title: title, action: action)
        case .strip:
            HStack(spacing: FerriteSpace.s) {
                symbolImage(symbol, prominent: false)
                Text(title)
                    .font(.widgetCaption(weight: .semibold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                if let action { actionButton(action, compact: true) }
            }
            .padding(.horizontal, FerriteSpace.s)
        case .column:
            VStack(spacing: FerriteSpace.xs) {
                symbolImage(symbol, prominent: false)
                Text(title)
                    .font(.widgetCaption(weight: .semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .minimumScaleFactor(0.8)
                if let action { actionButton(action, compact: true) }
            }
            .padding(FerriteSpace.xs)
        case .wide:
            HStack(spacing: FerriteSpace.l) {
                symbolImage(symbol, prominent: true)
                VStack(alignment: .leading, spacing: FerriteSpace.xs) {
                    titleText(title, alignment: .leading)
                    if let message { messageText(message, alignment: .leading) }
                    if let action { actionButton(action, compact: false) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, FerriteSpace.m)
        case .compact, .tall, .large:
            VStack(spacing: FerriteSpace.xs) {
                symbolImage(symbol, prominent: resolvedClass != .compact)
                titleText(title, alignment: .center)
                if let message, resolvedClass != .compact {
                    messageText(message, alignment: .center)
                }
                if let action { actionButton(action, compact: resolvedClass == .compact) }
            }
            .padding(FerriteSpace.s)
        }
    }

    @ViewBuilder
    private func iconButton(symbol: String, title: String, action: Action?) -> some View {
        if let action {
            Button(action: action.handler) { symbolImage(symbol, prominent: false) }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: title))
                .accessibilityHint(Text(verbatim: action.title))
        } else {
            symbolImage(symbol, prominent: false)
                .accessibilityLabel(Text(verbatim: title))
        }
    }

    private func symbolImage(_ symbol: String, prominent: Bool) -> some View {
        Image(systemName: symbol)
            .font(.system(prominent ? .title2 : .title3, weight: .semibold))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(tint)
            .accessibilityHidden(true)
    }

    private func titleText(_ text: String, alignment: TextAlignment) -> some View {
        Text(text)
            .font(.widgetTitle)
            .foregroundStyle(.primary)
            .multilineTextAlignment(alignment)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
    }

    private func messageText(_ text: String, alignment: TextAlignment) -> some View {
        Text(text)
            .font(.widgetCaption())
            .foregroundStyle(.secondary)
            .multilineTextAlignment(alignment)
            .lineLimit(3)
            .minimumScaleFactor(0.8)
    }

    private func actionButton(_ action: Action, compact: Bool) -> some View {
        Button(action: action.handler) {
            Text(action.title)
                .font(.widgetCaption(weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(compact ? .mini : .small)
        .tint(tint)
    }
}

// MARK: - Applying the state

/// Shows `HomeWidgetPlaceholder` over a widget whose state isn't `.live`.
/// The live content stays in the hierarchy (hidden, no hit testing, hidden
/// from VoiceOver) so Metal views and their state are not torn down and
/// rebuilt on every pause.
struct HomeWidgetStateModifier: ViewModifier {
    let state: HomeWidgetLiveState
    let onStart: (() -> Void)?
    let empty: HomeWidgetPlaceholder.Kind?
    let tint: Color

    @ViewBuilder
    func body(content: Content) -> some View {
        let placeholder = placeholderKind
        content
            .opacity(placeholder == nil ? 1 : 0)
            .allowsHitTesting(placeholder == nil)
            .accessibilityHidden(placeholder != nil)
            .overlay {
                if let placeholder {
                    HomeWidgetPlaceholder(placeholder, tint: tint)
                        .transition(.opacity)
                }
            }
            .animation(.widgetReflow, value: state)
    }

    private var placeholderKind: HomeWidgetPlaceholder.Kind? {
        switch state {
        case .live:             return nil
        case .paused:           return .paused(onStart: onStart)
        case .microphoneDenied: return .microphoneDenied
        case .empty:
            return empty ?? .empty(symbol: "tray", title: String(localized: "home_widget.state.empty.title"))
        }
    }
}

/// Derives `HomeWidgetLiveState` from an `AudioEngine` on the main actor
/// and applies `HomeWidgetStateModifier`. The permission is re-read on
/// appear, on every engine status change and when the scene becomes
/// active (the user may have changed it in Settings).
struct HomeWidgetEngineStateModifier: ViewModifier {
    let audioEngine: AudioEngine
    /// Widget-specific override: when true and the engine is live, the
    /// widget shows its empty state instead.
    let isEmpty: Bool
    let empty: HomeWidgetPlaceholder.Kind?
    let tint: Color
    let startsEngine: Bool

    @Environment(\.scenePhase) private var scenePhase
    @State private var permission: AVAudioApplication.recordPermission = AVAudioApplication.shared.recordPermission

    private var state: HomeWidgetLiveState {
        let derived = HomeWidgetLiveState(engineStatus: audioEngine.engineStatus, recordPermission: permission)
        return derived == .live && isEmpty ? .empty : derived
    }

    func body(content: Content) -> some View {
        content
            .modifier(HomeWidgetStateModifier(
                state: state,
                onStart: startsEngine ? { startLive() } : nil,
                empty: empty,
                tint: tint
            ))
            .onAppear(perform: refreshPermission)
            .onChange(of: audioEngine.engineStatus) { _, _ in refreshPermission() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { refreshPermission() }
            }
    }

    private func refreshPermission() {
        let current = AVAudioApplication.shared.recordPermission
        if current != permission { permission = current }
    }

    private func startLive() {
        guard audioEngine.engineStatus != .starting, audioEngine.engineStatus != .running else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        audioEngine.startLiveMode()
    }
}

extension View {
    /// Replaces the widget with a placeholder unless `state` is `.live`.
    ///
    ///     liveChart
    ///         .homeWidgetState(state, onStart: { audioEngine.startLiveMode() })
    func homeWidgetState(
        _ state: HomeWidgetLiveState,
        onStart: (() -> Void)? = nil,
        empty: HomeWidgetPlaceholder.Kind? = nil,
        tint: Color = .accentColor
    ) -> some View {
        modifier(HomeWidgetStateModifier(state: state, onStart: onStart, empty: empty, tint: tint))
    }

    /// Same, with the state derived from `audioEngine` (engine status +
    /// microphone permission) and "tap to start" wired to
    /// `audioEngine.startLiveMode()`.
    ///
    ///     liveChart
    ///         .homeWidgetState(for: audioEngine, tint: AudioWidgetType.levelMeter.glassTint)
    func homeWidgetState(
        for audioEngine: AudioEngine,
        isEmpty: Bool = false,
        empty: HomeWidgetPlaceholder.Kind? = nil,
        tint: Color = .accentColor,
        startsEngine: Bool = true
    ) -> some View {
        modifier(HomeWidgetEngineStateModifier(
            audioEngine: audioEngine,
            isEmpty: isEmpty,
            empty: empty,
            tint: tint,
            startsEngine: startsEngine
        ))
    }
}

/// Container form for widgets that prefer to branch themselves:
///
///     HomeWidgetStateView(state: state, onStart: start) { liveContent }
struct HomeWidgetStateView<Live: View>: View {
    let state: HomeWidgetLiveState
    var onStart: (() -> Void)? = nil
    var empty: HomeWidgetPlaceholder.Kind? = nil
    var tint: Color = .accentColor
    @ViewBuilder var live: Live

    var body: some View {
        live.homeWidgetState(state, onStart: onStart, empty: empty, tint: tint)
    }
}
