import Foundation

@main
struct ReviewTests {
    static func main() {
        let marked = PhotoReview(reviewed: true, markedForDeletion: true)
        let unmarked = PhotoReview(reviewed: true)

        let first = PhotoRevision(id: "first", modificationDate: nil)
        let second = PhotoRevision(id: "second", modificationDate: nil)
        let edited = PhotoRevision(id: "second", modificationDate: Date(timeIntervalSince1970: 1))
        let plan = CleanupPlan(albumID: "album", revisions: [first, second])
        precondition(plan.matches(reviews: [first: marked, second: marked]))
        precondition(!plan.matches(reviews: [first: marked, second: unmarked]))
        precondition(!plan.matches(reviews: [first: marked]))
        precondition(!plan.matches(reviews: [first: marked, edited: marked]))

        let suite = "PhotoSelectIOS.Tests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { fatalError("Cannot create isolated defaults") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = "PhotoSelectIOS.reviews.v1"
        defaults.set(Data(#"{"photo":{"keep":false,"rating":1,"reviewed":true}}"#.utf8), forKey: key)
        let store = ReviewStore(defaults: defaults)
        precondition(store.isAvailable)
        precondition(store.review(for: "photo") == unmarked)
        precondition(!plan.matches(reviews: [first: marked, second: store.review(for: "photo")]))

        _ = store.update("photo") { $0.markedForDeletion = true }
        let reopened = ReviewStore(defaults: defaults)
        precondition(reopened.review(for: "photo") == marked)
        _ = reopened.update("photo") { $0.markedForDeletion = false }
        let unmarkedStore = ReviewStore(defaults: defaults)
        precondition(unmarkedStore.review(for: "photo") == unmarked)
        unmarkedStore.remove(ids: ["photo"])
        precondition(ReviewStore(defaults: defaults).review(for: "photo") == PhotoReview())

        let damaged = Data("unreadable review data".utf8)
        defaults.set(damaged, forKey: key)
        let damagedStore = ReviewStore(defaults: defaults)
        precondition(!damagedStore.isAvailable)
        _ = damagedStore.update("photo") { $0.markedForDeletion = true }
        damagedStore.remove(ids: ["photo"])
        precondition(defaults.data(forKey: key) == damaged)
        precondition(damagedStore.review(for: "photo") == PhotoReview())
    }
}
