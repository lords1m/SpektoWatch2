import Foundation
import CoreGraphics

enum WidgetDisplayStyle: String, Codable, CaseIterable, Equatable, Identifiable {
    case liveWidget
    case icon

    var id: String { rawValue }

    var label: String {
        switch self {
        case .liveWidget: return "Live-Widget"
        case .icon:       return "Icon"
        }
    }
}

enum AudioWidgetType: String, Codable, CaseIterable, Identifiable {
    case spectrogram = "Spektrogramm"
    case waterfall = "Wasserfall"
    case levelHistory = "Pegelverlauf"
    case frequencyDisplay = "Frequenz-Spektrum"
    case levelMeter = "Pegel-Meter"
    case octaveBands = "1/3 Oktavbänder"
    case phaseMeter = "Phasen-Meter"
    case singleValue = "Einzelwert"
    case toneGenerator = "Tongenerator"
    case spektralanalyseLab = "Spektralanalyse-Labor"
    case audioEditor = "Audio-Editor"
    case recordings = "Aufnahmen"
    case settings = "Einstellungen"

    var id: String { rawValue }

    /// Hidden from picker/presets; stripped from saved layouts on load.
    /// Enum cases remain for backward-compatible JSON decoding.
    static let deactivated: Set<AudioWidgetType> = [.waterfall, .phaseMeter]

    var isAvailable: Bool { !Self.deactivated.contains(self) }

    static var allCases: [AudioWidgetType] { AudioToolCatalog.availableTypes }
}

/// Decodes a `WidgetConfiguration`, returning `nil` only when the entry has a
/// valid JSON object whose `type` string refers to a removed `AudioWidgetType`
/// (e.g. legacy `"Sound Masking"`). Genuinely malformed JSON still throws so
/// corruption guards stay intact.
struct LossyWidgetElement: Decodable {
    let widget: WidgetConfiguration?

    private enum TypeKey: String, CodingKey {
        case type
    }

    init(from decoder: Decoder) throws {
        let typeContainer = try decoder.container(keyedBy: TypeKey.self)
        let rawType = try typeContainer.decode(String.self, forKey: .type)
        guard AudioWidgetType(rawValue: rawType) != nil else {
            self.widget = nil
            return
        }
        self.widget = try WidgetConfiguration(from: decoder)
    }
}

/// Discrete grid cell occupancy for a widget. Always integer rows + columns —
/// half-rows are gone in M8 (see `agent/milestones/milestone-8-widget-sizing-refactor.md`).
///
/// Construction does **not** enforce per-type bounds: a bare `WidgetSize` is
/// the unit, and clamping against the widget type's range happens at the
/// container layer (`WidgetConfiguration.init(from:)`, `DashboardManager.resizeWidget`,
/// `WidgetCardView.handleResize`). Keeping the model dumb avoids
/// `WidgetSize` needing to know about `AudioWidgetType`.
///
/// The only invariant enforced here is the absolute floor: a widget cannot
/// have `< 1` columns or rows because that produces a zero-sized drawable and
/// crashes the Metal-backed widgets' draw loop (originally the M3
/// `minimumRows = 0.5` clamp; now hard `1`).
struct WidgetSize: Codable, Equatable {
    /// Hard floor enforced by the model. Per-type minimums are higher and
    /// applied at the container layer via `WidgetConfiguration.sizeRange(for:)`.
    static let absoluteMinimum: Int = 1

    var columns: Int

    private var _rows: Int

    var rows: Int {
        get { _rows }
        set { _rows = max(WidgetSize.absoluteMinimum, newValue) }
    }

    init(columns: Int, rows: Int) {
        self.columns = max(WidgetSize.absoluteMinimum, columns)
        self._rows = max(WidgetSize.absoluteMinimum, rows)
    }

    /// Legacy, type-agnostic row height fallback (pt). Prefer per-type
    /// `frameHeight` for rendering so compact defaults can differ by widget.
    var height: CGFloat {
        let baseHeight: CGFloat = 150
        let spacing: CGFloat = 12
        return CGFloat(rows) * baseHeight + CGFloat(max(0, rows - 1)) * spacing
    }

    // MARK: - Codable migration
    //
    // The JSON key is still `rows`, but the legacy value type was `Double`
    // (with 0.5-step support). The decoder accepts either — `Double` is
    // rounded to the nearest `Int`. Per-type clamping happens at the
    // `WidgetConfiguration` layer, not here.
    private enum CodingKeys: String, CodingKey {
        case columns
        case rows
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let columns = try container.decode(Int.self, forKey: .columns)
        let rows: Int
        if let intRows = try? container.decode(Int.self, forKey: .rows) {
            rows = intRows
        } else {
            let doubleRows = try container.decode(Double.self, forKey: .rows)
            rows = Int(doubleRows.rounded())
        }
        self.columns = max(WidgetSize.absoluteMinimum, columns)
        self._rows = max(WidgetSize.absoluteMinimum, rows)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(columns, forKey: .columns)
        try container.encode(rows, forKey: .rows)
    }

    /// Returns a new size clamped element-wise into the inclusive range
    /// `[min, max]`. Used by `WidgetConfiguration.init(from:)` and the
    /// resize handlers.
    func clamped(min minSize: WidgetSize, max maxSize: WidgetSize) -> WidgetSize {
        let cols = Swift.max(minSize.columns, Swift.min(maxSize.columns, columns))
        let rs   = Swift.max(minSize.rows,    Swift.min(maxSize.rows,    rows))
        return WidgetSize(columns: cols, rows: rs)
    }
}

struct GridPosition: Codable, Equatable {
    var index: Int
}

struct WidgetConfiguration: Identifiable, Codable, Equatable {
    let id: UUID
    var type: AudioWidgetType
    var gridPosition: GridPosition
    var size: WidgetSize
    var settings: [String: String]
    var displayStyle: WidgetDisplayStyle
    var preferredLiveSize: WidgetSize?
    /// Size in Home grid cells, capped at four columns and set by drag-resizing
    /// on the Home Screen. `nil` for widgets saved before spans existed — the
    /// Home Screen then derives one from `size` (`resolvedHomeSpan`).
    var homeSpan: HomeSpan?

    init(
        type: AudioWidgetType,
        size: WidgetSize,
        gridPosition: GridPosition = GridPosition(index: 0),
        settings: [String: String] = [:],
        displayStyle: WidgetDisplayStyle = .liveWidget,
        preferredLiveSize: WidgetSize? = nil,
        homeSpan: HomeSpan? = nil
    ) {
        self.id = UUID()
        self.homeSpan = homeSpan
        self.type = type
        self.displayStyle = displayStyle
        self.preferredLiveSize = preferredLiveSize
        self.size = WidgetConfiguration.normalizedSize(
            for: type,
            size: size,
            settings: settings,
            displayStyle: displayStyle
        )
        self.gridPosition = gridPosition
        self.settings = settings
    }

    // MARK: - Codable migration
    //
    // `type` must be decoded before `size` so that a legacy `WidgetSize`
    // with a half-row value (or a value outside the new per-type range)
    // gets clamped against the right range. The default synthesized
    // initializer would not guarantee ordering, hence the explicit form.

    private enum CodingKeys: String, CodingKey {
        case id
        case type
        case gridPosition
        case size
        case settings
        case displayStyle
        case preferredLiveSize
        case homeSpan
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.type = try container.decode(AudioWidgetType.self, forKey: .type)
        self.gridPosition = try container.decode(GridPosition.self, forKey: .gridPosition)
        self.settings = try container.decode([String: String].self, forKey: .settings)
        self.displayStyle = try container.decodeIfPresent(WidgetDisplayStyle.self, forKey: .displayStyle) ?? .liveWidget
        self.preferredLiveSize = try container.decodeIfPresent(WidgetSize.self, forKey: .preferredLiveSize)
        self.homeSpan = try container.decodeIfPresent(HomeSpan.self, forKey: .homeSpan)
        let rawSize = try container.decode(WidgetSize.self, forKey: .size)
        self.size = WidgetConfiguration.normalizedSize(
            for: self.type,
            size: rawSize,
            settings: self.settings,
            displayStyle: self.displayStyle
        )
    }

    /// Clamps to per-type range, then enforces level-meter long-axis minimum (2 grid cells).
    /// Compact `.icon` tiles always occupy 1×1.
    static func normalizedSize(
        for type: AudioWidgetType,
        size: WidgetSize,
        settings: [String: String],
        displayStyle: WidgetDisplayStyle = .liveWidget
    ) -> WidgetSize {
        if displayStyle == .icon {
            return WidgetSize(columns: 1, rows: 1)
        }
        let range = sizeRange(for: type, displayStyle: displayStyle)
        var clamped = size.clamped(min: range.min, max: range.max)
        if type == .levelMeter {
            clamped = normalizedLevelMeterSize(
                clamped,
                orientation: WidgetSettings.levelMeterOrientation(settings)
            )
        }
        return clamped
    }

    static func normalizedLevelMeterSize(
        _ size: WidgetSize,
        orientation: LevelMeterOrientation
    ) -> WidgetSize {
        let range = sizeRange(for: .levelMeter)
        var result = size.clamped(min: range.min, max: range.max)
        switch orientation {
        case .horizontal:
            if result.columns < 2 {
                result.columns = min(2, range.max.columns)
            }
        case .vertical:
            if result.rows < 2 {
                result.rows = min(2, range.max.rows)
            }
        }
        if result.columns == 1 && result.rows == 1 {
            result = orientation == .vertical
                ? WidgetSize(columns: 1, rows: 2)
                : WidgetSize(columns: 2, rows: 1)
        }
        return result.clamped(min: range.min, max: range.max)
    }

    // MARK: - Per-type sizing rules
    //
    // Single source of truth for what each widget type is allowed to occupy
    // in the 3-column dashboard grid. Read by:
    //   - `defaultSize(for:)` below (initial placement),
    //   - `init(from:)` above (legacy clamp on decode),
    //   - `DashboardManager.resizeWidget(...)` (programmatic resize),
    //   - `WidgetCardView.handleResize(...)` (drag resize).
    //
    // If you adjust the matrix here, no other call site needs updating.
    static func sizeRange(for type: AudioWidgetType, displayStyle: WidgetDisplayStyle = .liveWidget) -> (min: WidgetSize, max: WidgetSize) {
        if displayStyle == .icon {
            return (min: WidgetSize(columns: 1, rows: 1), max: WidgetSize(columns: 1, rows: 1))
        }
        switch type {
        case .spectrogram, .waterfall, .toneGenerator, .spektralanalyseLab:
            return (min: WidgetSize(columns: 2, rows: 2), max: WidgetSize(columns: 3, rows: 4))
        case .levelHistory, .frequencyDisplay, .octaveBands:
            return (min: WidgetSize(columns: 2, rows: 1), max: WidgetSize(columns: 3, rows: 3))
        case .levelMeter:
            return (min: WidgetSize(columns: 1, rows: 1), max: WidgetSize(columns: 3, rows: 4))
        case .phaseMeter:
            return (min: WidgetSize(columns: 1, rows: 1), max: WidgetSize(columns: 2, rows: 2))
        case .singleValue:
            return (min: WidgetSize(columns: 1, rows: 1), max: WidgetSize(columns: 3, rows: 3))
        case .audioEditor, .recordings, .settings:
            return (min: WidgetSize(columns: 2, rows: 1), max: WidgetSize(columns: 3, rows: 2))
        }
    }

    /// Base height (pt) for a single row of this widget type. Lowered from
    /// the old 200pt default to keep first-load dashboards denser and reduce
    /// excess vertical whitespace on phone screens.
    static func baseRowHeight(for type: AudioWidgetType, displayStyle: WidgetDisplayStyle = .liveWidget) -> CGFloat {
        if displayStyle == .icon {
            return 96
        }
        switch type {
        case .levelMeter:
            return 52
        case .singleValue, .phaseMeter:
            return 96
        case .audioEditor, .recordings, .settings:
            return 116
        default:
            return 150
        }
    }

    /// Total height for this widget's frame, derived from its type's base
    /// row height + spacing between rows. Replaces direct reads of
    /// `widget.size.height` so per-type row heights take effect.
    var frameHeight: CGFloat {
        let baseHeight = WidgetConfiguration.baseRowHeight(for: type, displayStyle: displayStyle)
        let spacing: CGFloat = 12
        return CGFloat(size.rows) * baseHeight + CGFloat(max(0, size.rows - 1)) * spacing
    }

    /// One widget per distinct normalized size for screenshot / audit layouts.
    /// Level meters need horizontal + vertical settings so 1-wide sizes survive
    /// `normalizedLevelMeterSize` (see `testWidgetSizeScreenshotPreset…`).
    static func sizeCatalogEntries(for type: AudioWidgetType) -> [WidgetConfiguration] {
        let range = sizeRange(for: type)
        let settingVariants: [[String: String]] = type == .levelMeter
            ? [
                [:],
                [WidgetSettings.levelMeterOrientationKey: LevelMeterOrientation.vertical.rawValue]
            ]
            : [[:]]

        var seen = Set<String>()
        var result: [WidgetConfiguration] = []

        for settings in settingVariants {
            for rows in range.min.rows...range.max.rows {
                for columns in range.min.columns...range.max.columns {
                    let config = WidgetConfiguration(
                        type: type,
                        size: WidgetSize(columns: columns, rows: rows),
                        gridPosition: GridPosition(index: result.count),
                        settings: settings
                    )
                    let key = "\(config.size.columns)x\(config.size.rows)"
                    guard seen.insert(key).inserted else { continue }
                    result.append(config)
                }
            }
        }
        return result
    }

    static func defaultSize(for type: AudioWidgetType) -> WidgetSize {
        switch type {
        case .spectrogram, .waterfall, .toneGenerator, .spektralanalyseLab:
            return WidgetSize(columns: 3, rows: 2)
        case .levelHistory, .frequencyDisplay, .octaveBands:
            return WidgetSize(columns: 3, rows: 1)
        case .levelMeter:
            return WidgetSize(columns: 2, rows: 1)
        case .phaseMeter:
            return WidgetSize(columns: 1, rows: 1)
        case .singleValue:
            return WidgetSize(columns: 1, rows: 1)
        case .audioEditor, .recordings:
            return WidgetSize(columns: 3, rows: 1)
        case .settings:
            return WidgetSize(columns: 2, rows: 1)
        }
    }
}

enum WidgetSettings {
    static let useWidgetOverridesKey = "useWidgetOverrides"
    static let defaultSpectrogramColormap = 0
    static let defaultTimeSpanSeconds = 5
    static let defaultSpectrogramSensitivity: Float = 90.0
    static let defaultSpectrumBandMode = "terz"
    static let defaultWaterfallSliceCount = 96
    /// Live and playback waterfalls resample to this many frequency bins.
    static let defaultWaterfallTargetFrequencyCount = 128
    // Magnitudes from AudioEngine are already calibrated dB SPL
    // (dBFS + calibrationOffset, see AudioEngine.swift line ~1303),
    // so the waterfall range lives in positive SPL space, not dBFS.
    static let defaultWaterfallMinDB: Float = 30
    static let defaultWaterfallMaxDB: Float = 110
    /// Peak markers are off by default — they add a lot of clutter to a dense
    /// history. Opt-in per widget.
    static let defaultWaterfallShowPeaks = false
    static let defaultSingleValueMetric = "LAF"
    static let singleValueRefreshRateKey = "singleValueRefreshRate"

    static func singleValueRefreshRate(_ settings: [String: String]) -> SingleValueRefreshRate {
        guard let raw = settings[singleValueRefreshRateKey],
              let rate = SingleValueRefreshRate(rawValue: raw) else {
            return .default
        }
        return rate
    }
    static let defaultLevelHistoryMetric = "AUTO"
    static let defaultWaterfallSpectrumMode = "continuous"
    // Shared Y-axis range defaults (dB SPL). Used by chart widgets
    // (LevelHistory, FrequencySpectrum) when no per-widget override
    // is configured. Waterfall uses its own range keys (waterfallMinDB
    // / waterfallMaxDB) — kept separate to preserve legacy decoding.
    static let defaultChartYMinDB: Float = 20
    static let defaultChartYMaxDB: Float = 110
    static let defaultChartShowGrid = true
    static let defaultHistorySmoothing: Float = 0
    static let defaultSpectrumShowLeq = true
    static let defaultLevelMeterShowPeak = true
    static let levelMeterOrientationKey = "levelMeterOrientation"
    static let defaultLevelMeterOrientation = LevelMeterOrientation.default

    static func levelMeterOrientation(_ settings: [String: String]) -> LevelMeterOrientation {
        guard let raw = settings[levelMeterOrientationKey],
              let orientation = LevelMeterOrientation(rawValue: raw) else {
            return defaultLevelMeterOrientation
        }
        return orientation
    }
    /// Per-widget noise floor in dB SPL. −120 means off (no suppression).
    /// Spectrogram: soft-knee gate below the floor. SingleValue: display guard.
    /// Waterfall: floor is minDB; soft-knee is always on (fixed 6 dB, no key needed).
    /// Chart widgets: floor is chartYMinDB; no separate key.
    static let defaultNoiseFloor: Float = -120.0
    /// Spectrogram-specific default threshold (dB SPL). Unlike the generic
    /// −120 "off" default, the spectrogram gates softly at 10 dB by default
    /// so quiet noise below the floor is suppressed out of the box.
    static let defaultSpectrogramNoiseFloor: Float = 10.0

    static func noiseFloorDB(_ settings: [String: String]) -> Float {
        guard usesWidgetOverrides(settings),
              let raw = settings["noiseFloor"],
              let v = Float(raw) else { return defaultNoiseFloor }
        return v
    }

    /// Noise floor for the spectrogram widget. Falls back to
    /// `defaultSpectrogramNoiseFloor` (10 dB) when no per-widget override.
    static func spectrogramNoiseFloorDB(_ settings: [String: String]) -> Float {
        guard usesWidgetOverrides(settings),
              let raw = settings["noiseFloor"],
              let v = Float(raw) else { return defaultSpectrogramNoiseFloor }
        return v
    }

    static func chartYMinDB(_ settings: [String: String]) -> Float {
        guard usesWidgetOverrides(settings),
              let raw = settings["chartYMinDB"],
              let v = Float(raw) else { return defaultChartYMinDB }
        return v
    }

    static func chartYMaxDB(_ settings: [String: String]) -> Float {
        guard usesWidgetOverrides(settings),
              let raw = settings["chartYMaxDB"],
              let v = Float(raw) else { return defaultChartYMaxDB }
        return v
    }

    static func usesWidgetOverrides(_ settings: [String: String]) -> Bool {
        guard let rawValue = settings[useWidgetOverridesKey]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
            return false
        }
        return rawValue == "1" || rawValue == "true" || rawValue == "yes" || rawValue == "on"
    }

    static func chartShowGrid(_ settings: [String: String]) -> Bool {
        guard usesWidgetOverrides(settings),
              let raw = settings["chartShowGrid"]?.lowercased() else { return defaultChartShowGrid }
        return raw == "1" || raw == "true" || raw == "yes" || raw == "on"
    }

    static func historySmoothing(_ settings: [String: String]) -> Float {
        guard usesWidgetOverrides(settings),
              let raw = settings["historySmoothing"],
              let v = Float(raw) else { return defaultHistorySmoothing }
        return max(0, min(5, v))
    }

    static func spectrumShowLeq(_ settings: [String: String]) -> Bool {
        guard usesWidgetOverrides(settings),
              let raw = settings["spectrumShowLeq"]?.lowercased() else { return defaultSpectrumShowLeq }
        return raw == "1" || raw == "true" || raw == "yes" || raw == "on"
    }

    static func levelMeterShowPeak(_ settings: [String: String]) -> Bool {
        guard usesWidgetOverrides(settings),
              let raw = settings["levelMeterShowPeak"]?.lowercased() else { return defaultLevelMeterShowPeak }
        return raw == "1" || raw == "true" || raw == "yes" || raw == "on"
    }

    // MARK: Level-meter color zones (user-configurable dB thresholds)
    //
    // Read directly (not gated behind usesWidgetOverrides) — these are display
    // preferences, not signal-processing overrides, so they should always apply.
    static let defaultLevelMeterZoneLow: Float = 70
    static let defaultLevelMeterZoneHigh: Float = 90
    static let levelMeterZoneLowKey = "levelMeterZoneLow"
    static let levelMeterZoneHighKey = "levelMeterZoneHigh"

    static func levelMeterZoneLow(_ settings: [String: String]) -> Float {
        Float(settings[levelMeterZoneLowKey] ?? "") ?? defaultLevelMeterZoneLow
    }
    /// High threshold, kept at least 1 dB above the low threshold.
    static func levelMeterZoneHigh(_ settings: [String: String]) -> Float {
        let high = Float(settings[levelMeterZoneHighKey] ?? "") ?? defaultLevelMeterZoneHigh
        return max(high, levelMeterZoneLow(settings) + 1)
    }

    // MARK: Level-meter statistics (user-selectable readouts)
    //
    // Ordered metric keys shown beneath/beside the meter. Stored as a CSV so an
    // empty string means "show none"; an absent key means "show the default set".
    static let levelMeterStatsKey = "levelMeterStats"
    static let defaultLevelMeterStats = "LAeq,LAFmax,LAFmin"
    /// Every stat the picker offers, in display order.
    static let availableLevelMeterStats = ["LAeq", "LAFmax", "LAFmin", "LCpeak"]

    static func levelMeterStats(_ settings: [String: String]) -> [String] {
        let raw = settings[levelMeterStatsKey] ?? defaultLevelMeterStats
        return raw.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// Short label for a stat metric key (used in the meter and the picker).
    static func levelMeterStatLabel(_ key: String) -> String {
        switch key {
        case "LAeq":   return "Leq"
        case "LAFmax": return "Max"
        case "LAFmin": return "Min"
        case "LCpeak": return "Peak"
        default:       return key
        }
    }
}
