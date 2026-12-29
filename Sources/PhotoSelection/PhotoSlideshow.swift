import Foundation

public struct PhotoSlideshow {
    public enum Interval: Int, CaseIterable, Identifiable {
        case two = 2, three = 3, five = 5, ten = 10
        public var id: Self { self }
    }

    private let photos: [Photo]
    public let interval: Interval
    public private(set) var index: Int
    public private(set) var isPlaying: Bool
    public private(set) var isCurrentReady = false

    public init?(photos: [Photo], startingAt start: URL?, interval: Interval) {
        guard !photos.isEmpty else { return nil }
        self.photos = photos
        self.interval = interval
        index = start.flatMap { id in photos.firstIndex { $0.id == id } } ?? 0
        isPlaying = index < photos.count - 1
    }

    public var photo: Photo { photos[index] }
    public var count: Int { photos.count }
    public var hasPrevious: Bool { index > 0 }
    public var hasNext: Bool { index < count - 1 }
    public var timerIndex: Int? { isPlaying && isCurrentReady ? index : nil }

    public mutating func markReady(_ id: URL) {
        if photo.id == id { isCurrentReady = true }
    }

    public mutating func togglePlayback() {
        if hasNext { isPlaying.toggle() }
    }

    public mutating func step(_ offset: Int) {
        let (next, overflow) = index.addingReportingOverflow(offset)
        guard !overflow, photos.indices.contains(next), next != index else { return }
        index = next
        isCurrentReady = false
        if !hasNext { isPlaying = false }
    }

    public mutating func advance(ifWaitingAt index: Int) {
        guard timerIndex == index else { return }
        step(1)
    }
}
