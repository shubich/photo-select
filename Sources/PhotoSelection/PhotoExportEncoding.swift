import Foundation
import ImageIO
import UniformTypeIdentifiers

package struct PhotoExportOptions: Sendable {
    package enum Format: Sendable {
        case original
        case jpeg(quality: Int)
    }

    package let format: Format
    package let compression: PhotoResize.Preset?
    package let includesMetadata: Bool

    package init(format: Format = .original, compression: PhotoResize.Preset? = nil, includesMetadata: Bool = true) {
        self.format = format
        self.compression = compression
        self.includesMetadata = includesMetadata
    }

    var copiesOriginal: Bool {
        if case .original = format { return compression == nil && includesMetadata }
        return false
    }

    func validate() throws {
        if case .jpeg(let quality) = format, !(1...100).contains(quality) {
            throw PhotoExportEncoding.Failure.invalidQuality
        }
    }
}

enum PhotoExportEncoding {
    static let originalTypes: Set<UTType> = [.jpeg, .png, .heic, .heif, .tiff]

    static func write(_ photo: Photo, to url: URL, options: PhotoExportOptions) throws -> String {
        guard let source = CGImageSourceCreateWithURL(photo.url as CFURL, nil),
              CGImageSourceGetStatus(source) == .statusComplete,
              let identifier = CGImageSourceGetType(source) as String?,
              let sourceType = UTType(identifier) else { throw Failure.unreadable }
        guard CGImageSourceGetCount(source) == 1 else { throw Failure.unsupported }
        let type: UTType
        let preferredSuffix: String?
        var properties: [CFString: Any] = [:]
        switch options.format {
        case .original:
            guard originalTypes.contains(sourceType) else { throw Failure.unsupported }
            type = sourceType
            let ext = photo.url.pathExtension
            preferredSuffix = UTType(filenameExtension: ext.lowercased()) == type ? ext : type.preferredFilenameExtension
            if [.jpeg, .heic, .heif].contains(type) {
                properties[kCGImageDestinationLossyCompressionQuality] = options.compression?.quality ?? 0.98
            }
        case .jpeg(let quality):
            type = .jpeg
            preferredSuffix = "jpg"
            properties[kCGImageDestinationLossyCompressionQuality] = Double(quality) / 100
            properties[kCGImageDestinationBackgroundColor] = CGColor(gray: 1, alpha: 1)
        }
        guard (CGImageDestinationCopyTypeIdentifiers() as? [String])?.contains(type.identifier) == true,
              let suffix = preferredSuffix else { throw Failure.unsupported }
        guard let geometry = Geometry(source) else { throw Failure.unreadable }
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)
        else { throw Failure.encodingFailed }

        let limit = options.compression?.targetLongEdge(from: geometry.longEdge) ?? geometry.longEdge
        let removesMetadataLosslessly: Bool
        if case .original = options.format {
            removesMetadataLosslessly = !options.includesMetadata && limit == geometry.longEdge
        } else {
            removesMetadataLosslessly = false
        }
        if removesMetadataLosslessly {
            try copyWithoutMetadata(source, to: destination, orientation: geometry.orientation)
        } else if options.includesMetadata {
            if limit < geometry.longEdge { properties[kCGImageDestinationImageMaxPixelSize] = limit }
            CGImageDestinationAddImageFromSource(destination, source, 0, properties as CFDictionary)
        } else {
            let image: CGImage?
            if geometry.orientation == .up && limit == geometry.longEdge {
                image = CGImageSourceCreateImageAtIndex(source, 0, nil)
            } else {
                image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: limit,
                ] as CFDictionary)
            }
            guard let image else { throw Failure.unreadable }
            CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        }
        guard CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              removesMetadataLosslessly || CGImageDestinationFinalize(destination) else { throw Failure.encodingFailed }
        guard let output = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetStatus(output) == .statusComplete,
              CGImageSourceGetType(output) as String? == type.identifier,
              CGImageSourceGetCount(output) == 1,
              let final = Geometry(output),
              final.orientation == (options.includesMetadata || removesMetadataLosslessly ? geometry.orientation : .up),
              final.matches(geometry, limitedTo: limit),
              CGImageSourceCreateImageAtIndex(output, 0,
                  [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) != nil,
              CGImageSourceGetStatusAtIndex(output, 0) == .statusComplete else {
            throw Failure.verificationFailed
        }
        if !options.includesMetadata && containsCaptureMetadata(output) {
            throw Failure.metadataNotRemoved
        }
        return suffix
    }

    private static func copyWithoutMetadata(_ source: CGImageSource, to destination: CGImageDestination,
                                            orientation: CGImagePropertyOrientation) throws {
        let metadata = CGImageMetadataCreateMutable()
        // A nonempty replacement is needed even for upright HEIC images; ImageIO can ignore an empty one.
        guard CGImageMetadataSetValueWithPath(metadata, nil, "tiff:Orientation" as CFString,
                                              String(orientation.rawValue) as CFString) else {
            throw Failure.losslessUnavailable
        }
        let options: [CFString: Any] = [
            kCGImageDestinationMetadata: metadata,
            kCGImageMetadataShouldExcludeXMP: true,
            kCGImageMetadataShouldExcludeGPS: true,
        ]
        guard CGImageDestinationCopyImageSource(destination, source, options as CFDictionary, nil) else {
            throw Failure.losslessUnavailable
        }
    }

    private static func containsCaptureMetadata(_ source: CGImageSource) -> Bool {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return true }
        if properties[kCGImagePropertyGPSDictionary] != nil || properties[kCGImagePropertyIPTCDictionary] != nil {
            return true
        }
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        return tiff?[kCGImagePropertyTIFFMake] != nil || tiff?[kCGImagePropertyTIFFModel] != nil ||
            exif?[kCGImagePropertyExifDateTimeOriginal] != nil || exif?[kCGImagePropertyExifLensModel] != nil ||
            exif?[kCGImagePropertyExifBodySerialNumber] != nil || exif?[kCGImagePropertyExifLensSerialNumber] != nil
    }

    private struct Geometry {
        let width: Int
        let height: Int
        let orientation: CGImagePropertyOrientation

        init?(_ source: CGImageSource) {
            guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int, width > 0,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int, height > 0,
                  let orientation = CGImagePropertyOrientation(rawValue: properties[kCGImagePropertyOrientation]
                    as? UInt32 ?? 1) else { return nil }
            self.width = width
            self.height = height
            self.orientation = orientation
        }

        var longEdge: Int { max(width, height) }

        private var displayedSize: (width: Int, height: Int) {
            switch orientation {
            case .left, .leftMirrored, .right, .rightMirrored: (height, width)
            default: (width, height)
            }
        }

        func matches(_ original: Geometry, limitedTo limit: Int) -> Bool {
            let ratio = Double(limit) / Double(original.longEdge)
            let expected = original.displayedSize
            let actual = displayedSize
            if limit == original.longEdge { return expected == actual }
            return longEdge == limit &&
                abs(Double(actual.width) - Double(expected.width) * ratio) <= 1 &&
                abs(Double(actual.height) - Double(expected.height) * ratio) <= 1
        }
    }

    enum Failure: LocalizedError {
        case unsupported, unreadable, encodingFailed, verificationFailed, invalidQuality, losslessUnavailable, metadataNotRemoved

        var errorDescription: String? {
            switch self {
            case .unsupported: "Формат или файл с несколькими кадрами не поддерживается."
            case .unreadable: "Не удалось прочитать снимок."
            case .encodingFailed: "Не удалось сохранить обработанный снимок."
            case .verificationFailed: "Не удалось проверить новый файл. Исходный снимок не изменён."
            case .invalidQuality: "Укажите качество JPEG от 1 до 100."
            case .losslessUnavailable: "Не удалось удалить метаданные без перекодирования. Исходный файл не изменён."
            case .metadataNotRemoved: "Не удалось удалить сведения о съёмке. Исходный файл не изменён."
            }
        }
    }
}
