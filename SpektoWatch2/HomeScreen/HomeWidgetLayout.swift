import SwiftUI

// MARK: - Home widget layout class
//
// Widgets on the in-app Home Screen get their span through the environment
// (`\.homeSpan`) instead of guessing it from a GeometryReader. The span is
// set by `HomeScreenTileView` (live value while an edge is dragged) and by
// the DEBUG size gallery. Everywhere else (classic dashboard, recording
// detail, full-screen features) it is `nil`, and widgets keep their legacy
// geometry-driven behaviour.
//
// The layout class is the coarse arrangement a widget should pick for a
// span. Every span the grid can produce (1–4 columns × 1–7 rows) maps to
// exactly one class:
//
//                 1 row      2–3 rows     4+ rows
//   1 column      .icon      .column      .column
//   2–3 columns   .strip     .compact     .tall
//   4+ columns    .strip     .wide        .large

/// Coarse arrangement of a Home Screen widget, derived from its `HomeSpan`.
enum HomeWidgetLayoutClass: String, CaseIterable, Equatable, Hashable, Sendable {
    /// 1×1: one glanceable value or symbol, no title, no secondary text.
    case icon
    /// One row, two or more columns (2×1, 4×1): a single horizontal line,
    /// value and unit side by side, at most one short caption.
    case strip
    /// One column, two or more rows (1×2 …): a narrow vertical stack, e.g.
    /// a vertical level bar with the value underneath.
    case column
    /// 2–3 columns × 2–3 rows (2×2, 3×3 …): the small square widget. Title,
    /// hero value, at most one row of secondary readouts.
    case compact
    /// 4+ columns × 2–3 rows (4×2, 4×3): two-column layout, hero/primary
    /// content on the leading half, secondary readouts or chart trailing.
    case wide
    /// 2–3 columns × 4+ rows (2×4 …): single column, primary content on
    /// top, secondary readouts stacked below.
    case tall
    /// 4+ columns × 4+ rows (4×4, full page): full layout with chart,
    /// axes, legend and secondary readouts.
    case large

    init(span: HomeSpan) {
        let columns = span.columns
        let rows = span.rows
        switch (columns, rows) {
        case (1, 1):                    self = .icon
        case (1, _):                    self = .column
        case (_, 1):                    self = .strip
        case (4..., 4...):              self = .large
        case (4..., _):                 self = .wide
        case (_, 4...):                 self = .tall
        default:                        self = .compact
        }
    }

    /// Room for a title/header line (everything but `.icon` and `.strip`).
    var showsTitle: Bool {
        switch self {
        case .icon, .strip: return false
        case .column, .compact, .wide, .tall, .large: return true
        }
    }

    /// Room for secondary readouts (Max, Leq, Peak …) next to the hero value.
    var showsSecondaryReadouts: Bool {
        switch self {
        case .icon, .strip, .column: return false
        case .compact, .wide, .tall, .large: return true
        }
    }

    /// Wide enough for a side-by-side (two-column) arrangement.
    var isWide: Bool { self == .wide || self == .large }

    /// Tall enough for stacked sections (chart above readouts, lists).
    var isTall: Bool { self == .tall || self == .large }

    /// The single-cell / single-line classes, where only one element fits.
    var isMinimal: Bool { self == .icon || self == .strip }
}

extension HomeSpan {
    /// Layout class for this span. See `HomeWidgetLayoutClass`.
    var layoutClass: HomeWidgetLayoutClass { HomeWidgetLayoutClass(span: self) }

    /// At least four columns (the full portrait page width).
    var isWide: Bool { columns >= HomeGridMetrics.columns }

    /// At least four rows.
    var isTall: Bool { rows >= 4 }

    /// Columns ÷ rows; > 1 means landscape-shaped.
    var aspectRatio: CGFloat { CGFloat(columns) / CGFloat(rows) }
}

// MARK: - Environment

private struct HomeSpanKey: EnvironmentKey {
    /// `nil` outside the Home Screen (dashboard, detail views, full-screen
    /// features): widgets then fall back to their legacy behaviour.
    static let defaultValue: HomeSpan? = nil
}

extension EnvironmentValues {
    /// Span of the Home Screen tile this view is drawn in, or `nil` when the
    /// view is not on the Home Screen. While an edge is dragged it is the
    /// live, snapped target span.
    var homeSpan: HomeSpan? {
        get { self[HomeSpanKey.self] }
        set { self[HomeSpanKey.self] = newValue }
    }

    /// Layout class of `homeSpan`, or `nil` when not on the Home Screen.
    /// Read-only; set `\.homeSpan` instead.
    var homeWidgetLayoutClass: HomeWidgetLayoutClass? {
        homeSpan?.layoutClass
    }
}
