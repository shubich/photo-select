import Foundation
import OSLog

struct PhotoReview: Codable, Equatable {
    var reviewed: Bool
    var markedForDeletion: Bool

    init(reviewed: Bool = false, markedForDeletion: Bool = false) {
        self.reviewed = reviewed
        self.markedForDeletion = markedForDeletion
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        reviewed = try values.decode(Bool.self, forKey: .reviewed)
        markedForDeletion = try values.decodeIfPresent(Bool.self, forKey: .markedForDeletion) ?? false
    }
}

struct PhotoRevision: Hashable {
    let id: String
    let modificationDate: Date?
}

struct CleanupPlan {
    let albumID: String?
    let revisions: [PhotoRevision]

    func matches(reviews: [PhotoRevision: PhotoReview]) -> Bool {
        !revisions.isEmpty && revisions.allSatisfy { reviews[$0]?.markedForDeletion == true }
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
