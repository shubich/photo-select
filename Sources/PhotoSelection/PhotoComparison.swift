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
    public let actualSize: Bool

    public init(actualSize: Bool = false) {
        self.actualSize = actualSize
    }

    public func imageRect(in viewport: CGRect, imageSize: CGSize, backingScale: CGFloat = 1) -> CGRect {
        let scale = actualSize ? 1 / backingScale
            : min(viewport.width / imageSize.width, viewport.height / imageSize.height) * zoom
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        let x = viewport.midX - size.width * visibleCenter(center.x, image: size.width, viewport: viewport.width)
        let y = viewport.midY - size.height * visibleCenter(center.y, image: size.height, viewport: viewport.height)
        return CGRect(x: actualSize ? (x * backingScale).rounded() / backingScale : x,
                      y: actualSize ? (y * backingScale).rounded() / backingScale : y,
                      width: size.width, height: size.height)
    }

    public mutating func magnify(by multiplier: CGFloat) {
        guard !actualSize else { return }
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

    public mutating func pan(by delta: CGSize, in viewport: CGRect, imageSize: CGSize, backingScale: CGFloat = 1) {
        guard actualSize || zoom > 1 else { return }
        let rect = imageRect(in: viewport, imageSize: imageSize, backingScale: backingScale)
        if actualSize {
            center.x = visibleCenter(visibleCenter(center.x, image: rect.width, viewport: viewport.width)
                                     - delta.width / rect.width, image: rect.width, viewport: viewport.width)
            center.y = visibleCenter(visibleCenter(center.y, image: rect.height, viewport: viewport.height)
                                     - delta.height / rect.height, image: rect.height, viewport: viewport.height)
            return
        }
        shift(x: -delta.width / rect.width, y: -delta.height / rect.height)
    }

    private func visibleCenter(_ position: CGFloat, image: CGFloat, viewport: CGFloat) -> CGFloat {
        guard actualSize else { return position }
        let margin = min(0.5, viewport / (2 * image))
        return min(max(position, margin), 1 - margin)
    }

    private mutating func shift(x: CGFloat, y: CGFloat) {
        center.x = min(max(center.x + x, 0), 1)
        center.y = min(max(center.y + y, 0), 1)
    }
}
