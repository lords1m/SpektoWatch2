import SwiftUI

// MARK: - Title beside the hero value
//
// Home tiles have no header strip. A widget carries its own title: when it has
// a hero value, the title sits to the right of that number with the measured
// quantity (or another short subtitle) underneath, right-aligned, so the row
// above the chart is saved for content.
//
//     62,4 dB(A)            Pegelverlauf
//                                    LAF
//
// When the block does not fit beside the hero (two-column tiles, narrow
// halves of wide tiles) the row falls back to one caption line above the hero:
// "Pegelverlauf · LAF".

/// Title (tinted) with an optional secondary subtitle underneath.
struct HomeWidgetTitleBlock: View {
    let title: String
    var subtitle: String?
    var tint: Color
    var alignment: HorizontalAlignment = .trailing

    var body: some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(title)
                .font(.widgetTitle)
                .foregroundStyle(tint)
                .lineLimit(1)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.widgetCaption())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

/// Single caption line: tinted title followed by the secondary subtitle.
struct HomeWidgetTitleCaption: View {
    let title: String
    var subtitle: String?
    var tint: Color

    var body: some View {
        (Text(title).font(.widgetTitle).foregroundStyle(tint)
            + Text(subtitle.map { " · \($0)" } ?? "").font(.widgetCaption()).foregroundStyle(.secondary))
            .lineLimit(1)
    }
}

/// Hero value on the leading side, title block trailing, top-aligned.
/// Falls back to the caption line above the hero when the block doesn't fit.
struct HomeWidgetHeroRow<Hero: View>: View {
    let title: String
    var subtitle: String?
    var tint: Color
    @ViewBuilder var hero: () -> Hero
    @Environment(\.homeSpan) private var homeSpan

    var body: some View {
        // Narrower than the full page width, the caption line is always used.
        // Letting fit decide there made neighbouring sizes flip between the
        // two styles (3×2 trailing, 3×3 caption).
        if let homeSpan, homeSpan.columns < HomeGridMetrics.columns {
            captionLayout
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 8) {
                    hero()
                    Spacer(minLength: 8)
                    HomeWidgetTitleBlock(title: title, subtitle: subtitle, tint: tint)
                }
                captionLayout
            }
        }
    }

    private var captionLayout: some View {
        VStack(alignment: .leading, spacing: 2) {
            HomeWidgetTitleCaption(title: title, subtitle: subtitle, tint: tint)
            hero()
        }
    }
}
