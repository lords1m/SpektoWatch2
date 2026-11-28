import XCTest
import UIKit
@testable import SpektoWatch2

/// Station themes (`FerriteThemeStore`) and the background photo
/// (`FerriteBackgroundStore`): persistence, fallback and image handling.
final class FerriteThemeTests: XCTestCase {

    private func makeDefaults(_ name: String = #function) -> UserDefaults {
        let suite = "FerriteThemeTests.\(name)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("FerriteThemeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func makeImage(width: CGFloat, height: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    // MARK: - Themes

    func testThemeIdsMatchDesignTokenFile() {
        // Ids are the keys of design/themes/station-themes.tokens.json (plus the default).
        XCTAssertEqual(
            FerriteTheme.allCases.map(\.rawValue),
            ["paradestrasse", "museumsinsel", "maerkisches-museum",
             "paulsternstrasse", "heidelberger-platz", "schlesisches-tor"]
        )
    }

    func testEveryThemeHasNameLineAndKennfarbeName() {
        for theme in FerriteTheme.allCases {
            XCTAssertFalse(theme.name.isEmpty, "\(theme)")
            XCTAssertFalse(theme.summary.isEmpty, "\(theme)")
            XCTAssertFalse(theme.kennfarbeName.isEmpty, "\(theme)")
            XCTAssertNotNil(theme.line.number, "\(theme) must sit on a U-Bahn line")
        }
        XCTAssertEqual(Set(FerriteTheme.allCases.map(\.line)).count, FerriteTheme.allCases.count,
                       "Each station is on a different line")
    }

    func testThemeStoreDefaultsToParadestrasse() {
        let store = FerriteThemeStore(defaults: makeDefaults())
        XCTAssertEqual(store.theme, .paradestrasse)
    }

    func testThemeStorePersistsSelection() {
        let defaults = makeDefaults()
        let store = FerriteThemeStore(defaults: defaults)
        store.select(.heidelbergerPlatz)

        XCTAssertEqual(store.theme, .heidelbergerPlatz)
        XCTAssertEqual(defaults.string(forKey: PersistenceKeys.Design.station), "heidelberger-platz")
        XCTAssertEqual(FerriteThemeStore(defaults: defaults).theme, .heidelbergerPlatz)
    }

    func testThemeStoreFallsBackOnUnknownValue() {
        let defaults = makeDefaults()
        defaults.set("alexanderplatz", forKey: PersistenceKeys.Design.station)
        XCTAssertEqual(FerriteThemeStore(defaults: defaults).theme, .paradestrasse)
    }

    // MARK: - Background photo

    func testVeilIsClampedToReadableRange() {
        XCTAssertEqual(FerriteBackgroundStore.clampVeil(0), FerriteBackgroundStore.veilRange.lowerBound)
        XCTAssertEqual(FerriteBackgroundStore.clampVeil(1), FerriteBackgroundStore.veilRange.upperBound)
        XCTAssertEqual(FerriteBackgroundStore.clampVeil(0.5), 0.5)
    }

    func testStoredVeilOutsideRangeIsClampedOnLoad() throws {
        let defaults = makeDefaults()
        defaults.set(0.01, forKey: PersistenceKeys.Design.backgroundVeil)
        let store = FerriteBackgroundStore(defaults: defaults, directory: try makeTemporaryDirectory())
        XCTAssertEqual(store.veil, FerriteBackgroundStore.veilRange.lowerBound)
        XCTAssertFalse(store.hasPhoto)
    }

    func testNormalizedDownscalesLongEdgeAndKeepsAspect() {
        let image = FerriteBackgroundStore.normalized(makeImage(width: 4000, height: 2000), maxPixel: 2400)
        XCTAssertEqual(image.size.width * image.scale, 2400, accuracy: 1)
        XCTAssertEqual(image.size.height * image.scale, 1200, accuracy: 1)
    }

    func testNormalizedNeverUpscales() {
        let image = FerriteBackgroundStore.normalized(makeImage(width: 800, height: 600), maxPixel: 2400)
        XCTAssertEqual(image.size.width * image.scale, 800, accuracy: 1)
        XCTAssertEqual(image.size.height * image.scale, 600, accuracy: 1)
    }

    func testBlurKeepsPixelSize() {
        let source = makeImage(width: 300, height: 200)
        let blurred = FerriteBackgroundStore.blurred(source, radius: 8)
        XCTAssertEqual(blurred.size.width * blurred.scale, 300, accuracy: 1)
        XCTAssertEqual(blurred.size.height * blurred.scale, 200, accuracy: 1)
    }

    @MainActor
    func testImportStoresPhotoAndRemoveDeletesIt() async throws {
        let directory = try makeTemporaryDirectory()
        let store = FerriteBackgroundStore(defaults: makeDefaults(), directory: directory)
        let data = try XCTUnwrap(makeImage(width: 640, height: 480).pngData())

        await store.importPhoto(data: data)

        XCTAssertTrue(store.hasPhoto)
        XCTAssertNotNil(store.image)
        XCTAssertEqual(store.status, .idle)
        let file = directory.appendingPathComponent("Appearance/background.jpg")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))

        // A fresh store finds the saved photo.
        XCTAssertTrue(FerriteBackgroundStore(defaults: makeDefaults(), directory: directory).hasPhoto)

        store.removePhoto()
        XCTAssertFalse(store.hasPhoto)
        XCTAssertNil(store.image)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    @MainActor
    func testImportRejectsDataThatIsNotAnImage() async throws {
        let store = FerriteBackgroundStore(defaults: makeDefaults(), directory: try makeTemporaryDirectory())
        await store.importPhoto(data: Data("not an image".utf8))

        XCTAssertFalse(store.hasPhoto)
        XCTAssertNil(store.image)
        guard case .failed = store.status else {
            return XCTFail("Expected a failure status, got \(store.status)")
        }
    }
}
