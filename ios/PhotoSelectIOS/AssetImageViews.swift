import Photos
import SwiftUI
import UIKit

@MainActor
final class AssetImageLoader: ObservableObject {
    @Published var image: UIImage?

    private let manager = PHCachingImageManager()
    private var requestID: PHImageRequestID?

    func load(id: String, targetSize: CGSize, mode: PHImageContentMode) {
        if let requestID {
            manager.cancelImageRequest(requestID)
        }

        let result = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil)
        guard let asset = result.firstObject else {
            image = nil
            return
        }

        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true

        requestID = manager.requestImage(for: asset, targetSize: targetSize, contentMode: mode, options: options) { [weak self] image, _ in
            Task { @MainActor in
                self?.image = image
            }
        }
    }
}

struct AssetThumbnailView: View {
    let id: String

    @StateObject private var loader = AssetImageLoader()

    var body: some View {
        GeometryReader { proxy in
            Group {
                if let image = loader.image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    ProgressView()
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .onAppear {
                let scale = UIScreen.main.scale
                loader.load(
                    id: id,
                    targetSize: CGSize(width: proxy.size.width * scale, height: proxy.size.height * scale),
                    mode: .aspectFill
                )
            }
        }
    }
}

struct AssetFullImageView: View {
    let id: String

    @StateObject private var loader = AssetImageLoader()

    var body: some View {
        GeometryReader { proxy in
            Group {
                if let image = loader.image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear {
                let scale = UIScreen.main.scale
                loader.load(
                    id: id,
                    targetSize: CGSize(width: proxy.size.width * scale, height: proxy.size.height * scale),
                    mode: .aspectFit
                )
            }
        }
    }
}
