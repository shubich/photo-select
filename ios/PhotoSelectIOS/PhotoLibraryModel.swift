import Foundation
import Photos

struct PhotoAssetItem: Identifiable, Equatable {
    let id: String
    let filename: String
    let creationDate: Date?
    let pixelWidth: Int
    let pixelHeight: Int
    var keep: Bool
    var rating: Int
    var reviewed: Bool

    init(asset: PHAsset, review: PhotoReview) {
        id = asset.localIdentifier
        filename = asset.value(forKey: "filename") as? String ?? "Фото"
        creationDate = asset.creationDate
        pixelWidth = asset.pixelWidth
        pixelHeight = asset.pixelHeight
        keep = review.keep
        rating = review.rating
        reviewed = review.reviewed
    }
}

enum PhotoFilter: String, CaseIterable, Identifiable {
    case all
    case unreviewed
    case kept
    case rated
    case lowRated

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "Все"
        case .unreviewed: "Не просмотрено"
        case .kept: "Оставить"
        case .rated: "С оценкой"
        case .lowRated: "1-2 звезды"
        }
    }
}

@MainActor
final class PhotoLibraryModel: ObservableObject {
    @Published var authorizationStatus: PHAuthorizationStatus = .notDetermined
    @Published var items: [PhotoAssetItem] = []
    @Published var filter: PhotoFilter = .all
    @Published var selectedID: String?
    @Published var statusMessage: String?
    @Published var isWorking = false

    private let reviewStore = ReviewStore()

    var filteredItems: [PhotoAssetItem] {
        switch filter {
        case .all:
            items
        case .unreviewed:
            items.filter { !$0.reviewed }
        case .kept:
            items.filter(\.keep)
        case .rated:
            items.filter { $0.rating > 0 }
        case .lowRated:
            items.filter { (1...2).contains($0.rating) }
        }
    }

    var reviewedWithoutKeepCandidates: [PhotoAssetItem] {
        items.filter { $0.reviewed && !$0.keep }
    }

    var lowRatedCandidates: [PhotoAssetItem] {
        items.filter { (1...2).contains($0.rating) && !$0.keep }
    }

    func start() {
        authorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if authorizationStatus == .authorized || authorizationStatus == .limited {
            loadAssets()
        }
    }

    func requestAccess() {
        PHPhotoLibrary.requestAuthorization(for: .readWrite) { [weak self] status in
            Task { @MainActor in
                self?.authorizationStatus = status
                if status == .authorized || status == .limited {
                    self?.loadAssets()
                }
            }
        }
    }

    func loadAssets() {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let fetchResult = PHAsset.fetchAssets(with: .image, options: options)

        var loaded: [PhotoAssetItem] = []
        fetchResult.enumerateObjects { [reviewStore] asset, _, _ in
            loaded.append(PhotoAssetItem(asset: asset, review: reviewStore.review(for: asset.localIdentifier)))
        }

        items = loaded
        if selectedID == nil || !loaded.contains(where: { $0.id == selectedID }) {
            selectedID = loaded.first?.id
        }
        statusMessage = loaded.isEmpty ? "В медиатеке не найдено изображений." : nil
    }

    func item(id: String) -> PhotoAssetItem? {
        items.first { $0.id == id }
    }

    func markReviewed(_ id: String) {
        updateReview(id) { $0.reviewed = true }
    }

    func toggleKeep(_ id: String) {
        updateReview(id) {
            $0.keep.toggle()
            $0.reviewed = true
        }
    }

    func setRating(_ rating: Int, for id: String) {
        updateReview(id) {
            $0.rating = max(0, min(5, rating))
            $0.reviewed = true
        }
    }

    func deleteReviewedWithoutKeep() {
        delete(reviewedWithoutKeepCandidates)
    }

    func deleteLowRated() {
        delete(lowRatedCandidates)
    }

    private func updateReview(_ id: String, change: (inout PhotoReview) -> Void) {
        let review = reviewStore.update(id, change)
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].keep = review.keep
        items[index].rating = review.rating
        items[index].reviewed = review.reviewed
    }

    private func delete(_ candidates: [PhotoAssetItem]) {
        let ids = candidates.map(\.id)
        guard !ids.isEmpty else { return }

        let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var assets: [PHAsset] = []
        fetchResult.enumerateObjects { asset, _, _ in
            assets.append(asset)
        }
        guard !assets.isEmpty else { return }

        isWorking = true
        PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets(assets as NSArray)
        } completionHandler: { [weak self] success, error in
            Task { @MainActor in
                guard let self else { return }
                self.isWorking = false
                if success {
                    let deletedIDs = Set(ids)
                    self.reviewStore.remove(ids: deletedIDs)
                    self.items.removeAll { deletedIDs.contains($0.id) }
                    if let selectedID = self.selectedID, deletedIDs.contains(selectedID) {
                        self.selectedID = self.filteredItems.first?.id
                    }
                    self.statusMessage = "Удалено через Фото: \(deletedIDs.count)."
                } else {
                    self.statusMessage = error?.localizedDescription ?? "Удаление отменено или не выполнено."
                }
            }
        }
    }
}
