import Foundation

public struct PhotoComparison {
    private let photos: [Photo]
    private var referenceIndex: Int
    private var candidateIndex: Int

    public init?(photos: [Photo], reference: URL, selected: Set<URL>) {
        guard photos.count >= 2, let index = photos.firstIndex(where: { $0.id == reference }) else { return nil }
        self.photos = photos
        referenceIndex = index
        candidateIndex = photos.indices.first { $0 != index && selected.contains(photos[$0].id) }
            ?? (index + 1 < photos.count ? index + 1 : index - 1)
    }

    public var reference: Photo { photos[referenceIndex] }
    public var candidate: Photo { photos[candidateIndex] }

    private func nextIndex(_ direction: Int) -> Int? {
        guard direction == -1 || direction == 1 else { return nil }
        let next = candidateIndex + direction
        let target = next == referenceIndex ? next + direction : next
        return photos.indices.contains(target) ? target : nil
    }

    public func canStep(_ direction: Int) -> Bool { nextIndex(direction) != nil }

    public mutating func step(_ direction: Int) {
        if let target = nextIndex(direction) { candidateIndex = target }
    }

    public mutating func swap() {
        (referenceIndex, candidateIndex) = (candidateIndex, referenceIndex)
    }
}

public struct PhotoComparisonCamera: Equatable {
    public private(set) var zoom: CGFloat = 1
    public private(set) var center = CGPoint(x: 0.5, y: 0.5)

    public init() {}

    public func imageRect(in viewport: CGRect, imageSize: CGSize) -> CGRect {
        let fit = min(viewport.width / imageSize.width, viewport.height / imageSize.height)
        let size = CGSize(width: imageSize.width * fit * zoom, height: imageSize.height * fit * zoom)
        return CGRect(x: viewport.midX - size.width * center.x, y: viewport.midY - size.height * center.y,
                      width: size.width, height: size.height)
    }

    public mutating func magnify(by multiplier: CGFloat) {
        zoom = min(max(1, zoom * multiplier), 5)
        if zoom == 1 { self = Self() }
    }

    public mutating func magnify(by multiplier: CGFloat, around point: CGPoint,
                                in viewport: CGRect, imageSize: CGSize) {
        let previous = zoom
        magnify(by: multiplier)
        guard zoom > 1, zoom != previous else { return }
        let rect = imageRect(in: viewport, imageSize: imageSize)
        let change = zoom / previous - 1
        shift(x: (point.x - viewport.midX) / rect.width * change,
              y: (point.y - viewport.midY) / rect.height * change)
    }

    public mutating func pan(by delta: CGSize, in viewport: CGRect, imageSize: CGSize) {
        guard zoom > 1 else { return }
        let rect = imageRect(in: viewport, imageSize: imageSize)
        shift(x: -delta.width / rect.width, y: -delta.height / rect.height)
    }

    private mutating func shift(x: CGFloat, y: CGFloat) {
        center.x = min(max(center.x + x, 0), 1)
        center.y = min(max(center.y + y, 0), 1)
    }
}
