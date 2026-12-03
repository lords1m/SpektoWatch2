import Foundation

// MARK: - Level formatting
//
// One place that turns sound levels into text, so every widget writes the
// same thing: one decimal with the locale's separator ("62,4" in German,
// "62.4" in English), "–" for a missing value, and the weighting in the
// unit ("dB(A)", never a bare "dB" or "dB Leq"). The quantity goes in the
// label ("LAF", "Leq", "LCpeak"), not in the unit.

/// A measured level quantity (IEC 61672 symbols), built from the app's
/// `FrequencyWeighting` and `TimeWeighting`.
enum LevelQuantity: Equatable, Hashable, Sendable {
    /// Time-weighted level, e.g. LAF, LAS, LCF.
    case timeWeighted(FrequencyWeighting, TimeWeighting)
    /// Equivalent continuous level, e.g. LAeq.
    case equivalent(FrequencyWeighting)
    /// Peak level, e.g. LCpeak.
    case peak(FrequencyWeighting)
    /// Maximum time-weighted level, e.g. LAFmax.
    case maximum(FrequencyWeighting, TimeWeighting)
    /// Minimum time-weighted level, e.g. LAFmin.
    case minimum(FrequencyWeighting, TimeWeighting)

    var frequencyWeighting: FrequencyWeighting {
        switch self {
        case .timeWeighted(let f, _), .equivalent(let f), .peak(let f),
             .maximum(let f, _), .minimum(let f, _):
            return f
        }
    }

    /// Full symbol, also the metric key used in widget settings:
    /// "LAF", "LAS", "LAeq", "LCpeak", "LAFmax", "LAFmin".
    var symbol: String {
        let f = frequencyWeighting.rawValue
        switch self {
        case .timeWeighted(_, let t): return "L\(f)\(t.letter)"
        case .equivalent:             return "L\(f)eq"
        case .peak:                   return "L\(f)peak"
        case .maximum(_, let t):      return "L\(f)\(t.letter)max"
        case .minimum(_, let t):      return "L\(f)\(t.letter)min"
        }
    }

    /// Short label for a secondary readout where the unit already carries
    /// the weighting: "Leq" for equivalent levels, the full symbol
    /// otherwise ("LAF", "LCpeak", "LAFmax").
    var compactSymbol: String {
        switch self {
        case .equivalent: return "Leq"
        default:          return symbol
        }
    }

    /// Unit for this quantity: "dB(A)", "dB(C)" or "dB(Z)".
    var unit: String { LevelFormatter.unit(for: frequencyWeighting) }

    /// Parses a widget-settings metric key ("LAF", "LAeq", "LCpeak",
    /// "LAFmax", "LZS" …). Returns `nil` for keys that are not a plain
    /// level quantity (percentiles like "LAF5", "PHON", "SONE").
    init?(metricKey: String) {
        let chars = Array(metricKey)
        guard chars.count >= 3, chars[0] == "L",
              let f = FrequencyWeighting(rawValue: String(chars[1])) else { return nil }
        let rest = String(chars[2...])
        switch rest {
        case "eq":   self = .equivalent(f)
        case "peak": self = .peak(f)
        default:
            guard let t = TimeWeighting(letter: rest.first) else { return nil }
            switch rest.dropFirst() {
            case "":    self = .timeWeighted(f, t)
            case "max": self = .maximum(f, t)
            case "min": self = .minimum(f, t)
            default:    return nil
            }
        }
    }
}

extension TimeWeighting {
    /// "F" for fast, "S" for slow, as used in level symbols (LAF, LAS).
    var letter: String {
        switch self {
        case .fast: return "F"
        case .slow: return "S"
        }
    }

    init?(letter: Character?) {
        switch letter {
        case "F": self = .fast
        case "S": self = .slow
        default:  return nil
        }
    }
}

enum LevelFormatter {
    /// Shown for a missing value (nil, NaN, ±∞). En dash.
    static let placeholder = "–"

    /// Non-breaking space between value and unit, so "62,4 dB(A)" never
    /// wraps between number and unit.
    static let valueUnitSeparator = "\u{00A0}"

    // MARK: Values

    /// One decimal with the locale's decimal separator, no grouping:
    /// 62.44 → "62,4" (de) / "62.4" (en). `nil`, NaN and ±∞ → "–".
    /// Rounds half away from zero; never prints "-0,0".
    static func value(_ db: Float?, locale: Locale = .autoupdatingCurrent) -> String {
        guard let db, db.isFinite else { return placeholder }
        return format(Double(db), fractionDigits: 1, locale: locale)
    }

    /// `value` followed by the unit: "62,4 dB(A)". A missing value gives
    /// just "–" (no dangling unit).
    static func value(_ db: Float?, unit: String, locale: Locale = .autoupdatingCurrent) -> String {
        let text = value(db, locale: locale)
        guard text != placeholder, !unit.isEmpty else { return text }
        return text + valueUnitSeparator + unit
    }

    /// Whole-number variant for space-starved spots (1×1 tiles, axis
    /// ticks): 62.6 → "63". `nil`/NaN/∞ → "–".
    static func integerValue(_ db: Float?, locale: Locale = .autoupdatingCurrent) -> String {
        guard let db, db.isFinite else { return placeholder }
        return format(Double(db), fractionDigits: 0, locale: locale)
    }

    // MARK: Units & labels

    /// "dB(A)", "dB(C)" or "dB(Z)".
    static func unit(for weighting: FrequencyWeighting) -> String {
        "dB(\(weighting.rawValue))"
    }

    /// Unit for a widget-settings metric key: "dB(A)" for "LAF"/"LAeq"…,
    /// "dB(C)" for "LCpeak", "Phon" / "Sone" for loudness, "dB" otherwise.
    static func unit(forMetricKey key: String) -> String {
        switch key {
        case "PHON": return "Phon"
        case "SONE": return "Sone"
        default:
            let chars = Array(key)
            if chars.count >= 2, chars[0] == "L",
               let weighting = FrequencyWeighting(rawValue: String(chars[1])) {
                return unit(for: weighting)
            }
            return "dB"
        }
    }

    /// Level symbol for a weighting pair: (.a, .fast) → "LAF".
    static func quantityLabel(_ frequency: FrequencyWeighting, _ time: TimeWeighting) -> String {
        LevelQuantity.timeWeighted(frequency, time).symbol
    }

    // MARK: Accessibility

    /// VoiceOver label for a level readout, parts joined by ", ":
    /// `accessibilityLabel(title: "Pegel", value: 62.4, unit: "dB(A)",
    /// extra: [("Spitze", 74)])` → "Pegel, 62,4 Dezibel A, Spitze 74,0".
    /// A missing value reads "kein Wert" / "no value". `unit` is the display
    /// unit ("dB(A)", "Hz" …) and is spoken out (see `spokenUnit`).
    static func accessibilityLabel(
        title: String,
        value: Float?,
        unit: String? = nil,
        extra: [(label: String, value: Float?)] = [],
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        var parts: [String] = []
        if !title.isEmpty { parts.append(title) }
        parts.append(spokenValue(value, unit: unit, locale: locale))
        for item in extra {
            parts.append("\(item.label) \(spokenValue(item.value, unit: nil, locale: locale))")
        }
        return parts.joined(separator: ", ")
    }

    /// Display unit → spoken form: "dB(A)" → "Dezibel A" / "decibels A".
    /// Unknown units are returned unchanged.
    static func spokenUnit(_ unit: String) -> String {
        switch unit {
        case "dB(A)": return String(localized: "level.unit.spoken.dba", comment: "VoiceOver: unit dB(A), spoken.")
        case "dB(C)": return String(localized: "level.unit.spoken.dbc", comment: "VoiceOver: unit dB(C), spoken.")
        case "dB(Z)": return String(localized: "level.unit.spoken.dbz", comment: "VoiceOver: unit dB(Z), spoken.")
        case "dB", "dB SPL", "dBFS":
            return String(localized: "level.unit.spoken.db", comment: "VoiceOver: unit dB, spoken.")
        case "Hz":    return String(localized: "level.unit.spoken.hz", comment: "VoiceOver: unit Hz, spoken.")
        case "kHz":   return String(localized: "level.unit.spoken.khz", comment: "VoiceOver: unit kHz, spoken.")
        default:      return unit
        }
    }

    // MARK: Private

    private static func spokenValue(_ db: Float?, unit: String?, locale: Locale) -> String {
        guard let db, db.isFinite else {
            return String(localized: "level.value.none", comment: "VoiceOver: a level readout has no value yet.")
        }
        let text = value(db, locale: locale)
        guard let unit, !unit.isEmpty else { return text }
        return "\(text) \(spokenUnit(unit))"
    }

    private static func format(_ value: Double, fractionDigits: Int, locale: Locale) -> String {
        let scale = pow(10, Double(fractionDigits))
        var rounded = (value * scale).rounded(.toNearestOrAwayFromZero) / scale
        if rounded == 0 { rounded = 0 } // drops the sign of -0.0
        return rounded.formatted(
            .number
                .precision(.fractionLength(fractionDigits))
                .grouping(.never)
                .locale(locale)
        )
    }
}
