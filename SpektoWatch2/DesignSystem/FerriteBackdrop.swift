import SwiftUI
import UIKit
import Observation
import CoreImage

// MARK: - Background photo
//
// The user can put their own photo behind the app. It is stored only on
// this device (Application Support), downscaled on import, and drawn
// under a scrim ("Schleier") in the theme's ground colour so text placed
// directly on the background stays readable. Blur is baked into the
// display image once, off the main thread, so it costs nothing per frame
// under a live spectrogram.

@Observable
final class FerriteBackgroundStore: @unchecked Sendable {
    static let shared = FerriteBackgroundStore()

    enum Status: Equatable {
        case idle
        case loading
        case failed(String)
    }

    /// Allowed scrim opacity. Below 0.2 text on the wall is not reliably
    /// readable; above 0.9 the photo is barely visible.
    static let veilRange: ClosedRange<Double> = 0.2...0.9
    static let defaultVeil: Double = 0.55
    /// Under Reduce Transparency the scrim is at least this opaque.
    static let reducedTransparencyVeil: Double = 0.85

    /// The image to draw (blurred when `isBlurred`). `nil` without a photo.
    private(set) var image: UIImage?
    private(set) var hasPhoto: Bool
    private(set) var veil: Double
    private(set) var isBlurred: Bool
    private(set) var status: Status = .idle

    private let defaults: UserDefaults
    private let fileURL: URL
    /// Bumped on every change, so a slow decode never overwrites a newer one.
    private var generation = 0

    init(defaults: UserDefaults = .standard, directory: URL? = nil) {
        self.defaults = defaults
        let base = directory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.fileURL = base
            .appendingPathComponent("Appearance", isDirectory: true)
            .appendingPathComponent("background.jpg")

        let storedVeil = defaults.object(forKey: PersistenceKeys.Design.backgroundVeil) as? Double
        self.veil = Self.clampVeil(storedVeil ?? Self.defaultVeil)
        self.isBlurred = defaults.bool(forKey: PersistenceKeys.Design.backgroundBlur)
        self.hasPhoto = FileManager.default.fileExists(atPath: fileURL.path)

        if hasPhoto {
            Task { @MainActor in await self.reloadDisplayImage() }
        }
    }

    // MARK: Settings

    @MainActor
    func setVeil(_ value: Double) {
        veil = Self.clampVeil(value)
        defaults.set(veil, forKey: PersistenceKeys.Design.backgroundVeil)
    }

    @MainActor
    func setBlurred(_ blurred: Bool) {
        guard blurred != isBlurred else { return }
        isBlurred = blurred
        defaults.set(blurred, forKey: PersistenceKeys.Design.backgroundBlur)
        Task { await reloadDisplayImage() }
    }

    // MARK: Photo

    /// Decodes, downsizes and stores a picked photo, then shows it.
    @MainActor
    func importPhoto(data: Data) async {
        generation += 1
        let token = generation
        status = .loading
        let url = fileURL
        let blurred = isBlurred

        let result = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let source = UIImage(data: data) else { return nil }
            let normalized = FerriteBackgroundStore.normalized(source)
            guard let jpeg = normalized.jpegData(compressionQuality: 0.85) else { return nil }
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                try jpeg.write(to: url, options: .atomic)
            } catch {
                return nil
            }
            return blurred ? FerriteBackgroundStore.blurred(normalized) : normalized
        }.value

        guard token == generation else { return }
        if let result {
            image = result
            hasPhoto = true
            status = .idle
        } else {
            status = .failed("Das Foto konnte nicht geladen werden. Wähle ein anderes Bild.")
        }
    }

    @MainActor
    func reportFailure(_ message: String) {
        status = .failed(message)
    }

    @MainActor
    func removePhoto() {
        generation += 1
        try? FileManager.default.removeItem(at: fileURL)
        image = nil
        hasPhoto = false
        status = .idle
    }

    @MainActor
    private func reloadDisplayImage() async {
        generation += 1
        let token = generation
        let url = fileURL
        let blurred = isBlurred

        let loaded = await Task.detached(priority: .utility) { () -> UIImage? in
            guard let data = try? Data(contentsOf: url), let source = UIImage(data: data) else { return nil }
            return blurred ? FerriteBackgroundStore.blurred(source) : (source.preparingForDisplay() ?? source)
        }.value

        guard token == generation else { return }
        image = loaded
        if loaded == nil {
            hasPhoto = FileManager.default.fileExists(atPath: url.path)
        }
    }

    // MARK: Image work (any thread)

    static func clampVeil(_ value: Double) -> Double {
        min(max(value, veilRange.lowerBound), veilRange.upperBound)
    }

    /// Redraws the photo upright, at most `maxPixel` on its long edge, at
    /// scale 1. Keeps memory and the stored file small (a few hundred KB).
    static func normalized(_ image: UIImage, maxPixel: CGFloat = 2400) -> UIImage {
        let pixelWidth = image.size.width * image.scale
        let pixelHeight = image.size.height * image.scale
        let longEdge = max(pixelWidth, pixelHeight)
        guard longEdge > 0 else { return image }
        let factor = min(1, maxPixel / longEdge)
        let target = CGSize(width: (pixelWidth * factor).rounded(), height: (pixelHeight * factor).rounded())

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    /// A strong Gaussian blur, edges clamped so the border does not fade.
    static func blurred(_ image: UIImage, radius: Double = 24) -> UIImage {
        guard let cgImage = image.cgImage,
              let filter = CIFilter(name: "CIGaussianBlur") else { return image }
        let input = CIImage(cgImage: cgImage)
        filter.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(radius, forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage?.cropped(to: input.extent),
              let result = CIContext(options: nil).createCGImage(output, from: input.extent) else { return image }
        return UIImage(cgImage: result, scale: image.scale, orientation: image.imageOrientation)
    }
}

// MARK: - Backdrop

/// The ground behind every screen: the theme's background colour, the
/// user's photo under a scrim when one is set, and (on the Home Screen) the
/// theme's wall motif when there is no photo.
struct FerriteBackdrop: View {
    var showsMotif: Bool = false

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let store = FerriteBackgroundStore.shared
        ZStack {
            FerriteColor.background
            if let image = store.image {
                Color.clear
                    .overlay {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    }
                    .clipped()
                FerriteColor.background
                    .opacity(reduceTransparency
                             ? max(store.veil, FerriteBackgroundStore.reducedTransparencyVeil)
                             : store.veil)
            } else if showsMotif && showsThemeMotif {
                FerriteThemeMotif()
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    /// Station motifs are decoration and go away under Reduce Transparency.
    /// Paradestraße's tile grid is the wall itself and always stays.
    private var showsThemeMotif: Bool {
        !reduceTransparency || FerriteThemeStore.shared.theme == .paradestrasse
    }
}
