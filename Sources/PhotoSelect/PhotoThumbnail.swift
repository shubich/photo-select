import ImageIO
import SwiftUI

struct PhotoThumbnail: View {
    let url: URL
    var width: CGFloat = 48
    var height: CGFloat = 36

    @State private var image: CGImage?
    @State private var failed = false
    @Environment(\.displayScale) private var displayScale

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
        .task(id: maxPixels, priority: .utility) {
            let result = await PhotoThumbnailLoader.shared.load(url, maxPixels: maxPixels)
            guard !Task.isCancelled else { return }
            image = result
            failed = result == nil
        }
    }
}

private actor PhotoThumbnailLoader {
    static let shared = PhotoThumbnailLoader()

    func load(_ url: URL, maxPixels: Int) -> CGImage? {
        guard !Task.isCancelled, let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return decodePhotoThumbnail(from: source, at: CGImageSourceGetPrimaryImageIndex(source), maxPixels: maxPixels)
    }
}

func decodePhotoThumbnail(from source: CGImageSource, at index: Int, maxPixels: Int) -> CGImage? {
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        kCGImageSourceShouldCacheImmediately: true,
    ]
    return CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
}
