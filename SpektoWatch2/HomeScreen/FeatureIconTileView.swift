import SwiftUI

/// Compact 1×1 Home-Screen launcher tile. Mounts zero Metal drawables or
/// 15 Hz AudioEngine subscriptions so idle icons cost negligible CPU/battery.
struct FeatureIconTileView: View {
    let widget: WidgetConfiguration
    @Environment(AppServices.self) private var services
    @Environment(\.designAccent) private var accent
    @State private var isPressed = false

    private var badgeText: String? {
        switch widget.type {
        case .recordings:
            let count = services.recordingManager.recordings.count
            return count > 0 ? "\(count)" : nil
        case .singleValue:
            return widget.settings["metric"] ?? WidgetSettings.defaultSingleValueMetric
        default:
            return nil
        }
    }

    var body: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .topTrailing) {
                HomeIconGlyph(symbol: widget.type.sfSymbol, line: widget.type.homeIconLine, size: 44, vivid: true)

                if let badgeText {
                    Text(badgeText)
                        .font(.system(size: 9, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(FerriteStatus.recording))
                        .offset(x: 6, y: -4)
                }
            }

            Text(widget.type.rawValue)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.85)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .scaleEffect(isPressed ? 0.96 : 1.0)
        .animation(.easeOut(duration: 0.12), value: isPressed)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(widget.type.rawValue)
        .accessibilityHint("Icon. Tippen zum Öffnen.")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("featureIconTile-\(widget.type.rawValue)")
    }
}
