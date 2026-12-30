import Foundation

struct PhotoReview: Codable, Equatable {
    var keep: Bool = false
    var rating: Int = 0
    var reviewed: Bool = false
}

final class ReviewStore {
    private let key = "PhotoSelectIOS.reviews.v1"
    private var reviews: [String: PhotoReview]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode([String: PhotoReview].self, from: data) {
            reviews = decoded
        } else {
            reviews = [:]
        }
    }

    private let defaults: UserDefaults

    func review(for id: String) -> PhotoReview {
        reviews[id, default: PhotoReview()]
    }

    func update(_ id: String, _ change: (inout PhotoReview) -> Void) -> PhotoReview {
        var review = reviews[id, default: PhotoReview()]
        change(&review)
        reviews[id] = review
        save()
        return review
    }

    func remove(ids: Set<String>) {
        for id in ids {
            reviews.removeValue(forKey: id)
        }
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(reviews) else { return }
        defaults.set(data, forKey: key)
    }
}
