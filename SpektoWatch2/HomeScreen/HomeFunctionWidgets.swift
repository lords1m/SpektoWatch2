import SwiftUI
import UIKit

// MARK: - Shared helpers for the function widgets
//
// Recordings and Editor lay their rows out by the Home Screen layout class
// (`\.homeWidgetLayoutClass`); off the Home Screen (`nil`) they fall back to
// the tile geometry. Rows never ellipsize their captions: a caption drops
// its least important part (`ViewThatFits`), and a list shows fewer columns
// rather than squeezing them.

enum HomeFunctionWidgetText {
    /// Day group label: "Heute", "Gestern", else a short, locale-aware date
    /// ("3. Dez."; with the year when it isn't the current one).
    static func dayLabel(for date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        if calendar.isDateInToday(date) {
            return String(localized: "home_widget.recordings.today", defaultValue: "Heute")
        }
        if calendar.isDateInYesterday(date) {
            return String(localized: "home_widget.recordings.yesterday", defaultValue: "Gestern")
        }
        if calendar.isDate(date, equalTo: now, toGranularity: .year) {
            return date.formatted(.dateTime.day().month())
        }
        return date.formatted(.dateTime.day().month().year())
    }

    /// Duration for VoiceOver, e.g. "2 Minuten, 14 Sekunden".
    static func spokenDuration(_ seconds: TimeInterval) -> String {
        Duration.seconds(max(0, seconds.rounded()))
            .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }

    /// Splits `items` column-major into at most `columns` columns of at most
    /// `perColumn` items each.
    static func split<T>(_ items: [T], columns: Int, perColumn: Int) -> [[T]] {
        guard columns > 0, perColumn > 0 else { return [] }
        var result: [[T]] = []
        var start = 0
        while start < items.count && result.count < columns {
            let end = min(items.count, start + perColumn)
            result.append(Array(items[start..<end]))
            start = end
        }
        return result
    }

    /// Narrowest column a list row stays readable in; below this a widget
    /// shows one column instead of two.
    static let minimumColumnWidth: CGFloat = 140

    /// "2 Std. 14 Min." (at most two units, abbreviated) for a total duration.
    static func totalDuration(_ seconds: TimeInterval) -> String {
        Duration.seconds(max(0, seconds.rounded()))
            .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
    }
}

/// Count hero for the Home tiles of Recordings and Editor ("12").
struct HomeFunctionCountHero: View {
    let count: Int

    var body: some View {
        Text(verbatim: "\(count)")
            .widgetHeroFont(size: 28)
            .foregroundStyle(.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
    }
}

// MARK: - Recordings Home Live Widget

struct RecordingsHomeWidget: View {
    @Environment(AppServices.self) private var services
    @Environment(\.homeWidgetLayoutClass) private var homeLayoutClass

    @State private var showRecordingsList = false
    @State private var selectedRecording: Recording?
    @State private var showStartFailed = false

    // Row metrics scale with Dynamic Type so the capacity estimate matches
    // what is drawn.
    @ScaledMetric(relativeTo: .footnote) private var rowHeight: CGFloat = 34
    @ScaledMetric(relativeTo: .caption) private var sectionHeaderHeight: CGFloat = 18
    @ScaledMetric(relativeTo: .caption) private var summaryHeight: CGFloat = 20
    /// Home hero row; sized for the stacked variant (caption line above the
    /// hero) so the row capacity never overshoots.
    @ScaledMetric(relativeTo: .largeTitle) private var heroBlockHeight: CGFloat = 46

    private let rowSpacing: CGFloat = 4
    private let columnSpacing: CGFloat = 12

    /// Title block and hero row only on the Home Screen.
    private var isOnHome: Bool { homeLayoutClass != nil }

    private var recordings: [Recording] {
        services.recordingManager.recordings
    }

    private var tint: Color { AudioWidgetType.recordings.glassTint }

    /// One list row; `dayLabel` is set on the first row of a day (and on the
    /// first row of every column), so the date shows only when it changes.
    private struct Entry: Identifiable {
        let recording: Recording
        let dayLabel: String?
        let showsSectionHeader: Bool
        var id: UUID { recording.id }
    }

    private enum Arrangement: Equatable {
        /// One line (1×1, one-row strips): count only.
        case line
        /// Count line plus a list in `columns` columns.
        case list(columns: Int, sectionHeaders: Bool)
    }

    private func arrangement(for size: CGSize) -> Arrangement {
        let wantsTwoColumns: Bool
        let sectionHeaders: Bool
        if let layoutClass = homeLayoutClass {
            switch layoutClass {
            case .icon, .strip:
                return .line
            case .column, .compact, .tall:
                wantsTwoColumns = false
            case .wide, .large:
                wantsTwoColumns = true
            }
            sectionHeaders = layoutClass.isTall
        } else {
            if size.height < 60 { return .line }
            wantsTwoColumns = size.width >= 300
            sectionHeaders = size.height >= 220
        }
        let twoColumnsFit = (size.width - columnSpacing) / 2 >= HomeFunctionWidgetText.minimumColumnWidth
        return .list(columns: wantsTwoColumns && twoColumnsFit ? 2 : 1, sectionHeaders: sectionHeaders)
    }

    var body: some View {
        GeometryReader { geo in
            let size = CGSize(width: max(0, geo.size.width - 12), height: max(0, geo.size.height - 4))
            Group {
                if recordings.isEmpty {
                    HomeWidgetPlaceholder(
                        .empty(
                            symbol: "waveform",
                            title: String(localized: "home_widget.recordings.empty.title", defaultValue: "Keine Aufnahmen"),
                            action: recordAction
                        ),
                        tint: tint
                    )
                    .overlay(alignment: .topLeading) {
                        if let layoutClass = homeLayoutClass, !layoutClass.isMinimal {
                            HomeWidgetTitleCaption(title: String(localized: "Aufnahmen"), tint: tint)
                                .padding(.horizontal, 6)
                                .padding(.top, 2)
                                .allowsHitTesting(false)
                        }
                    }
                } else {
                    let resolved = self.arrangement(for: size)
                    content(resolved, size: size)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .animation(.widgetReflow, value: resolved)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .sheet(isPresented: $showRecordingsList) {
            RecordingsListView()
                .environment(services)
                .polishedSheetChrome()
        }
        .sheet(item: $selectedRecording) { rec in
            NavigationStack {
                RecordingDetailView(recording: rec)
                    .environment(services)
            }
            .polishedSheetChrome()
        }
        .alert(String(localized: "recording.start_failed.title"), isPresented: $showStartFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(String(localized: "recording.start_failed.message"))
        }
    }

    // MARK: Empty state action

    /// "Aufnehmen" in the empty state: the same start path as the control
    /// bar's record button. The control bar (which observes the engine)
    /// stops and saves the recording. `nil` while audio isn't ready or a
    /// recording is already starting / running.
    private var recordAction: HomeWidgetPlaceholder.Action? {
        guard let audioEngine = services.audioEngine,
              !services.recordingManager.isRecording,
              !audioEngine.recording.isRecordingToFile,
              audioEngine.engineStatus != .starting
        else { return nil }
        return HomeWidgetPlaceholder.Action(
            title: String(localized: "home_widget.recordings.empty.record", defaultValue: "Aufnehmen")
        ) {
            startRecording(audioEngine)
        }
    }

    private func startRecording(_ audioEngine: AudioEngine) {
        guard audioEngine.engineStatus != .starting,
              !services.recordingManager.isRecording,
              !audioEngine.recording.isRecordingToFile
        else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        audioEngine.recording.isMeasurementRecording = true
        guard services.recordingManager.startRecording(audioEngine: audioEngine) else {
            showStartFailed = true
            return
        }
        if !audioEngine.startRecording() {
            services.recordingManager.cancelRecordingStartup()
            showStartFailed = true
        }
    }

    // MARK: Content

    private var countText: String {
        String(localized: "home_widget.recordings.count", defaultValue: "\(recordings.count) Aufnahmen")
    }

    @ViewBuilder
    private func content(_ arrangement: Arrangement, size: CGSize) -> some View {
        switch arrangement {
        case .line:
            summaryButton(showsChevron: false)
                .frame(maxHeight: .infinity)
        case .list(let columns, let sectionHeaders):
            if isOnHome {
                homeList(columns: columns, sectionHeaders: sectionHeaders, size: size)
            } else {
                let listHeight = size.height - summaryHeight - rowSpacing
                let columnWidth = (size.width - CGFloat(columns - 1) * columnSpacing) / CGFloat(columns)
                let entryColumns = layoutColumns(count: columns, height: listHeight, sectionHeaders: sectionHeaders)
                VStack(alignment: .leading, spacing: rowSpacing) {
                    summaryButton(showsChevron: true)
                        .frame(height: summaryHeight)
                    HStack(alignment: .top, spacing: columnSpacing) {
                        ForEach(entryColumns.indices, id: \.self) { index in
                            VStack(alignment: .leading, spacing: rowSpacing) {
                                ForEach(entryColumns[index]) { entry in
                                    entryView(entry)
                                        .transition(.widgetElement)
                                }
                            }
                            .frame(width: max(0, columnWidth), alignment: .topLeading)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    /// Home list: the hero row ("12" + title block) tops the first column,
    /// the rows fill what is left of it; further columns start at the top.
    private func homeList(columns: Int, sectionHeaders: Bool, size: CGSize) -> some View {
        let columnWidth = (size.width - CGFloat(columns - 1) * columnSpacing) / CGFloat(columns)
        let laidOut = layoutColumns(
            count: columns,
            height: size.height,
            firstColumnReserve: heroBlockHeight + rowSpacing,
            sectionHeaders: sectionHeaders
        )
        // The hero row stays even when no row fits below it.
        let entryColumns = laidOut.isEmpty ? [[Entry]()] : laidOut
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: columnSpacing) {
                ForEach(entryColumns.indices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: rowSpacing) {
                        if index == 0 { heroButton }
                        ForEach(entryColumns[index]) { entry in
                            entryView(entry)
                                .transition(.widgetElement)
                        }
                    }
                    .frame(width: max(0, columnWidth), alignment: .topLeading)
                }
            }
            Spacer(minLength: 0)
        }
    }

    /// Total length, shown as the subtitle (summed from the loaded array).
    private var totalDurationText: String {
        HomeFunctionWidgetText.totalDuration(recordings.reduce(0) { $0 + $1.duration })
    }

    /// Hero row: count, title "Aufnahmen" and the total duration; the way to
    /// the full list.
    private var heroButton: some View {
        let total = recordings.reduce(0) { $0 + $1.duration }
        return Button {
            showRecordingsList = true
        } label: {
            HomeWidgetHeroRow(
                title: String(localized: "Aufnahmen"),
                subtitle: totalDurationText,
                tint: tint
            ) {
                HomeFunctionCountHero(count: recordings.count)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(countText), \(HomeFunctionWidgetText.spokenDuration(total))"))
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(Text(String(localized: "home_widget.recordings.show_all", defaultValue: "Alle anzeigen")))
    }

    /// "12 Aufnahmen ›": the count, and the way to the full list.
    private func summaryButton(showsChevron: Bool) -> some View {
        Button {
            showRecordingsList = true
        } label: {
            HStack(spacing: 4) {
                ViewThatFits(in: .horizontal) {
                    Text(countText)
                    Text(verbatim: "\(recordings.count)")
                }
                .font(.widgetCaption(weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                Spacer(minLength: 0)
                if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.widgetAxis(weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(countText))
        .accessibilityHint(Text(String(localized: "home_widget.recordings.show_all", defaultValue: "Alle anzeigen")))
    }

    /// Fills up to `count` columns top to bottom with as many rows as fit in
    /// `height`. Section headers ("Heute", "Gestern" …) only where
    /// `sectionHeaders` is set; otherwise the first row of a day carries the
    /// day in its caption.
    private func layoutColumns(
        count: Int,
        height: CGFloat,
        firstColumnReserve: CGFloat = 0,
        sectionHeaders: Bool
    ) -> [[Entry]] {
        let calendar = Calendar.current
        let now = Date.now
        let source = recordings
        var result: [[Entry]] = []
        var index = 0
        for columnIndex in 0..<max(0, count) {
            let available = height - (columnIndex == 0 ? firstColumnReserve : 0)
            var column: [Entry] = []
            var used: CGFloat = 0
            var previousDay: Date?
            while index < source.count {
                let recording = source[index]
                let day = calendar.startOfDay(for: recording.startDate)
                let startsGroup = previousDay != day
                let needsHeader = sectionHeaders && startsGroup
                var cost = rowHeight
                if needsHeader { cost += sectionHeaderHeight + rowSpacing }
                if !column.isEmpty { cost += rowSpacing }
                guard used + cost <= available else { break }
                column.append(Entry(
                    recording: recording,
                    dayLabel: startsGroup
                        ? HomeFunctionWidgetText.dayLabel(for: recording.startDate, now: now, calendar: calendar)
                        : nil,
                    showsSectionHeader: needsHeader
                ))
                used += cost
                previousDay = day
                index += 1
            }
            if column.isEmpty { break }
            result.append(column)
        }
        return result
    }

    @ViewBuilder
    private func entryView(_ entry: Entry) -> some View {
        if entry.showsSectionHeader, let day = entry.dayLabel {
            Text(day)
                .font(.widgetCaption(weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(height: sectionHeaderHeight, alignment: .bottomLeading)
                .accessibilityAddTraits(.isHeader)
        }
        recordingRow(entry)
    }

    private func recordingRow(_ entry: Entry) -> some View {
        let recording = entry.recording
        // The day is in the section header when there is one.
        let inlineDay = entry.showsSectionHeader ? nil : entry.dayLabel
        let time = recording.startDate.formatted(date: .omitted, time: .shortened)
        let duration = recording.formattedDuration
        let spokenDay = HomeFunctionWidgetText.dayLabel(for: recording.startDate)
        let spokenLabel = "\(recording.name), \(HomeFunctionWidgetText.spokenDuration(recording.duration)), \(spokenDay)"
        return Button {
            selectedRecording = recording
        } label: {
            HStack(spacing: 8) {
                Image(systemName: recording.assetKind == .measurement ? "gauge.with.dots.needle.33percent" : "waveform")
                    .font(.widgetCaption(weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint.opacity(0.12)))
                VStack(alignment: .leading, spacing: 0) {
                    Text(recording.name)
                        .font(.system(.footnote, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    // Drop the least important part instead of ellipsizing.
                    ViewThatFits(in: .horizontal) {
                        captionText([inlineDay, time, duration])
                        captionText([inlineDay, duration])
                        captionText([duration])
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: rowHeight - 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spokenLabel))
        .accessibilityAddTraits(.isButton)
    }

    private func captionText(_ parts: [String?]) -> some View {
        Text(verbatim: parts.compactMap { $0 }.joined(separator: " · "))
            .font(.widgetCaption())
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }
}

/// Title and icon, or the icon alone in a narrow widget; the switch
/// cross-fades instead of truncating the title mid-word.
struct AdaptiveLabelStyle: LabelStyle {
    var iconOnly: Bool

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon
            if !iconOnly {
                configuration.title
                    .transition(.opacity)
            }
        }
    }
}

// MARK: - Settings Quick Live Widget

struct SettingsQuickWidget: View {
    var audioEngine: AudioEngine
    @Environment(AppServices.self) private var services
    @Environment(\.homeWidgetLayoutClass) private var homeLayoutClass

    @State private var showSettings = false
    @State private var selectedSource: MicrophoneSource = .iPhone
    @State private var watchGain: Float = 1.0

    @ScaledMetric(relativeTo: .footnote) private var statusRowHeight: CGFloat = 26
    @ScaledMetric(relativeTo: .footnote) private var pickerHeight: CGFloat = 32
    /// Home hero row (source name); sized for the stacked variant.
    @ScaledMetric(relativeTo: .largeTitle) private var heroBlockHeight: CGFloat = 46

    /// Segment order of the weighting control.
    private static let weightingOrder: [FrequencyWeighting] = [.a, .c, .z]

    /// Per-segment width from which "dB(A)" fits instead of "A".
    private static let fullLabelSegmentWidth: CGFloat = 46

    /// On the Home Screen the weighting control is the only control; the
    /// gear (full settings) stays for the classic dashboard only.
    private var isOnHome: Bool { homeLayoutClass != nil }

    private var activeSourceLabel: String {
        audioEngine.activeMicrophoneSource == .appleWatch ? "Apple Watch" : "iPhone"
    }

    private enum Arrangement: Equatable {
        /// One row: the control alone.
        case controlOnly
        /// Status rows left, control right (4×2, 4×3).
        case sideBySide
        /// Status rows above the control.
        case stacked
    }

    private func arrangement(for size: CGSize) -> Arrangement {
        if let layoutClass = homeLayoutClass {
            switch layoutClass {
            case .icon, .strip: return .controlOnly
            case .wide: return .sideBySide
            case .column, .compact, .tall, .large: return .stacked
            }
        }
        if size.height < pickerHeight + statusRowHeight { return .controlOnly }
        return size.width >= 300 && size.height < 200 ? .sideBySide : .stacked
    }

    var body: some View {
        GeometryReader { geo in
            let size = CGSize(width: max(0, geo.size.width - 12), height: max(0, geo.size.height - 4))
            let resolved = self.arrangement(for: size)
            content(resolved, size: size)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                .animation(.widgetReflow, value: resolved)
        }
        .sheet(isPresented: $showSettings) {
            SettingsRootView(
                selectedMicrophoneSource: $selectedSource,
                watchGain: $watchGain,
                audioEngine: audioEngine
            )
            .environment(services)
            .polishedSheetChrome()
        }
    }

    // MARK: Status rows

    private struct StatusItem: Identifiable {
        let id: String
        let label: Text
        let value: String
        let symbol: String
    }

    private var statusItems: [StatusItem] {
        // On the Home Screen the source is the hero, not a row.
        let micRow = StatusItem(
            id: "mic",
            label: Text("Mikrofon"),
            value: activeSourceLabel,
            symbol: audioEngine.activeMicrophoneSource == .appleWatch ? "applewatch" : "mic.fill"
        )
        var items: [StatusItem] = isOnHome ? [] : [micRow]
        items += [
            StatusItem(
                id: "offset",
                label: Text(String(localized: "home_widget.settings.offset", defaultValue: "Offset")),
                value: String(format: "%+.1f dB", audioEngine.calibrationOffset),
                symbol: "tuningfork"
            ),
            StatusItem(
                id: "time",
                label: Text("Zeit"),
                value: audioEngine.timeWeighting.rawValue,
                symbol: "timer"
            ),
        ]
        return items
    }

    private func statusRow(_ item: StatusItem) -> some View {
        // Drop the symbol, then the label, rather than truncating.
        ViewThatFits(in: .horizontal) {
            statusRowContent(item, showsSymbol: true, showsLabel: true)
            statusRowContent(item, showsSymbol: false, showsLabel: true)
            statusRowContent(item, showsSymbol: true, showsLabel: false)
        }
        .frame(minHeight: statusRowHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.label + Text(verbatim: ", \(item.value)"))
    }

    private func statusRowContent(_ item: StatusItem, showsSymbol: Bool, showsLabel: Bool) -> some View {
        HStack(spacing: 8) {
            if showsSymbol {
                Image(systemName: item.symbol)
                    .font(.widgetCaption(weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
            }
            if showsLabel {
                item.label
                    .font(.system(.footnote, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            Spacer(minLength: 6)
            Text(verbatim: item.value)
                .font(.system(.footnote, weight: .semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .fixedSize()
        }
    }

    private func statusList(maxRows: Int) -> some View {
        VStack(spacing: 2) {
            ForEach(statusItems.prefix(max(0, maxRows))) { item in
                statusRow(item)
                    .transition(.widgetElement)
            }
        }
    }

    // MARK: Home hero

    /// Source name as the hero, title "Einstellungen" with subtitle
    /// "Mikrofon" beside it (caption line above when narrow).
    private var heroRow: some View {
        let title = String(localized: "Einstellungen")
        let subtitle = String(localized: "Mikrofon")
        return HomeWidgetHeroRow(title: title, subtitle: subtitle, tint: AudioWidgetType.settings.glassTint) {
            Text(verbatim: activeSourceLabel)
                .widgetHeroFont(size: 24)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(title), \(subtitle), \(activeSourceLabel)"))
    }

    // MARK: Weighting control

    private func weightingPicker(width: CGFloat) -> some View {
        let fullLabels = width / CGFloat(Self.weightingOrder.count) >= Self.fullLabelSegmentWidth
        return Picker("Bewertung", selection: Binding(
            get: { audioEngine.frequencyWeighting },
            set: { audioEngine.setFrequencyWeighting($0) }
        )) {
            ForEach(Self.weightingOrder, id: \.self) { weighting in
                Text(verbatim: fullLabels ? "dB(\(weighting.rawValue))" : weighting.rawValue)
                    .tag(weighting)
            }
        }
        .pickerStyle(.segmented)
    }

    /// Legacy (dashboard only): opens the full settings.
    private var settingsButton: some View {
        Button {
            selectedSource = audioEngine.activeMicrophoneSource ?? .iPhone
            watchGain = UserDefaults.standard.object(forKey: PersistenceKeys.Watch.gain) as? Float ?? 1.0
            showSettings = true
        } label: {
            Image(systemName: "gearshape.fill")
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 44, height: 36)
                .background(Capsule().fill(Color.primary.opacity(0.08)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Einstellungen öffnen")
    }

    private func controlRow(width: CGFloat) -> some View {
        let gearWidth: CGFloat = isOnHome ? 0 : 44 + 8
        return HStack(spacing: 8) {
            weightingPicker(width: max(0, width - gearWidth))
            if !isOnHome { settingsButton }
        }
    }

    // MARK: Content

    @ViewBuilder
    private func content(_ arrangement: Arrangement, size: CGSize) -> some View {
        switch arrangement {
        case .controlOnly:
            controlRow(width: size.width)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .sideBySide:
            let spacing: CGFloat = 16
            let columnWidth = max(0, (size.width - spacing) / 2)
            let reserved = isOnHome ? heroBlockHeight + 2 : 0
            let rows = Int((size.height - reserved + 2) / (statusRowHeight + 2))
            HStack(alignment: .center, spacing: spacing) {
                VStack(alignment: .leading, spacing: 2) {
                    if isOnHome { heroRow }
                    statusList(maxRows: rows)
                }
                .frame(width: columnWidth)
                controlRow(width: columnWidth)
                    .frame(width: columnWidth)
            }
            .frame(maxHeight: .infinity)
        case .stacked:
            let reserved = isOnHome ? heroBlockHeight + 10 : 0
            let room = size.height - pickerHeight - 10 - reserved
            let rows = room > 0 ? Int((room + 2) / (statusRowHeight + 2)) : 0
            VStack(alignment: .leading, spacing: 10) {
                if isOnHome { heroRow }
                if rows > 0 {
                    statusList(maxRows: rows)
                }
                Spacer(minLength: 0)
                controlRow(width: size.width)
            }
        }
    }
}
