import SwiftUI
import Observation

// MARK: - Station themes
//
// Ferrite's default look comes from U-Bahnhof Paradestraße. Each theme
// here takes another Berlin station as its source and fills the same
// `FerriteColor` slots, so every screen follows a theme switch without
// knowing about themes. Specs: design/themes/<id>.md.
//
// How the switch propagates: `FerriteColor`'s tokens read
// `FerriteThemeStore.shared.palette`. The store is `@Observable`, so every
// view body that reads a token re-renders when the theme changes. No
// view identity is reset, so navigation and live audio state survive.

enum FerriteTheme: String, CaseIterable, Identifiable, Sendable {
    case paradestrasse
    case museumsinsel
    case maerkischesMuseum = "maerkisches-museum"
    case paulsternstrasse
    case heidelbergerPlatz = "heidelberger-platz"
    case schlesischesTor = "schlesisches-tor"

    static let `default`: FerriteTheme = .paradestrasse

    var id: String { rawValue }

    /// Station name as shown on the platform sign.
    var name: String {
        switch self {
        case .paradestrasse:     return "Paradestraße"
        case .museumsinsel:      return "Museumsinsel"
        case .maerkischesMuseum: return "Märkisches Museum"
        case .paulsternstrasse:  return "Paulsternstraße"
        case .heidelbergerPlatz: return "Heidelberger Platz"
        case .schlesischesTor:   return "Schlesisches Tor"
        }
    }

    /// The U-Bahn line the station is on.
    var line: FerriteLine {
        switch self {
        case .paradestrasse:     return .u6
        case .museumsinsel:      return .u5
        case .maerkischesMuseum: return .u2
        case .paulsternstrasse:  return .u7
        case .heidelbergerPlatz: return .u3
        case .schlesischesTor:   return .u1
        }
    }

    /// One line on what the look is drawn from.
    var summary: String {
        switch self {
        case .paradestrasse:     return "Weiße Kacheln, schwarze Schrift"
        case .museumsinsel:      return "Blaues Gewölbe mit Sternenhimmel"
        case .maerkischesMuseum: return "Grün glasierte Fliesen, Rahmen"
        case .paulsternstrasse:  return "Blumenmosaik auf Dunkelblau"
        case .heidelbergerPlatz: return "Gewölbe, Kronleuchter, Messing"
        case .schlesischesTor:   return "Ziegel, Sandstein, Nieten"
        }
    }

    /// Name of the station colour, shown on the first line-colour swatch.
    var kennfarbeName: String {
        switch self {
        case .paradestrasse:     return "Ink"
        case .museumsinsel:      return "Stern"
        case .maerkischesMuseum: return "Glasur"
        case .paulsternstrasse:  return "Mosaik"
        case .heidelbergerPlatz: return "Messing"
        case .schlesischesTor:   return "Ziegel"
        }
    }

    var palette: FerritePalette {
        switch self {
        case .paradestrasse:     return .paradestrasse
        case .museumsinsel:      return .museumsinsel
        case .maerkischesMuseum: return .maerkischesMuseum
        case .paulsternstrasse:  return .paulsternstrasse
        case .heidelbergerPlatz: return .heidelbergerPlatz
        case .schlesischesTor:   return .schlesischesTor
        }
    }

    // MARK: Type

    enum TitleStyle: Sendable {
        /// SF Pro bold — station signage (Ferrite default).
        case sans
        /// New York semibold — Schinkel / 1913 vaults.
        case serif
        /// SF Pro Rounded bold — Rümmler's postmodern.
        case rounded
        /// SF Pro condensed heavy — paint on a girder.
        case condensed
    }

    var titleStyle: TitleStyle {
        switch self {
        case .paradestrasse, .maerkischesMuseum: return .sans
        case .museumsinsel, .heidelbergerPlatz:  return .serif
        case .paulsternstrasse:                  return .rounded
        case .schlesischesTor:                   return .condensed
        }
    }

    /// Title font for a text style. All variants are built-in SF designs
    /// (no bundled fonts) and scale with Dynamic Type.
    func titleFont(_ style: Font.TextStyle) -> Font {
        switch titleStyle {
        case .sans:      return Font.system(style, weight: .bold)
        case .serif:     return Font.system(style, design: .serif, weight: .semibold)
        case .rounded:   return Font.system(style, design: .rounded, weight: .bold)
        case .condensed: return Font.system(style, weight: .heavy).width(.condensed)
        }
    }

    // MARK: Motif

    /// Decorative pattern on the Home Screen wall. Never carries meaning.
    enum Motif: Sendable {
        case squareTile, starField, runningBond, bloomMosaic, groinedVault, viaductGrid
    }

    var motif: Motif {
        switch self {
        case .paradestrasse:     return .squareTile
        case .museumsinsel:      return .starField
        case .maerkischesMuseum: return .runningBond
        case .paulsternstrasse:  return .bloomMosaic
        case .heidelbergerPlatz: return .groinedVault
        case .schlesischesTor:   return .viaductGrid
        }
    }
}

// MARK: - Palette

/// The values behind `FerriteColor` for one theme. Every colour resolves
/// per trait collection (light / dark).
struct FerritePalette: Sendable {
    let background: Color
    let backgroundRaised: Color
    let surface: Color
    let surfaceSunken: Color
    let canvas: Color
    let canvasDark: Color
    let separator: Color
    let grout: Color
    let groutDark: Color
    let hairline: Color
    let label: Color
    let labelSecondary: Color
    let labelTertiary: Color
    let accent: Color
    let onAccent: Color
    /// The station colour: default line colour for buttons, markers and
    /// lit meter tiles. Fills only.
    let kennfarbe: Color
    let onKennfarbe: Color
    /// Replaces the U1 green for the *live* state, where a theme needs it.
    let statusLive: Color?

    /// Builds a palette from light / dark hex pairs. `accent` is the label
    /// ink, `onAccent` the ground, and `hairline` the ink at low alpha, as
    /// in Paradestraße.
    init(
        background: (UInt32, UInt32),
        backgroundRaised: (UInt32, UInt32),
        surface: (UInt32, UInt32),
        surfaceSunken: (UInt32, UInt32),
        canvas: (UInt32, UInt32),
        separator: (UInt32, UInt32),
        grout: (UInt32, UInt32),
        label: (UInt32, UInt32),
        labelSecondary: (UInt32, UInt32),
        labelTertiary: (UInt32, UInt32),
        kennfarbe: (UInt32, UInt32)? = nil,
        onKennfarbe: (UInt32, UInt32)? = nil,
        statusLive: UInt32? = nil
    ) {
        func pair(_ p: (UInt32, UInt32)) -> Color { Color(ferriteLight: p.0, dark: p.1) }
        self.background       = pair(background)
        self.backgroundRaised = pair(backgroundRaised)
        self.surface          = pair(surface)
        self.surfaceSunken    = pair(surfaceSunken)
        self.canvas           = pair(canvas)
        self.canvasDark       = Color(ferrite: canvas.1)
        self.separator        = pair(separator)
        self.grout            = pair(grout)
        self.groutDark        = Color(ferrite: grout.1)
        self.hairline         = Color(ferriteLight: label.0, dark: label.1, lightAlpha: 0.12, darkAlpha: 0.16)
        self.label            = pair(label)
        self.labelSecondary   = pair(labelSecondary)
        self.labelTertiary    = pair(labelTertiary)
        self.accent           = pair(label)
        self.onAccent         = pair(background)
        self.kennfarbe        = pair(kennfarbe ?? label)
        self.onKennfarbe      = pair(onKennfarbe ?? background)
        self.statusLive       = statusLive.map { Color(ferrite: $0) }
    }
}

extension FerritePalette {
    /// U6 · white tile hall. The original Ferrite values, unchanged.
    static let paradestrasse = FerritePalette(
        background:       (0xFFFFFF, 0x000000),
        backgroundRaised: (0xF5F5F5, 0x0D0D0D),
        surface:          (0xFFFFFF, 0x0A0A0A),
        surfaceSunken:    (0xEBEBEB, 0x1C1C1C),
        canvas:           (0xFFFFFF, 0x000000),
        separator:        (0xD4D4D4, 0x333333),
        grout:            (0xD9D9D9, 0x2A2A2A),
        label:            (0x000000, 0xFFFFFF),
        labelSecondary:   (0x4D4D4D, 0xB3B3B3),
        labelTertiary:    (0x666666, 0x999999)
    )

    /// U5 · Dudler's star vault. Night blue, starlight gold.
    static let museumsinsel = FerritePalette(
        background:       (0xF4F2EC, 0x0A1338),
        backgroundRaised: (0xEAE7DE, 0x0F1A45),
        surface:          (0xFFFFFF, 0x111D4C),
        surfaceSunken:    (0xE2DED2, 0x1A2860),
        canvas:           (0xF4F2EC, 0x070D29),
        separator:        (0xCFCAB9, 0x2A3A78),
        grout:            (0xD9D4C4, 0x1F2C66),
        label:            (0x0E1A4A, 0xF4EEDC),
        labelSecondary:   (0x3E4870, 0xC3C8DE),
        labelTertiary:    (0x535C80, 0x9AA2C4),
        kennfarbe:        (0xF2C14E, 0xF2C14E),
        onKennfarbe:      (0x0E1A4A, 0x0A1338)
    )

    /// U2 · Grenander's green-fired glazed tile.
    static let maerkischesMuseum = FerritePalette(
        background:       (0xF2EFE3, 0x0C1A14),
        backgroundRaised: (0xE9E5D6, 0x10221A),
        surface:          (0xFBF9F2, 0x132820),
        surfaceSunken:    (0xE0DBC9, 0x1B3529),
        canvas:           (0xF2EFE3, 0x0C1A14),
        separator:        (0xCFC8B2, 0x2A4A3A),
        grout:            (0xD8D2BE, 0x234033),
        label:            (0x14271E, 0xEEF0E4),
        labelSecondary:   (0x3D4F45, 0xBCC7BC),
        labelTertiary:    (0x4F5F55, 0x93A398),
        kennfarbe:        (0x2E6B4F, 0x4E9A74),
        onKennfarbe:      (0xFFFFFF, 0x000000)
    )

    /// U7 · Rümmler's flower mosaic. Red for action, meadow green for live.
    static let paulsternstrasse = FerritePalette(
        background:       (0xFAF8F3, 0x0F1B3D),
        backgroundRaised: (0xF0EEE8, 0x142350),
        surface:          (0xFFFFFF, 0x172856),
        surfaceSunken:    (0xE7E5DF, 0x203468),
        canvas:           (0xFAF8F3, 0x0A1230),
        separator:        (0xD3D1CB, 0x324A85),
        grout:            (0xDCDAD3, 0x2A3E75),
        label:            (0x0F1B3D, 0xFFFFFF),
        labelSecondary:   (0x3B4670, 0xC9D2EA),
        labelTertiary:    (0x56608A, 0xA0ACD0),
        kennfarbe:        (0xD42F25, 0xE8453A),
        onKennfarbe:      (0xFFFFFF, 0x000000),
        statusLive:       0x6BBF59
    )

    /// U3 · Leitgebel's vault and chandeliers. Lime plaster, brass light.
    static let heidelbergerPlatz = FerritePalette(
        background:       (0xF1EADC, 0x15110C),
        backgroundRaised: (0xE8DFCD, 0x1C1711),
        surface:          (0xFAF5EA, 0x201A13),
        surfaceSunken:    (0xDDD2BC, 0x2C241A),
        canvas:           (0xF1EADC, 0x0E0B08),
        separator:        (0xC9BCA0, 0x3E3426),
        grout:            (0xD6CAB2, 0x2E2619),
        label:            (0x231C14, 0xF3EAD8),
        labelSecondary:   (0x4E4335, 0xC9BDA5),
        labelTertiary:    (0x625543, 0xA0937A),
        kennfarbe:        (0xB8862B, 0xD9A441),
        onKennfarbe:      (0x000000, 0x000000)
    )

    /// U1 · riveted elevated viaduct. Sandstone, brick, steel ink.
    static let schlesischesTor = FerritePalette(
        background:       (0xEFE8DC, 0x121416),
        backgroundRaised: (0xE5DCCB, 0x181B1E),
        surface:          (0xF8F3EA, 0x1C2023),
        surfaceSunken:    (0xDAD0BC, 0x272C30),
        canvas:           (0xEFE8DC, 0x0F1113),
        separator:        (0xC5B9A2, 0x3A4146),
        grout:            (0xD2C7B2, 0x2A3035),
        label:            (0x1E2224, 0xF0EADF),
        labelSecondary:   (0x464C50, 0xC2BFB7),
        labelTertiary:    (0x53595D, 0x9C9A94),
        kennfarbe:        (0xA6402A, 0xC4563A),
        onKennfarbe:      (0xFFFFFF, 0x000000)
    )
}

// MARK: - Store

/// The selected station theme, persisted in `UserDefaults`. Read through
/// `FerriteColor` / `FerriteFont`; change it with `select(_:)`.
@Observable
final class FerriteThemeStore: @unchecked Sendable {
    static let shared = FerriteThemeStore()

    private(set) var theme: FerriteTheme

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let raw = defaults.string(forKey: PersistenceKeys.Design.station) ?? ""
        self.theme = FerriteTheme(rawValue: raw) ?? .default
    }

    var palette: FerritePalette { theme.palette }

    func select(_ newTheme: FerriteTheme) {
        guard newTheme != theme else { return }
        theme = newTheme
        defaults.set(newTheme.rawValue, forKey: PersistenceKeys.Design.station)
    }
}

// MARK: - Wall motif

/// The theme's decorative pattern for the Home Screen wall. Static: it is
/// redrawn only on size or theme change, never per frame.
struct FerriteThemeMotif: View {
    var body: some View {
        let theme = FerriteThemeStore.shared.theme
        // Read colours here (in body) so a theme switch re-renders the canvas.
        let grout = FerriteColor.grout
        let label = FerriteColor.label
        let kennfarbe = FerriteColor.kennfarbe
        let motif = theme.motif

        Group {
            if motif == .squareTile {
                FerriteTileGrid(pitch: FerriteSpace.tile, color: grout.opacity(0.5))
            } else {
                Canvas { context, size in
                    switch motif {
                    case .squareTile:
                        break
                    case .starField:
                        Self.drawStars(in: &context, size: size, color: label)
                    case .runningBond:
                        Self.drawRunningBond(in: &context, size: size, color: grout.opacity(0.6))
                    case .bloomMosaic:
                        Self.drawBlooms(in: &context, size: size, petal: kennfarbe, centre: label)
                    case .groinedVault:
                        Self.drawVault(in: &context, size: size, color: grout)
                    case .viaductGrid:
                        Self.drawGrid(in: &context, size: size, pitch: FerriteSpace.tile * 2, color: grout.opacity(0.5))
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// About one star per 24×24pt tile, seeded so the sky never changes.
    private static func drawStars(in context: inout GraphicsContext, size: CGSize, color: Color) {
        var rng = SeededGenerator(seed: 6662)
        let count = Int((size.width * size.height) / (FerriteSpace.tile * FerriteSpace.tile))
        for _ in 0..<count {
            let x = CGFloat(rng.nextUnit()) * size.width
            let y = CGFloat(rng.nextUnit()) * size.height
            let r = 0.6 + CGFloat(rng.nextUnit()) * 0.6
            let alpha = 0.08 + rng.nextUnit() * 0.12
            context.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                         with: .color(color.opacity(alpha)))
        }
    }

    /// Grenander's rectangular tiles: 24 × 12pt, every row offset by half.
    private static func drawRunningBond(in context: inout GraphicsContext, size: CGSize, color: Color) {
        let w = FerriteSpace.tile, h = FerriteSpace.tile / 2, line = FerriteStroke.hairline
        var path = Path()
        var y: CGFloat = 0, row = 0
        while y < size.height {
            path.addRect(CGRect(x: 0, y: y, width: size.width, height: line))
            var x: CGFloat = row.isMultiple(of: 2) ? 0 : w / 2
            while x < size.width {
                path.addRect(CGRect(x: x, y: y, width: line, height: h))
                x += w
            }
            y += h
            row += 1
        }
        context.fill(path, with: .color(color))
    }

    /// Four-petal flowers of 6pt squares on a 96pt diagonal grid.
    private static func drawBlooms(in context: inout GraphicsContext, size: CGSize, petal: Color, centre: Color) {
        let s: CGFloat = 6, step: CGFloat = 48
        var petals = Path(), centres = Path()
        var y = step / 2, row = 0
        while y < size.height + step {
            var x: CGFloat = (row.isMultiple(of: 2) ? 0 : step) + 12
            while x < size.width + step {
                petals.addRect(CGRect(x: x - s / 2, y: y - s * 1.5, width: s, height: s))
                petals.addRect(CGRect(x: x - s / 2, y: y + s / 2, width: s, height: s))
                petals.addRect(CGRect(x: x - s * 1.5, y: y - s / 2, width: s, height: s))
                petals.addRect(CGRect(x: x + s / 2, y: y - s / 2, width: s, height: s))
                centres.addRect(CGRect(x: x - s / 2, y: y - s / 2, width: s, height: s))
                x += step * 2
            }
            y += step
            row += 1
        }
        context.fill(petals, with: .color(petal.opacity(0.14)))
        context.fill(centres, with: .color(centre.opacity(0.14)))
    }

    /// Two rows of cross vaults along the top edge: 48pt bays.
    private static func drawVault(in context: inout GraphicsContext, size: CGSize, color: Color) {
        let bay: CGFloat = FerriteSpace.tile * 2
        var path = Path()
        for row in 0..<2 {
            let top = CGFloat(row) * bay
            var x: CGFloat = 0
            while x < size.width {
                path.move(to: CGPoint(x: x, y: top))
                path.addQuadCurve(to: CGPoint(x: x + bay, y: top + bay), control: CGPoint(x: x + bay / 2, y: top + bay * 0.62))
                path.move(to: CGPoint(x: x + bay, y: top))
                path.addQuadCurve(to: CGPoint(x: x, y: top + bay), control: CGPoint(x: x + bay / 2, y: top + bay * 0.62))
                // The arch between two piers, rising from the bay's bottom edge.
                path.move(to: CGPoint(x: x, y: top + bay))
                path.addCurve(to: CGPoint(x: x + bay, y: top + bay),
                              control1: CGPoint(x: x, y: top + bay * 0.34),
                              control2: CGPoint(x: x + bay, y: top + bay * 0.34))
                x += bay
            }
        }
        context.stroke(path, with: .color(color), lineWidth: FerriteStroke.hairline)
    }

    private static func drawGrid(in context: inout GraphicsContext, size: CGSize, pitch: CGFloat, color: Color) {
        var path = Path()
        var x: CGFloat = 0
        while x < size.width {
            path.addRect(CGRect(x: x, y: 0, width: FerriteStroke.hairline, height: size.height))
            x += pitch
        }
        var y: CGFloat = 0
        while y < size.height {
            path.addRect(CGRect(x: 0, y: y, width: size.width, height: FerriteStroke.hairline))
            y += pitch
        }
        context.fill(path, with: .color(color))
    }
}

/// SplitMix64: a tiny deterministic generator for decorative layouts.
private struct SeededGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    /// Uniform in [0, 1).
    mutating func nextUnit() -> Double {
        Double(next() >> 11) / Double(UInt64(1) << 53)
    }
}
