import Foundation

public struct PhotoEventStack: Identifiable, Sendable {
    public struct ID: Hashable, Sendable {
        fileprivate let first: URL
    }

    public let id: ID
    public let start: Date?
    public fileprivate(set) var photos: [Photo]

    fileprivate init(first: Photo, start: Date?) {
        id = ID(first: first.id)
        self.start = start
        photos = [first]
    }
}

public struct PhotoEventGrouping: Codable, Equatable, Sendable {
    private struct Member: Codable, Hashable, Sendable {
        let name: String
        let stamp: Photo.FileStamp

        init(_ photo: Photo) {
            name = photo.name
            stamp = photo.stamp
        }
    }

    private struct Boundary: Codable, Hashable, Sendable {
        let previous: Member
        let next: Member

        init(_ previous: Photo, _ next: Photo) {
            self.previous = Member(previous)
            self.next = Member(next)
        }
    }

    private enum Edit: String, Codable, Sendable { case split, join }

    public var isEnabled = false
    public var gapMinutes = 10
    private var edits: [Boundary: Edit] = [:]

    public init() {}

    public var hasManualEdits: Bool { !edits.isEmpty }

    public mutating func split(between previous: Photo, and next: Photo) {
        edits[Boundary(previous, next)] = .split
    }

    public mutating func join(between previous: Photo, and next: Photo) {
        edits[Boundary(previous, next)] = .join
    }

    public mutating func resetManualEdits() {
        edits.removeAll()
    }

    public func stacks(_ photos: [Photo], metadata: [PhotoSortMetadata.Key: PhotoSortMetadata]) -> [PhotoEventStack] {
        let ordered = PhotoSort(field: .captureDate).sorted(photos, metadata: metadata)
        var result: [PhotoEventStack] = []
        var previous: (photo: Photo, date: Date?)?
        let threshold = Double(max(1, gapMinutes)) * 60
        for photo in ordered {
            let date = metadata[.init(photo)]?.captureDate
            let startsStack: Bool
            if let previous {
                switch (previous.date, date) {
                case let (start?, current?):
                    switch edits[Boundary(previous.photo, photo)] {
                    case .split: startsStack = true
                    case .join: startsStack = false
                    case nil: startsStack = current.timeIntervalSince(start) > threshold
                    }
                case (nil, nil): startsStack = false
                default: startsStack = true
                }
            } else {
                startsStack = true
            }

            if startsStack {
                result.append(PhotoEventStack(first: photo, start: date))
            } else {
                result[result.count - 1].photos.append(photo)
            }
            previous = (photo, date)
        }
        return result
    }
}
