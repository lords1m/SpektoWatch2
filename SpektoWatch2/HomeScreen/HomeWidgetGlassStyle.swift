import SwiftUI

// MARK: - Home widget glass language
//
// Shared pieces for every Home Screen widget so the 14 widget types read
// as one family on Liquid Glass:
//
// - A per-type tint (the feature's line colour) used only for the header
//   symbol, chips and primary actions: colour carries identity, not decoration.
// - Sentence-case headers (tinted symbol + semibold title + live readout),
//   like the system widgets, instead of tracked all-caps labels.
// - Soft tinted fills for controls *inside* a glass card. No glass on glass:
//   the card is the only glass layer; everything in it is plain content.
// - Dark "media" kernels (spectrogram, waterfall, oscilloscope) sit in an
//   inset panel whose corners are concentric with the card.

extension AudioWidgetType {
    /// Identity colour of this widget on glass. Settings has no line colour,
    /// so it falls back to the neutral system grey.
    var glassTint: Color {
        switch homeIconLine {
        // The light line colours fail contrast as text on light glass;
        // use deeper shades in light mode, the line colour in dark mode.
        case .u1?: return Color(UIColor { $0.userInterfaceStyle == .dark
            ? UIColor(red: 0.36, green: 0.76, blue: 0.23, alpha: 1)
            : UIColor(red: 0.18, green: 0.55, blue: 0.10, alpha: 1) })
        case .u4?: return Color(UIColor { $0.userInterfaceStyle == .dark
            ? UIColor(red: 1.00, green: 0.87, blue: 0.00, alpha: 1)
            : UIColor(red: 0.78, green: 0.52, blue: 0.00, alpha: 1) })
        case let line?: return line.color
        case nil: return Color(.systemGray)
        }
    }

    /// Sentence-case title for the card header.
    var glassTitle: String { homeShortName }
}

// MARK: Resize reflow

extension Animation {
    /// A widget's content switching arrangement as the card is resized
    /// (elements appearing, disappearing or moving): one calm spring for
    /// every widget so they all reflow alike.
    static let widgetReflow = Animation.spring(response: 0.34, dampingFraction: 0.86)
}

extension AnyTransition {
    /// An element that a widget shows only from a certain size up.
    static let widgetElement = AnyTransition.opacity.combined(with: .scale(scale: 0.92))
}

// MARK: Header

/// Card header: tinted SF Symbol, title, and an optional trailing view
/// (usually the live readout).
struct GlassWidgetHeader<Trailing: View>: View {
    let symbol: String
    let title: String
    let tint: Color
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(tint)
                .frame(width: 18)
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                // "Einstellungen" in a two-column card: shrink a little
                // rather than truncate.
                .minimumScaleFactor(0.8)
            Spacer(minLength: 6)
            trailing
        }
        .accessibilityElement(children: .combine)
    }
}

extension GlassWidgetHeader where Trailing == EmptyView {
    init(symbol: String, title: String, tint: Color) {
        self.init(symbol: symbol, title: title, tint: tint) { EmptyView() }
    }
}

// MARK: Chips and buttons inside a glass card

/// Small capsule label on a glass card (metric name, state, legend).
struct GlassChip: View {
    let text: String
    var symbol: String? = nil
    var tint: Color = .secondary
    var prominent: Bool = false

    var body: some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 9, weight: .bold))
            }
            Text(text)
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .lineLimit(1)
        }
        .foregroundStyle(prominent ? Color.white : tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(prominent ? AnyShapeStyle(tint) : AnyShapeStyle(tint.opacity(0.16))))
    }
}

/// Button style for actions inside a glass widget: a soft tinted capsule
/// (secondary) or a filled one (primary). Not glass — it sits on glass.
struct GlassWidgetButtonStyle: ButtonStyle {
    var tint: Color
    var prominent: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(prominent ? Color.white : tint)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background(
                Capsule().fill(prominent ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(tint.opacity(0.15)))
            )
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .brightness(configuration.isPressed ? -0.06 : 0)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == GlassWidgetButtonStyle {
    static func glassWidget(_ tint: Color, prominent: Bool = false) -> GlassWidgetButtonStyle {
        GlassWidgetButtonStyle(tint: tint, prominent: prominent)
    }
}

/// Expand-to-fullscreen control. Over a dark media kernel it is a small
/// frosted disc; over a chart on glass, a soft tinted disc. Never glass: it
/// already sits inside the card's glass.
struct MediaExpandButton: View {
    var label: LocalizedStringKey = "Vergrößern"
    var onMedia: Bool = true
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(onMedia ? Color.white : Color.primary.opacity(0.7))
                .frame(width: 28, height: 28)
                .background {
                    if onMedia {
                        Circle().fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                    } else {
                        Circle().fill(Color.primary.opacity(0.07))
                    }
                }
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

// MARK: Widget card surface

/// Translucent frosted glass surface for Home Screen widget cards.
///
/// Home widgets live inside a paged `TabView` and vertical `ScrollView`, where
/// `.glassEffect(.regular)` samples empty/black out-of-bounds pixels while
/// off-screen or crossing the viewport edge — making cards flash dark on every
/// swipe or view change before adapting back to light. SwiftUI's `Material`
/// follows `colorScheme` deterministically instead of live backdrop luminance,
/// paired with the Ferrite sheen, specular rim and drop shadow so widgets keep
/// their spatial glass look over `HomeMeshWallpaper` with zero dark flashes.
struct HomeWidgetGlassSurface<S: InsettableShape>: ViewModifier {
    var shape: S

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(FerriteColor.background, in: shape)
                .overlay(shape.strokeBorder(FerriteColor.label, lineWidth: FerriteStroke.hairline))
        } else {
            content
                .background {
                    ZStack {
                        shape.fill(.thinMaterial)
                        shape.fill(colorScheme == .dark
                            ? Color.white.opacity(0.04)
                            : Color.white.opacity(0.20))
                        FerriteSheen(shape: shape)
                    }
                    .materialActiveAppearance(.active)
                }
                .overlay { FerriteSpecularRim(shape: shape) }
                .overlay {
                    shape.strokeBorder(FerriteGlass.stroke, lineWidth: 0.5)
                        .allowsHitTesting(false)
                }
                .background { FerriteDropShadow(shape: shape, elevation: .floating) }
        }
    }
}

extension View {
    func homeWidgetGlass<S: InsettableShape>(in shape: S) -> some View {
        modifier(HomeWidgetGlassSurface(shape: shape))
    }
}

// MARK: Media panel

/// Clips a dark media kernel to a rounded panel inset from the card, with a
/// faint inner edge so it reads as a recessed screen in the glass.
struct GlassMediaPanel: ViewModifier {
    var cornerRadius: CGFloat = 16

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(Color.black, in: shape)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5))
    }
}

extension View {
    func glassMediaPanel(cornerRadius: CGFloat = 16) -> some View {
        modifier(GlassMediaPanel(cornerRadius: cornerRadius))
    }
}

// MARK: Level bar

/// Continuous capsule level bar: a calm track with a green → amber → red
/// fill clipped to the current level, plus an optional peak-hold tick.
/// Zone boundaries come from the meter settings.
struct GlassLevelBar: View {
    let value: Float
    let peak: Float
    let minDB: Float
    let maxDB: Float
    let zoneLow: Float
    let zoneHigh: Float
    var showPeak: Bool = true
    var axis: Axis = .horizontal

    private func fraction(_ db: Float) -> CGFloat {
        let span = max(maxDB - minDB, 1)
        return CGFloat(max(0, min(1, (db - minDB) / span)))
    }

    private var gradient: Gradient {
        let low = Double(fraction(zoneLow))
        let high = Double(fraction(zoneHigh))
        return Gradient(stops: [
            .init(color: MeterZone.color(for: minDB, low: zoneLow, high: zoneHigh), location: 0),
            .init(color: MeterZone.color(for: minDB, low: zoneLow, high: zoneHigh), location: max(0, low - 0.04)),
            .init(color: MeterZone.color(for: (zoneLow + zoneHigh) / 2, low: zoneLow, high: zoneHigh), location: min(1, low + 0.04)),
            .init(color: MeterZone.color(for: (zoneLow + zoneHigh) / 2, low: zoneLow, high: zoneHigh), location: max(0, high - 0.04)),
            .init(color: MeterZone.color(for: maxDB, low: zoneLow, high: zoneHigh), location: min(1, high + 0.04)),
            .init(color: MeterZone.color(for: maxDB, low: zoneLow, high: zoneHigh), location: 1),
        ])
    }

    var body: some View {
        GeometryReader { geo in
            let horizontal = axis == .horizontal
            let length = horizontal ? geo.size.width : geo.size.height
            let thickness = horizontal ? geo.size.height : geo.size.width
            let level = fraction(value) * length
            let peakPos = fraction(peak) * length

            ZStack(alignment: horizontal ? .leading : .bottom) {
                Capsule().fill(Color.primary.opacity(0.08))

                // Full-length gradient, revealed up to the level, so each
                // zone keeps its colour wherever the level sits.
                Capsule()
                    .fill(LinearGradient(gradient: gradient,
                                         startPoint: horizontal ? .leading : .bottom,
                                         endPoint: horizontal ? .trailing : .top))
                    .mask(alignment: horizontal ? .leading : .bottom) {
                        Capsule()
                            .frame(width: horizontal ? max(thickness, level) : nil,
                                   height: horizontal ? nil : max(thickness, level))
                            .opacity(value > minDB ? 1 : 0)
                    }

                if showPeak, peak > minDB {
                    Capsule()
                        .fill(Color.primary.opacity(0.75))
                        .frame(width: horizontal ? 3 : thickness * 0.7,
                               height: horizontal ? thickness * 0.7 : 3)
                        .offset(x: horizontal ? max(0, min(length - 3, peakPos - 1.5)) : (thickness * 0.15),
                                y: horizontal ? 0 : -max(0, min(length - 3, peakPos - 1.5)))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: horizontal ? .leading : .bottom)
            .animation(.linear(duration: 0.08), value: value)
        }
        .accessibilityElement()
        .accessibilityLabel("Pegel")
        .accessibilityValue(String(format: "%.0f dB", value))
    }
}

// MARK: - Wallpaper

/// Home wallpaper: a soft, static colour field for the glass to refract.
/// Glass over a flat white wall reads as plain plastic tiles; a gently
/// varied backdrop is what makes the material read as glass. Static (no
/// animation), so it costs nothing per frame.
struct HomeMeshWallpaper: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ZStack {
            if reduceTransparency {
                Color(.systemGroupedBackground)
            } else {
                MeshGradient(
                    width: 3, height: 3,
                    points: [
                        [0, 0], [0.55, 0], [1, 0],
                        [0, 0.45], [0.6, 0.5], [1, 0.4],
                        [0, 1], [0.45, 1], [1, 1],
                    ],
                    colors: colorScheme == .dark ? Self.darkColors : Self.lightColors,
                    smoothsColors: true
                )
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private static let lightColors: [Color] = [
        Color(red: 0.55, green: 0.72, blue: 1.00), Color(red: 0.78, green: 0.70, blue: 1.00), Color(red: 1.00, green: 0.70, blue: 0.78),
        Color(red: 0.55, green: 0.90, blue: 0.86), Color(red: 0.90, green: 0.90, blue: 0.97), Color(red: 1.00, green: 0.82, blue: 0.62),
        Color(red: 0.45, green: 0.70, blue: 0.98), Color(red: 0.66, green: 0.62, blue: 0.98), Color(red: 0.92, green: 0.66, blue: 0.92),
    ]

    private static let darkColors: [Color] = [
        Color(red: 0.05, green: 0.10, blue: 0.26), Color(red: 0.14, green: 0.08, blue: 0.30), Color(red: 0.26, green: 0.06, blue: 0.20),
        Color(red: 0.02, green: 0.20, blue: 0.24), Color(red: 0.06, green: 0.07, blue: 0.14), Color(red: 0.24, green: 0.12, blue: 0.06),
        Color(red: 0.03, green: 0.12, blue: 0.30), Color(red: 0.10, green: 0.06, blue: 0.26), Color(red: 0.20, green: 0.05, blue: 0.26),
    ]
}
