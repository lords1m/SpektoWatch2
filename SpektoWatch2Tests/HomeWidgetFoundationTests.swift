import AVFoundation
import SwiftUI
import XCTest
@testable import SpektoWatch2

/// Shared Home-widget foundation: level formatting, layout classes,
/// live-state derivation and the typography size mapping.
final class LevelFormatterTests: XCTestCase {

    private let de = Locale(identifier: "de_DE")
    private let en = Locale(identifier: "en_US")

    // MARK: Values

    func testMissingValuesUseDash() {
        XCTAssertEqual(LevelFormatter.value(nil, locale: de), "–")
        XCTAssertEqual(LevelFormatter.value(Float.nan, locale: de), "–")
        XCTAssertEqual(LevelFormatter.value(-Float.infinity, locale: de), "–")
        XCTAssertEqual(LevelFormatter.value(Float.infinity, locale: en), "–")
        XCTAssertEqual(LevelFormatter.integerValue(nil, locale: en), "–")
    }

    func testOneDecimalWithLocaleSeparator() {
        XCTAssertEqual(LevelFormatter.value(62.4, locale: de), "62,4")
        XCTAssertEqual(LevelFormatter.value(62.4, locale: en), "62.4")
        XCTAssertEqual(LevelFormatter.value(62, locale: de), "62,0")
        XCTAssertEqual(LevelFormatter.value(62, locale: en), "62.0")
    }

    func testRounding() {
        XCTAssertEqual(LevelFormatter.value(62.44, locale: en), "62.4")
        XCTAssertEqual(LevelFormatter.value(62.46, locale: en), "62.5")
        XCTAssertEqual(LevelFormatter.value(99.96, locale: en), "100.0")
        XCTAssertEqual(LevelFormatter.value(-12.36, locale: en), "-12.4")
        XCTAssertEqual(LevelFormatter.integerValue(62.6, locale: en), "63")
        XCTAssertEqual(LevelFormatter.integerValue(62.4, locale: en), "62")
    }

    func testNoNegativeZeroAndNoGrouping() {
        XCTAssertEqual(LevelFormatter.value(-0.04, locale: en), "0.0")
        XCTAssertEqual(LevelFormatter.value(-0.0, locale: de), "0,0")
        XCTAssertEqual(LevelFormatter.value(1234.5, locale: en), "1234.5")
        XCTAssertEqual(LevelFormatter.value(1234.5, locale: de), "1234,5")
    }

    func testValueWithUnit() {
        XCTAssertEqual(LevelFormatter.value(62.4, unit: "dB(A)", locale: de), "62,4\u{00A0}dB(A)")
        XCTAssertEqual(LevelFormatter.value(nil, unit: "dB(A)", locale: de), "–")
        XCTAssertEqual(LevelFormatter.value(62.4, unit: "", locale: de), "62,4")
    }

    // MARK: Units & quantities

    func testUnitStrings() {
        XCTAssertEqual(LevelFormatter.unit(for: .a), "dB(A)")
        XCTAssertEqual(LevelFormatter.unit(for: .c), "dB(C)")
        XCTAssertEqual(LevelFormatter.unit(for: .z), "dB(Z)")
    }

    func testUnitForMetricKey() {
        XCTAssertEqual(LevelFormatter.unit(forMetricKey: "LAF"), "dB(A)")
        XCTAssertEqual(LevelFormatter.unit(forMetricKey: "LAeq"), "dB(A)")
        XCTAssertEqual(LevelFormatter.unit(forMetricKey: "LCpeak"), "dB(C)")
        XCTAssertEqual(LevelFormatter.unit(forMetricKey: "LZS"), "dB(Z)")
        XCTAssertEqual(LevelFormatter.unit(forMetricKey: "PHON"), "Phon")
        XCTAssertEqual(LevelFormatter.unit(forMetricKey: "SONE"), "Sone")
        XCTAssertEqual(LevelFormatter.unit(forMetricKey: "XYZ"), "dB")
    }

    func testQuantitySymbols() {
        XCTAssertEqual(LevelFormatter.quantityLabel(.a, .fast), "LAF")
        XCTAssertEqual(LevelFormatter.quantityLabel(.a, .slow), "LAS")
        XCTAssertEqual(LevelQuantity.equivalent(.a).symbol, "LAeq")
        XCTAssertEqual(LevelQuantity.equivalent(.a).compactSymbol, "Leq")
        XCTAssertEqual(LevelQuantity.peak(.c).symbol, "LCpeak")
        XCTAssertEqual(LevelQuantity.maximum(.a, .fast).symbol, "LAFmax")
        XCTAssertEqual(LevelQuantity.minimum(.a, .fast).symbol, "LAFmin")
        XCTAssertEqual(LevelQuantity.peak(.c).unit, "dB(C)")
    }

    func testQuantityParsesMetricKeys() {
        for key in ["LAF", "LAS", "LCF", "LZS", "LAeq", "LCeq", "LCpeak", "LAFmax", "LAFmin", "LASmax"] {
            XCTAssertEqual(LevelQuantity(metricKey: key)?.symbol, key, key)
        }
        for key in ["LAF5", "LAF95", "LAFT5", "LAFTeq", "PHON", "SONE", "", "L", "LX"] {
            XCTAssertNil(LevelQuantity(metricKey: key), key)
        }
    }

    // MARK: Accessibility

    func testAccessibilityLabelComposition() {
        let label = LevelFormatter.accessibilityLabel(
            title: "Pegel",
            value: 62.4,
            unit: "dB(A)",
            extra: [(label: "Spitze", value: 74)],
            locale: de
        )
        XCTAssertEqual(label, "Pegel, 62,4 \(LevelFormatter.spokenUnit("dB(A)")), Spitze 74,0")
    }

    func testAccessibilityLabelWithoutValue() {
        let label = LevelFormatter.accessibilityLabel(title: "Pegel", value: nil, unit: "dB(A)", locale: de)
        XCTAssertTrue(label.hasPrefix("Pegel, "))
        XCTAssertFalse(label.contains("–"), "VoiceOver must not read the dash placeholder")
    }

    func testSpokenUnitKeepsUnknownUnits() {
        XCTAssertEqual(LevelFormatter.spokenUnit("Sone"), "Sone")
        XCTAssertNotEqual(LevelFormatter.spokenUnit("dB(A)"), "dB(A)")
    }
}

final class HomeWidgetLayoutClassTests: XCTestCase {

    func testEverySpanMapsToTheDocumentedClass() {
        let expected: [(HomeSpan, HomeWidgetLayoutClass)] = [
            (HomeSpan(columns: 1, rows: 1), .icon),
            (HomeSpan(columns: 2, rows: 1), .strip),
            (HomeSpan(columns: 4, rows: 1), .strip),
            (HomeSpan(columns: 1, rows: 2), .column),
            (HomeSpan(columns: 1, rows: 7), .column),
            (HomeSpan(columns: 2, rows: 2), .compact),
            (HomeSpan(columns: 3, rows: 3), .compact),
            (HomeSpan(columns: 4, rows: 2), .wide),
            (HomeSpan(columns: 4, rows: 3), .wide),
            (HomeSpan(columns: 2, rows: 4), .tall),
            (HomeSpan(columns: 3, rows: 7), .tall),
            (HomeSpan(columns: 4, rows: 4), .large),
            (HomeSpan(columns: 4, rows: HomeGridMetrics.maxRows), .large),
        ]
        for (span, layoutClass) in expected {
            XCTAssertEqual(span.layoutClass, layoutClass, span.label)
        }
    }

    func testHelpers() {
        XCTAssertTrue(HomeWidgetLayoutClass.wide.isWide)
        XCTAssertTrue(HomeWidgetLayoutClass.large.isWide)
        XCTAssertFalse(HomeWidgetLayoutClass.tall.isWide)
        XCTAssertTrue(HomeWidgetLayoutClass.tall.isTall)
        XCTAssertFalse(HomeWidgetLayoutClass.icon.showsTitle)
        XCTAssertFalse(HomeWidgetLayoutClass.strip.showsSecondaryReadouts)
        XCTAssertTrue(HomeWidgetLayoutClass.compact.showsSecondaryReadouts)
        XCTAssertTrue(HomeSpan(columns: 4, rows: 2).isWide)
        XCTAssertFalse(HomeSpan(columns: 4, rows: 2).isTall)
    }

    func testEnvironmentDefaultsToNilOffTheHomeScreen() {
        let values = EnvironmentValues()
        XCTAssertNil(values.homeSpan)
        XCTAssertNil(values.homeWidgetLayoutClass)

        var home = EnvironmentValues()
        home.homeSpan = HomeSpan(columns: 4, rows: 2)
        XCTAssertEqual(home.homeWidgetLayoutClass, .wide)
    }
}

final class HomeWidgetLiveStateTests: XCTestCase {

    func testRunningEngineIsLive() {
        XCTAssertEqual(HomeWidgetLiveState(engineStatus: .running, recordPermission: .granted), .live)
        XCTAssertEqual(HomeWidgetLiveState(engineStatus: .starting, recordPermission: .undetermined), .live)
        // Watch source / test capture can run without the iPhone microphone.
        XCTAssertEqual(HomeWidgetLiveState(engineStatus: .running, recordPermission: .denied), .live)
    }

    func testStoppedEngineIsPaused() {
        XCTAssertEqual(HomeWidgetLiveState(engineStatus: .idle, recordPermission: .granted), .paused)
        XCTAssertEqual(HomeWidgetLiveState(engineStatus: .idle, recordPermission: .undetermined), .paused)
        XCTAssertEqual(HomeWidgetLiveState(engineStatus: .error("x"), recordPermission: .granted), .paused)
    }

    func testDeniedPermissionWins() {
        XCTAssertEqual(HomeWidgetLiveState(engineStatus: .idle, recordPermission: .denied), .microphoneDenied)
        XCTAssertEqual(
            HomeWidgetLiveState(engineStatus: .error("Microphone permission denied"), recordPermission: .denied),
            .microphoneDenied
        )
    }
}

@MainActor
final class HomeWidgetTypographyTests: XCTestCase {

    func testSmallSizesMapToTextStylesAtLeastCaption2() {
        XCTAssertEqual(HomeWidgetTypography.textStyle(forPointSize: 8), .caption2)
        XCTAssertEqual(HomeWidgetTypography.textStyle(forPointSize: 10), .caption2)
        XCTAssertEqual(HomeWidgetTypography.textStyle(forPointSize: 11), .caption2)
        XCTAssertEqual(HomeWidgetTypography.textStyle(forPointSize: 12), .caption)
        XCTAssertEqual(HomeWidgetTypography.textStyle(forPointSize: 14), .footnote)
        XCTAssertEqual(HomeWidgetTypography.textStyle(forPointSize: 15), .subheadline)
        XCTAssertEqual(HomeWidgetTypography.textStyle(forPointSize: 17), .body)
        XCTAssertEqual(HomeWidgetTypography.textStyle(forPointSize: 34), .largeTitle)
        XCTAssertEqual(HomeWidgetTypography.textStyle(forPointSize: 80), .largeTitle)
    }

    func testHeroScalingNeverDropsBelowFloor() {
        let small = HomeWidgetTypography.scaledPointSize(12, dynamicTypeSize: .xSmall)
        XCTAssertGreaterThanOrEqual(small, HomeWidgetTypography.minimumPointSize)
        let base = HomeWidgetTypography.scaledPointSize(44, dynamicTypeSize: .large)
        XCTAssertEqual(base, 44, accuracy: 0.5)
        let larger = HomeWidgetTypography.scaledPointSize(44, dynamicTypeSize: .accessibility1)
        XCTAssertGreaterThan(larger, base)
    }
}
