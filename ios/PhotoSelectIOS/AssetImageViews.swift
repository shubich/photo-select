import Photos
import SwiftUI

@MainActor
private final class AssetImageLoader: ObservableObject {
    enum State {
        case loading, unavailable, ready(UIImage)
    }

    @Published private(set) var state: State = .loading
    private static let manager = PHCachingImageManager()
    private var requestID: PHImageRequestID?
    private var generation = 0

    func load(_ asset: PHAsset, size: CGSize, thumbnail: Bool) {
        cancel()
        state = .loading
        let current = generation
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = !thumbnail
        requestID = Self.manager.requestImage(
            for: asset, targetSize: size, contentMode: thumbnail ? .aspectFill : .aspectFit, options: options
        ) { [weak self] image, info in
            let cancelled = info?[PHImageCancelledKey] as? Bool == true
            let degraded = info?[PHImageResultIsDegradedKey] as? Bool == true
            Task { @MainActor in
                guard let self, self.generation == current, cancelled || !degraded else { return }
                self.requestID = nil
                self.state = cancelled ? .unavailable : image.map(State.ready) ?? .unavailable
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
            let size = CGSize(width: max(1, proxy.size.width * scale), height: max(1, proxy.size.height * scale))
            let request = Request(revision: asset.revision, size: size)
            Group {
                switch loader.state {
                case .loading:
                    ProgressView()
                case .unavailable:
                    if thumbnail {
                        Image(systemName: "photo").accessibilityLabel("Миниатюра недоступна")
                    } else {
                        VStack(spacing: 8) {
                            Text("Не удалось загрузить фото")
                            Button("Повторить") { loader.load(asset, size: size, thumbnail: false) }
                        }
                    }
                case .ready(let image):
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: thumbnail ? .fill : .fit)
                        .onAppear(perform: onDisplay)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .onAppear { loader.load(asset, size: size, thumbnail: thumbnail) }
            .onChange(of: request) { loader.load(asset, size: $0.size, thumbnail: thumbnail) }
            .onDisappear { loader.cancel() }
        }
    }
}
