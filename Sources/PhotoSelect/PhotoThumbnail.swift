import CoreImage
import ImageIO
import SwiftUI

struct PhotoThumbnail: View {
    let url: URL
    var width: CGFloat = 48
    var height: CGFloat = 36
    var quarterTurns = 0

    @State private var image: CGImage?
    @State private var failed = false
    @Environment(\.displayScale) private var displayScale

    private struct Request: Equatable {
        let maxPixels: Int
        let quarterTurns: Int
    }

    var body: some View {
        let maxPixels = Int((max(width, height) * displayScale).rounded(.up))
        ZStack {
            RoundedRectangle(cornerRadius: 4).fill(.quaternary)
            if let image {
                Image(decorative: image, scale: 1, orientation: .up)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            } else if failed {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                    .help("Не удалось загрузить миниатюру")
            } else {
                Image(systemName: "photo").foregroundStyle(.secondary)
            }
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
        .task(id: Request(maxPixels: maxPixels, quarterTurns: quarterTurns), priority: .utility) {
            let result = await PhotoThumbnailLoader.shared.load(url, maxPixels: maxPixels, quarterTurns: quarterTurns)
            guard !Task.isCancelled else { return }
            image = result
            failed = result == nil
        }
    }
}

private actor PhotoThumbnailLoader {
    static let shared = PhotoThumbnailLoader()

    func load(_ url: URL, maxPixels: Int, quarterTurns: Int) -> CGImage? {
        guard !Task.isCancelled, let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return decodePhotoThumbnail(from: source, at: CGImageSourceGetPrimaryImageIndex(source), maxPixels: maxPixels,
                                    quarterTurns: quarterTurns)
    }
}

private let previewRotationContext = CIContext(options: [.cacheIntermediates: false])

func decodePhotoThumbnail(from source: CGImageSource, at index: Int, maxPixels: Int, quarterTurns: Int = 0) -> CGImage? {
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        kCGImageSourceShouldCacheImmediately: true,
    ]
    let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
    guard quarterTurns != 0, let image else { return image }
    let orientation: CGImagePropertyOrientation = quarterTurns == 1 ? .right : quarterTurns == 2 ? .down : .left
    let rotated = CIImage(cgImage: image).oriented(orientation)
    return previewRotationContext.createCGImage(rotated, from: rotated.extent)
}
