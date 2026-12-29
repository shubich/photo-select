import Foundation

public enum DuplicateKeepPolicy: CaseIterable, Sendable {
    case rating, resolution, raw, folder

    public var needsMetadata: Bool { self == .resolution || self == .raw }

    public enum Recommendation: Equatable, Sendable {
        case preferred(URL)
        case protected
        case noMatch
        case tied
    }

    public func recommend(in group: PhotoGroup, metadata: [PhotoSortMetadata.Key: PhotoSortMetadata] = [:],
                          preferredFolder: URL? = nil) -> Recommendation {
        guard group.protectedIDs.isEmpty else { return .protected }
        var best: (score: UInt64, id: URL)?
        var tied = false
        for photo in group.photos {
            let score: UInt64?
            switch self {
            case .rating: score = photo.rating.flatMap { UInt64(exactly: $0) }
            case .resolution:
                guard let pixels = metadata[.init(photo)]?.pixelCount else { return .noMatch }
                score = pixels
            case .raw: score = metadata[.init(photo)]?.isRAW == true ? 1 : nil
            case .folder:
                score = preferredFolder.flatMap { PhotoFolder.relativePath(of: photo.url, in: $0) == nil ? nil : 1 }
            }
            guard let score else { continue }
            if let current = best, current.score >= score {
                if current.score == score { tied = true }
            } else {
                best = (score, photo.id)
                tied = false
            }
        }
        guard let best else { return .noMatch }
        return tied ? .tied : .preferred(best.id)
    }
}
