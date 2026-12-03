import SwiftUI
import UIKit

// MARK: - Widget typography
//
// Every widget text is Dynamic Type aware and never smaller than 11pt
// (the iOS legibility floor, = `caption2` at the default size).
//
// How sizes become Dynamic Type:
// - Text sizes below 20pt (labels, captions, readouts, ticks) are mapped
//   to the nearest iOS text style (`caption2` 11, `caption` 12, `footnote`
//   13, `subheadline` 15, `callout` 16, `body` 17, `title3` 20; ties round
//   down). Text styles scale natively with the user's text size, and none
//   of them drops below 11pt at any setting. So `.readout(size: 9)` now
//   renders as `caption2` (11pt at the default size).
// - Display sizes of 20pt and up passed to the legacy helpers are usually
//   computed to fit a tile (`numerals(_, size: geo-derived)`), so they keep
//   their exact size (fixed, ≥ 11pt). For a hero number that should scale
//   with Dynamic Type use `.widgetHeroFont(size:)` (`@ScaledMetric`,
//   relative to `largeTitle`) or `Font.widgetHero(size:dynamicTypeSize:)`.
//
// Home Screen tiles have a fixed geometry, so `HomeScreenTileView` caps the
// text size at `HomeWidgetTypography.maximumDynamicTypeSize`; widgets still
// need `lineLimit(1)` + `minimumScaleFactor` on hero numbers.

enum HomeWidgetTypography {
    /// Smallest point size any widget text may use.
    static let minimumPointSize: CGFloat = 11

    /// Largest Dynamic Type size applied inside a Home Screen tile. Tiles
    /// have a fixed cell size; above this, text would no longer fit. The
    /// full-screen feature views are not capped.
    static let maximumDynamicTypeSize: DynamicTypeSize = .accessibility1

    /// Requested sizes from here up are display sizes: kept exact instead
    /// of being mapped to a text style (see the file header).
    static let displaySizeThreshold: CGFloat = 20

    /// Default (Large) point sizes of the text styles used for mapping.
    static let textStyleSizes: [(style: Font.TextStyle, size: CGFloat)] = [
        (.caption2, 11),
        (.caption, 12),
        (.footnote, 13),
        (.subheadline, 15),
        (.callout, 16),
        (.body, 17),
        (.title3, 20),
        (.title2, 22),
        (.title, 28),
        (.largeTitle, 34),
    ]

    /// Text style whose default size is closest to `pointSize` (ties go to
    /// the smaller style), never below `caption2` (11pt).
    static func textStyle(forPointSize pointSize: CGFloat) -> Font.TextStyle {
        let target = max(minimumPointSize, pointSize)
        var best = textStyleSizes[0]
        for entry in textStyleSizes {
            if abs(entry.size - target) < abs(best.size - target) {
                best = entry
            }
        }
        return best.style
    }

    /// Font for a requested design size, tabular digits, optional
    /// monospaced face. Below `displaySizeThreshold` the size is mapped to a
    /// text style (scales with Dynamic Type, ≥ 11pt); from there up it is
    /// kept exact (fit-to-tile display numbers).
    static func font(
        size: CGFloat,
        weight: Font.Weight = .regular,
        design: Font.Design = .default
    ) -> Font {
        if size >= displaySizeThreshold {
            return Font.system(size: size, weight: weight, design: design).monospacedDigit()
        }
        return Font.system(textStyle(forPointSize: size), design: design, weight: weight).monospacedDigit()
    }

    /// `size` scaled for `dynamicTypeSize` relative to `textStyle`, never
    /// below 11pt. No UIKit trait lookup at call time.
    @MainActor
    static func scaledPointSize(
        _ size: CGFloat,
        relativeTo textStyle: UIFont.TextStyle = .largeTitle,
        dynamicTypeSize: DynamicTypeSize
    ) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(dynamicTypeSize))
        let scaled = UIFontMetrics(forTextStyle: textStyle).scaledValue(for: size, compatibleWith: traits)
        return max(minimumPointSize, scaled)
    }
}

extension Font {
    // MARK: Widget role tokens

    /// Widget card title ("Pegel", "Spektrum"): `subheadline` semibold (15pt).
    static var widgetTitle: Font {
        .system(.subheadline, weight: .semibold)
    }

    /// Secondary text in a widget (status lines, "Tippen zum Starten",
    /// stat labels): `caption` (12pt), tabular digits.
    static func widgetCaption(weight: Font.Weight = .regular) -> Font {
        .system(.caption, weight: weight).monospacedDigit()
    }

    /// Chart axis ticks and canvas annotations: `caption2` (11pt, the
    /// floor), medium, tabular digits.
    static func widgetAxis(weight: Font.Weight = .medium) -> Font {
        .system(.caption2, weight: weight).monospacedDigit()
    }

    /// Unit next to a value ("dB(A)", "Hz"): `footnote` medium (13pt).
    static func widgetUnit(weight: Font.Weight = .medium) -> Font {
        .system(.footnote, weight: weight)
    }

    /// The one big number on a widget at `size` (design size at the default
    /// text size), scaled relative to `largeTitle` for `dynamicTypeSize`.
    /// Read `@Environment(\.dynamicTypeSize)` and pass it in, or use the
    /// `.widgetHeroFont(size:)` modifier, which does that for you.
    @MainActor
    static func widgetHero(
        size: CGFloat,
        weight: Font.Weight = .bold,
        numerals: NumeralStyle = .sans,
        dynamicTypeSize: DynamicTypeSize
    ) -> Font {
        let scaled = HomeWidgetTypography.scaledPointSize(size, relativeTo: .largeTitle, dynamicTypeSize: dynamicTypeSize)
        switch numerals {
        case .mono: return .system(size: scaled, weight: weight, design: .monospaced)
        case .sans: return .system(size: scaled, weight: weight).monospacedDigit()
        }
    }
}

// MARK: - Hero modifier

/// Applies a hero font whose size scales with Dynamic Type relative to
/// `largeTitle` (via `@ScaledMetric`), floored at 11pt.
struct WidgetHeroFontModifier: ViewModifier {
    @ScaledMetric private var scaledSize: CGFloat
    private let weight: Font.Weight
    private let numerals: NumeralStyle

    init(size: CGFloat, weight: Font.Weight, numerals: NumeralStyle) {
        _scaledSize = ScaledMetric(wrappedValue: size, relativeTo: .largeTitle)
        self.weight = weight
        self.numerals = numerals
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        let size = max(HomeWidgetTypography.minimumPointSize, scaledSize)
        switch numerals {
        case .mono: content.font(.system(size: size, weight: weight, design: .monospaced))
        case .sans: content.font(.system(size: size, weight: weight).monospacedDigit())
        }
    }
}

extension View {
    /// Hero number font: `size` at the default text size, scaling with
    /// Dynamic Type relative to `largeTitle`, never below 11pt. Pair with
    /// `.lineLimit(1).minimumScaleFactor(0.5)` inside fixed-size tiles.
    ///
    ///     Text(LevelFormatter.value(level))
    ///         .widgetHeroFont(size: 44, numerals: numerals)
    func widgetHeroFont(size: CGFloat, weight: Font.Weight = .bold, numerals: NumeralStyle = .sans) -> some View {
        modifier(WidgetHeroFontModifier(size: size, weight: weight, numerals: numerals))
    }
}
