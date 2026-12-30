import Combine
import Photos

struct PhotoAssetItem: Identifiable {
    let asset: PHAsset
    var review: PhotoReview

    var id: String { asset.localIdentifier }
    var revision: PhotoRevision { asset.revision }
}

extension PHAsset {
    var revision: PhotoRevision {
        PhotoRevision(id: localIdentifier, modificationDate: modificationDate)
    }
}

enum PhotoFilter: String, CaseIterable, Identifiable {
    case all, unreviewed, kept, rated, lowRated

    var id: Self { self }

    var title: String {
        switch self {
        case .all: "Все"
        case .unreviewed: "Не просмотрено"
        case .kept: "Оставить"
        case .rated: "С оценкой"
        case .lowRated: "1–2 звезды"
        }
    }

    func includes(_ review: PhotoReview) -> Bool {
        switch self {
        case .all: true
        case .unreviewed: !review.reviewed
        case .kept: review.keep
        case .rated: review.rating > 0
        case .lowRated: (1...2).contains(review.rating)
        }
    }
}

@MainActor
final class PhotoLibraryModel: NSObject, ObservableObject, PHPhotoLibraryChangeObserver {
    @Published private(set) var authorizationStatus: PHAuthorizationStatus = .notDetermined
    @Published private(set) var items: [PhotoAssetItem] = []
    @Published private(set) var albums: [PHAssetCollection] = []
    @Published private(set) var albumID: String?
    @Published var filter: PhotoFilter = .all
    @Published var statusMessage: String?
    @Published private(set) var isWorking = false

    private let reviewStore = ReviewStore()
    private var indices: [String: Int] = [:]
    private var isObserving = false

    var hasAccess: Bool { authorizationStatus == .authorized || authorizationStatus == .limited }
    var reviewsAvailable: Bool { reviewStore.isAvailable }
    var filteredItems: [PhotoAssetItem] { items.filter { filter.includes($0.review) } }
    var keptItems: [PhotoAssetItem] { items.filter(\.review.keep) }
    var albumTitle: String {
        if authorizationStatus == .limited { return "Доступные фото" }
        guard let album = albums.first(where: { $0.localIdentifier == albumID }) else { return "Вся медиатека" }
        return album.localizedTitle ?? "Без названия"
    }

    func refresh() {
        authorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if hasAccess && !isObserving {
            PHPhotoLibrary.shared().register(self)
            isObserving = true
        }
        loadAlbums()
        loadAssets()
    }

    func requestAccess() async {
        _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        refresh()
    }

    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor [weak self] in self?.refresh() }
    }

    func selectAlbum(_ id: String?) {
        guard albumID != id else { return }
        albumID = id
        loadAssets()
    }

    private func loadAlbums() {
        var loaded: [PHAssetCollection] = []
        if authorizationStatus == .authorized {
            let result = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
            result.enumerateObjects { album, _, _ in loaded.append(album) }
        }
        albums = loaded.sorted {
            ($0.localizedTitle ?? "").localizedStandardCompare($1.localizedTitle ?? "") == .orderedAscending
        }
        if !albums.contains(where: { $0.localIdentifier == albumID }) { albumID = nil }
    }

    private func fetchAssets(in album: PHAssetCollection?) -> PHFetchResult<PHAsset> {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        if let album {
            options.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
            return PHAsset.fetchAssets(in: album, options: options)
        }
        return PHAsset.fetchAssets(with: .image, options: options)
    }

    private func loadAssets() {
        var loaded: [PhotoAssetItem] = []
        if hasAccess {
            let album = albums.first { $0.localIdentifier == albumID }
            fetchAssets(in: album).enumerateObjects { [reviewStore] asset, _, _ in
                loaded.append(PhotoAssetItem(asset: asset, review: reviewStore.review(for: asset.localIdentifier)))
            }
        }
        indices = Dictionary(uniqueKeysWithValues: loaded.enumerated().map { ($1.id, $0) })
        items = loaded
    }

    func item(id: String) -> PhotoAssetItem? {
        indices[id].map { items[$0] }
    }

    func updateReview(_ id: String, _ change: (inout PhotoReview) -> Void) {
        guard reviewsAvailable, let index = indices[id], !isWorking else { return }
        let review = reviewStore.update(id, change)
        if items[index].review != review { items[index].review = review }
    }

    func cleanupCandidates(for rule: CleanupRule) -> [PhotoAssetItem] {
        items.filter { rule.includes($0.review) && $0.asset.canPerform(.delete) }
    }

    func delete(_ plan: CleanupPlan) async {
        guard reviewsAvailable, !isWorking else { return }
        refresh()
        guard hasAccess, albumID == plan.albumID else {
            statusMessage = "Доступ или альбом изменились. Откройте список очистки заново."
            return
        }
        let candidates = plan.revisions.compactMap { item(id: $0.id) }.filter { $0.asset.canPerform(.delete) }
        let reviews = Dictionary(candidates.map { ($0.revision, $0.review) }, uniquingKeysWith: { first, _ in first })
        guard plan.matches(reviews: reviews) else {
            statusMessage = "Список изменился. Проверьте кандидатов на удаление заново."
            return
        }
        let assets = candidates.map(\.asset)

        isWorking = true
        defer { isWorking = false }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(assets as NSArray)
            }
            reviewStore.remove(ids: Set(assets.map(\.localIdentifier)))
            refresh()
            statusMessage = "Удалено: \(assets.count). Восстановить снимки можно в «Фото» → «Недавно удалённые»."
        } catch {
            statusMessage = "Снимки не удалены: \(error.localizedDescription)"
        }
    }

    func exportKept(toAlbumNamed name: String) async {
        guard !isWorking else { return }
        let originalAlbumID = albumID
        refresh()
        guard authorizationStatus == .authorized, albumID == originalAlbumID else {
            statusMessage = "Для создания альбома нужен полный доступ к Фото и доступ к исходному альбому."
            return
        }
        let assets = keptItems.map(\.asset)
        guard !assets.isEmpty else {
            statusMessage = "Нет снимков с отметкой «Оставить»."
            return
        }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            statusMessage = "Введите название нового альбома."
            return
        }

        isWorking = true
        defer { isWorking = false }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
                    .addAssets(assets as NSArray)
            }
            refresh()
            statusMessage = "Альбом «\(title)» создан: \(assets.count) фото."
        } catch {
            statusMessage = "Не удалось создать альбом: \(error.localizedDescription)"
        }
    }
}
