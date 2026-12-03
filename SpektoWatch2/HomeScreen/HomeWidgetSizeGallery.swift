#if DEBUG
import SwiftUI

/// DEBUG layout check: one widget type at every Home span it allows, each
/// laid out at its true grid size (then scaled to fit) over the real
/// wallpaper, so all sizes can be compared in one screenshot.
///
/// Launch with `-HomeWidgetGallery <case name>` (e.g. `levelMeter`), and
/// optionally `-HomeWidgetGalleryRows 2-4` and
/// `-HomeWidgetGallerySettings key=value,key=value`.
enum HomeWidgetGalleryLaunch {
    static var type: AudioWidgetType? {
        guard let name = value(after: "-HomeWidgetGallery") else { return nil }
        // `allCases` lists only the types the catalogue offers; the gallery
        // checks every type, so map the case names explicitly.
        let all: [AudioWidgetType] = [.spectrogram, .waterfall, .levelHistory, .frequencyDisplay, .levelMeter,
                                      .octaveBands, .phaseMeter, .singleValue, .toneGenerator, .spektralanalyseLab,
                                      .audioEditor, .recordings, .settings]
        return all.first { String(describing: $0) == name || $0.rawValue == name }
    }

    static var rows: ClosedRange<Int> {
        guard let raw = value(after: "-HomeWidgetGalleryRows") else { return 1...HomeGridMetrics.maxRows }
        let parts = raw.split(separator: "-").compactMap { Int($0) }
        guard let lo = parts.first else { return 1...HomeGridMetrics.maxRows }
        return lo...max(lo, parts.last ?? lo)
    }

    static var page: Int {
        Int(value(after: "-HomeWidgetGalleryPage") ?? "0") ?? 0
    }

    static var settings: [String: String] {
        guard let raw = value(after: "-HomeWidgetGallerySettings") else { return [:] }
        var result: [String: String] = [:]
        for pair in raw.split(separator: ",") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2 { result[kv[0]] = kv[1] }
        }
        return result
    }

    private static func value(after flag: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: flag), args.indices.contains(i + 1) else { return nil }
        return args[i + 1]
    }
}

struct HomeWidgetSizeGallery: View {
    let type: AudioWidgetType
    let rows: ClosedRange<Int>
    let settings: [String: String]
    let audioEngine: AudioEngine
    let fftConfig: FFTConfiguration

    private struct Cell: Identifiable {
        let span: HomeSpan
        let widget: WidgetConfiguration
        let frame: CGRect
        var id: HomeSpan { span }
    }

    /// Every allowed span, flowed into lines left to right at true size,
    /// lines broken into pages that fit the screen.
    private func pages(_ metrics: HomeGridMetrics, width: CGFloat, height: CGFloat) -> [[[Cell]]] {
        let range = WidgetConfiguration.homeSpanRange(for: type)
        let lo = max(range.min.rows, rows.lowerBound)
        let hi = min(range.max.rows, rows.upperBound)
        guard lo <= hi else { return [] }
        var cells: [Cell] = []
        for c in range.min.columns...range.max.columns {
            for r in lo...hi {
                let span = HomeSpan(columns: c, rows: r)
                guard WidgetConfiguration.normalizedHomeSpan(span, for: type, settings: settings) == span else { continue }
                let widget = WidgetConfiguration(type: type, size: WidgetConfiguration.legacySize(for: span),
                                                 settings: settings, homeSpan: span)
                cells.append(Cell(span: span, widget: widget,
                                  frame: metrics.frame(column: 0, row: 0, span: span, isIcon: false)))
            }
        }
        let gap: CGFloat = 10
        var lines: [[Cell]] = []
        var line: [Cell] = []
        var used: CGFloat = 0
        for cell in cells {
            if !line.isEmpty && used + gap + cell.frame.width > width {
                lines.append(line); line = []; used = 0
            }
            used += (line.isEmpty ? 0 : gap) + cell.frame.width
            line.append(cell)
        }
        if !line.isEmpty { lines.append(line) }
        var result: [[[Cell]]] = []
        var page: [[Cell]] = []
        var pageHeight: CGFloat = 0
        for l in lines {
            let h = (l.map(\.frame.height).max() ?? 0) + 16 + gap
            if !page.isEmpty && pageHeight + h > height {
                result.append(page); page = []; pageHeight = 0
            }
            page.append(l); pageHeight += h
        }
        if !page.isEmpty { result.append(page) }
        return result
    }

    /// Lets the screenshot script know how many pages to capture.
    private static func reportPageCount(_ count: Int) {
        guard let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        try? "\(count)".write(to: dir.appendingPathComponent("gallery_pages.txt"), atomically: true, encoding: .utf8)
    }

    var body: some View {
        GeometryReader { geo in
            let metrics = HomeGridMetrics(width: geo.size.width)
            let all = pages(metrics, width: geo.size.width - 2 * metrics.margin, height: geo.size.height - 90)
            let index = min(HomeWidgetGalleryLaunch.page, max(0, all.count - 1))
            let _ = Self.reportPageCount(all.count)
            FerriteGlassGroup(spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("\(type.rawValue) · Seite \(index + 1)/\(all.count)")
                        .font(.caption.bold())
                    if all.indices.contains(index) {
                        ForEach(Array(all[index].enumerated()), id: \.offset) { _, line in
                            HStack(alignment: .top, spacing: 10) {
                                ForEach(line) { cell in
                                    VStack(alignment: .leading, spacing: 2) {
                                        WidgetCardView(
                                            widget: cell.widget,
                                            audioEngine: audioEngine,
                                            fftConfig: fftConfig,
                                            isEditMode: false,
                                            onDelete: {},
                                            onResize: { _ in },
                                            onUpdateSettings: { _ in },
                                            chrome: .homeWidget,
                                            heightOverride: cell.frame.height
                                        )
                                        .environment(\.homeSpan, cell.span)
                                        .dynamicTypeSize(...HomeWidgetTypography.maximumDynamicTypeSize)
                                        .frame(width: cell.frame.width, height: cell.frame.height)
                                        Text(cell.span.label).font(.caption2.monospacedDigit())
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, metrics.margin)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .background(HomeMeshWallpaper())
        // Live test signal so every kernel shows real data.
        .task {
            try? await Task.sleep(for: .seconds(1))
            if audioEngine.engineStatus != .running { audioEngine.startLiveMode() }
        }
    }
}
#endif
