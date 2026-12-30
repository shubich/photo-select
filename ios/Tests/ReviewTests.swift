import Foundation

@main
struct ReviewTests {
    static func main() {
        let low = PhotoReview(rating: 1, reviewed: true)
        let high = PhotoReview(rating: 5, reviewed: true)
        let kept = PhotoReview(keep: true, rating: 1, reviewed: true)
        let unseen = PhotoReview(rating: 1)
        let unrated = PhotoReview(reviewed: true)
        for rule in CleanupRule.allCases {
            precondition(rule.includes(low))
            precondition(!rule.includes(kept))
            precondition(!rule.includes(unseen))
        }
        precondition(CleanupRule.reviewed.includes(high) && CleanupRule.reviewed.includes(unrated))
        precondition(CleanupRule.lowRated.includes(PhotoReview(rating: 2, reviewed: true)))
        precondition(!CleanupRule.lowRated.includes(PhotoReview(rating: 3, reviewed: true)))
        precondition(!CleanupRule.lowRated.includes(high) && !CleanupRule.lowRated.includes(unrated))

        let first = PhotoRevision(id: "first", modificationDate: nil)
        let second = PhotoRevision(id: "second", modificationDate: nil)
        let edited = PhotoRevision(id: "second", modificationDate: Date(timeIntervalSince1970: 1))
        let extra = PhotoRevision(id: "not-previewed", modificationDate: nil)
        let plan = CleanupPlan(albumID: "album", rule: .lowRated, revisions: [first, second])
        precondition(plan.matches(reviews: [first: low, second: low, extra: low]))
        precondition(!plan.matches(reviews: [first: low, second: kept]))
        precondition(!plan.matches(reviews: [first: low, extra: low]))
        precondition(!plan.matches(reviews: [first: low, edited: low]))

        let suite = "PhotoSelectIOS.Tests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { fatalError("Cannot create isolated defaults") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ReviewStore(defaults: defaults)
        _ = store.update("photo") { $0 = kept }
        let reopened = ReviewStore(defaults: defaults)
        precondition(reopened.review(for: "photo") == kept)
        reopened.remove(ids: ["photo"])
        precondition(ReviewStore(defaults: defaults).review(for: "photo") == PhotoReview())

        let key = "PhotoSelectIOS.reviews.v1"
        let damaged = Data("unreadable review data".utf8)
        defaults.set(damaged, forKey: key)
        let damagedStore = ReviewStore(defaults: defaults)
        precondition(!damagedStore.isAvailable)
        _ = damagedStore.update("photo") { $0 = kept }
        damagedStore.remove(ids: ["photo"])
        precondition(defaults.data(forKey: key) == damaged)
        precondition(damagedStore.review(for: "photo") == PhotoReview())
    }
}
