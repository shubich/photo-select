import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct PhotoSort: Equatable, Sendable {
    public enum Field: CaseIterable, Sendable {
        case name, captureDate, size, resolution, rating

        public var needsMetadata: Bool { self == .captureDate || self == .resolution }
    }

    public var field: Field
    public var ascending: Bool

    public init(field: Field = .name, ascending: Bool = true) {
        self.field = field
        self.ascending = ascending
    }

    public func sorted(_ photos: [Photo], metadata: [PhotoSortMetadata.Key: PhotoSortMetadata] = [:]) -> [Photo] {
        switch field {
        case .name:
            return photos.sorted {
                $0.name.localizedStandardCompare($1.name) == (ascending ? .orderedAscending : .orderedDescending)
            }
        case .size: return sorted(photos, by: \.byteCount)
        case .rating: return sorted(photos, by: \.rating)
        case .captureDate: return sorted(photos) { metadata[.init($0)]?.captureDate }
        case .resolution: return sorted(photos) { metadata[.init($0)]?.pixelCount }
        }
    }

    private func sorted<Value: Comparable>(_ photos: [Photo], by value: (Photo) -> Value?) -> [Photo] {
        photos.map { (photo: $0, value: value($0)) }.sorted { lhs, rhs in
            guard let lhs = lhs.value else { return false }
            guard let rhs = rhs.value else { return true }
            return ascending ? lhs < rhs : lhs > rhs
        }.map(\.photo)
    }
}

public struct PhotoSortMetadata: Sendable {
    public struct Key: Hashable, Sendable {
        public let photo: Photo

        public init(_ photo: Photo) { self.photo = photo }

        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.photo.id == rhs.photo.id && lhs.photo.fileVersion == rhs.photo.fileVersion
        }

        public func hash(into hasher: inout Hasher) {
            hasher.combine(photo.id)
            hasher.combine(photo.fileVersion)
        }
    }

    public let captureDate: Date?
    public let pixelCount: UInt64?
    public let isRAW: Bool
    let searchFields: [String]

    public init(photo: Photo) {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        let source = CGImageSourceCreateWithURL(photo.url as CFURL, options)
        let properties = source.flatMap { source in
            CGImageSourceCopyPropertiesAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), nil) as? [String: Any]
        }
        let date = properties.flatMap(PhotoMetadata.captureDate(in:))
        captureDate = date
        let tiff = properties?[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
        let exif = properties?[kCGImagePropertyExifDictionary as String] as? [String: Any]
        var fields = [
            tiff?[kCGImagePropertyTIFFMake as String] as? String,
            properties.flatMap(PhotoMetadata.cameraModel(in:)),
            exif?[kCGImagePropertyExifLensMake as String] as? String,
            exif?[kCGImagePropertyExifLensModel as String] as? String,
            date?.ISO8601Format(.iso8601.year().month().day().dateSeparator(.dash)),
        ].compactMap { $0 }
        let type = source.flatMap(CGImageSourceGetType).flatMap { UTType($0 as String) }
        isRAW = type?.conforms(to: .rawImage) == true
        if let type {
            fields.append(contentsOf: type.tags[.filenameExtension] ?? [])
            if isRAW { fields.append("RAW") }
        }
        searchFields = fields
        if let width = properties?[kCGImagePropertyPixelWidth as String] as? UInt64, width > 0,
           let height = properties?[kCGImagePropertyPixelHeight as String] as? UInt64, height > 0 {
            let (pixels, overflow) = width.multipliedReportingOverflow(by: height)
            pixelCount = overflow ? nil : pixels
        } else {
            pixelCount = nil
        }
    }
}
