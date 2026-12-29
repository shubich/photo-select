import Foundation

public struct PhotoSearchQuery {
    private let terms: [String]

    public init(_ text: String) {
        terms = text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    public var isEmpty: Bool { terms.isEmpty }

    public func matches(_ photo: Photo, metadata: PhotoSortMetadata?) -> Bool {
        let name = photo.name
        return terms.allSatisfy { term in
            return name.localizedStandardContains(term) ||
                metadata?.searchFields.contains(where: { $0.localizedStandardContains(term) }) == true
        }
    }
}
