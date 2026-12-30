import Foundation
import OSLog

struct PhotoReview: Codable, Equatable {
    var keep: Bool = false
    var rating: Int = 0
    var reviewed: Bool = false
}

enum CleanupRule: String, CaseIterable, Identifiable {
    case reviewed, lowRated

    var id: Self { self }

    var title: String {
        switch self {
        case .reviewed: "Просмотренные без «Оставить»"
        case .lowRated: "Оценка 1–2 без «Оставить»"
        }
    }

    func includes(_ review: PhotoReview) -> Bool {
        guard review.reviewed, !review.keep else { return false }
        return self == .reviewed || (1...2).contains(review.rating)
    }
}

struct PhotoRevision: Hashable {
    let id: String
    let modificationDate: Date?
}

struct CleanupPlan {
    let albumID: String?
    let rule: CleanupRule
    let revisions: [PhotoRevision]

    func matches(reviews: [PhotoRevision: PhotoReview]) -> Bool {
        !revisions.isEmpty && revisions.allSatisfy { reviews[$0].map(rule.includes) == true }
    }
}

final class ReviewStore {
    private let logger = Logger(subsystem: "com.photoselect.ios", category: "ReviewStore")
    private let key = "PhotoSelectIOS.reviews.v1"
    private var reviews: [String: PhotoReview] = [:]
    private let defaults: UserDefaults
    private(set) var isAvailable = true

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let stored = defaults.object(forKey: key) {
            guard let data = stored as? Data else {
                isAvailable = false
                logger.error("Photo reviews have an unexpected storage type")
                return
            }
            do {
                reviews = try JSONDecoder().decode([String: PhotoReview].self, from: data)
            } catch {
                isAvailable = false
                logger.error("Cannot read photo reviews: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func review(for id: String) -> PhotoReview {
        reviews[id, default: PhotoReview()]
    }

    func update(_ id: String, _ change: (inout PhotoReview) -> Void) -> PhotoReview {
        let previous = review(for: id)
        guard isAvailable else { return previous }
        var review = previous
        change(&review)
        guard review != previous else { return previous }
        reviews[id] = review
        save()
        return review
    }

    func remove(ids: Set<String>) {
        guard isAvailable else { return }
        for id in ids {
            reviews.removeValue(forKey: id)
        }
        save()
    }

    private func save() {
        do {
            defaults.set(try JSONEncoder().encode(reviews), forKey: key)
        } catch {
            logger.error("Cannot save photo reviews: \(error.localizedDescription, privacy: .public)")
        }
    }
}
