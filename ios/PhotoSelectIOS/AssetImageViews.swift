import Photos
import SwiftUI

@MainActor
private final class AssetImageLoader: ObservableObject {
    enum State {
        case loading(UIImage?), unavailable(UIImage?), ready(UIImage)

        var image: UIImage? {
            switch self {
            case .loading(let image), .unavailable(let image): image
            case .ready(let image): image
            }
        }
    }

    private final class Thumbnail {
        let revision: PhotoRevision
        let image: UIImage

        init(revision: PhotoRevision, image: UIImage) {
            self.revision = revision
            self.image = image
        }
    }

    @Published private(set) var state: State = .loading(nil)
    private static let manager = PHCachingImageManager()
    private static let thumbnails: NSCache<NSString, Thumbnail> = {
        let cache = NSCache<NSString, Thumbnail>()
        cache.totalCostLimit = 24 * 1024 * 1024
        return cache
    }()
    private var revision: PhotoRevision?
    private var requestID: PHImageRequestID?
    private var generation = 0

    var readyRevision: PhotoRevision? {
        if case .ready = state { return revision }
        return nil
    }

    func displayState(for revision: PhotoRevision) -> State {
        if self.revision == revision { return state }
        return .loading(Self.cachedThumbnail(for: revision))
    }

    private static func cachedThumbnail(for revision: PhotoRevision) -> UIImage? {
        let thumbnail = thumbnails.object(forKey: revision.id as NSString)
        return thumbnail?.revision == revision ? thumbnail?.image : nil
    }

    func load(_ asset: PHAsset, size: CGSize, thumbnail: Bool) {
        cancel()
        let revision = asset.revision
        let placeholder = displayState(for: revision).image
        self.revision = revision
        state = .loading(placeholder)
        let current = generation
        let options = PHImageRequestOptions()
        options.deliveryMode = thumbnail ? .fastFormat : .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = !thumbnail
        requestID = Self.manager.requestImage(
            for: asset, targetSize: size, contentMode: .aspectFit, options: options
        ) { [weak self] image, info in
            let cancelled = info?[PHImageCancelledKey] as? Bool == true
            let degraded = info?[PHImageResultIsDegradedKey] as? Bool == true
            let failed = info?[PHImageErrorKey] != nil
            Task { @MainActor in
                guard let self, self.generation == current, self.requestID != nil else { return }
                if degraded && !thumbnail && !cancelled && !failed {
                    if self.state.image == nil, let image { self.state = .loading(image) }
                    return
                }
                self.requestID = nil
                guard !cancelled, !failed, let image else {
                    self.state = .unavailable(self.state.image)
                    return
                }
                if thumbnail, let bitmap = image.cgImage {
                    let cached = Self.cachedThumbnail(for: revision)?.cgImage
                    let cachedPixels = cached.map { $0.width * $0.height } ?? 0
                    if bitmap.width * bitmap.height >= cachedPixels {
                        let cost = bitmap.bytesPerRow * bitmap.height
                        Self.thumbnails.setObject(Thumbnail(revision: revision, image: image),
                                                  forKey: revision.id as NSString, cost: cost)
                    }
                }
                self.state = .ready(image)
            }
        }
    }

    func cancel() {
        generation += 1
        if let requestID { Self.manager.cancelImageRequest(requestID) }
        requestID = nil
    }
}

struct AssetImageView: View {
    let asset: PHAsset
    var thumbnail = false
    var onDisplay: () -> Void = {}

    @Environment(\.displayScale) private var scale
    @StateObject private var loader = AssetImageLoader()

    private struct Request: Equatable {
        let revision: PhotoRevision
        let size: CGSize
    }

    var body: some View {
        GeometryReader { proxy in
            // Fit the whole photo for reuse in the viewer, with headroom for cropping it in the grid.
            let density = scale * (thumbnail ? 1.33 : 1)
            let size = CGSize(width: max(1, (proxy.size.width * density).rounded(.up)),
                              height: max(1, (proxy.size.height * density).rounded(.up)))
            let request = Request(revision: asset.revision, size: size)
            let state = loader.displayState(for: request.revision)
            ZStack {
                if let image = state.image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: thumbnail ? .fill : .fit)
                        .allowsHitTesting(false)
                }
                switch state {
                case .loading(nil) where !thumbnail:
                    ProgressView()
                case .unavailable(nil) where thumbnail:
                    Image(systemName: "photo").accessibilityLabel("Миниатюра недоступна")
                case .unavailable where !thumbnail:
                    VStack(spacing: 8) {
                        Text("Не удалось загрузить фото")
                        Button("Повторить") { loader.load(asset, size: size, thumbnail: false) }
                    }
                    .padding(8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                default:
                    EmptyView()
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .onAppear { loader.load(asset, size: size, thumbnail: thumbnail) }
            .onChange(of: request) { loader.load(asset, size: $0.size, thumbnail: thumbnail) }
            .onChange(of: loader.readyRevision) { revision in
                if revision == request.revision { onDisplay() }
            }
            .onDisappear { loader.cancel() }
        }
    }
}
