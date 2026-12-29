import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct HEICConversion: Sendable {
    public struct Result: Sendable {
        public let copies: [Photo]
        public let replacements: [URL: URL]
        public let failures: [String]
        public let moves: [PhotoFileMove]
    }

    private let folder: URL
    private var photos: [Photo]
    private let knownNames: [String]
    private let isBatch: Bool

    public var count: Int { photos.count }
    public var singleName: String? { count == 1 ? photos.first?.name : nil }
    public var sourceSummary: PhotoStorageSummary { PhotoStorageSummary(photos: photos) }

    public init(folder: URL, photos: [Photo], only photoID: URL? = nil) {
        self.folder = folder
        self.photos = photos.filter { Self.supports($0) && (photoID == nil || photoID == $0.id) }
        knownNames = photos.map(\.name)
        isBatch = photoID == nil
    }

    public func excludingFavorites(_ paths: Set<String>, keepingOriginals: Bool) -> Self {
        guard isBatch, !keepingOriginals else { return self }
        var conversion = self
        conversion.photos.removeAll { paths.contains($0.url.path) }
        return conversion
    }

    public static func supports(_ photo: Photo) -> Bool {
        let ext = photo.url.pathExtension.lowercased()
        return ext == "heic" || ext == "heif"
    }

    public func apply(keepingOriginals: Bool = true) throws -> Result {
        try apply(keepingOriginals: keepingOriginals, moveToTrash: { try $0.moveToTrash() })
    }

    func apply(keepingOriginals: Bool, moveToTrash: (Photo) throws -> URL?) throws -> Result {
        guard !photos.isEmpty else { return Result(copies: [], replacements: [:], failures: [], moves: []) }
        let manager = FileManager.default
        let existing = try manager.contentsOfDirectory(atPath: folder.path)
        var occupied = Set((existing + knownNames).map(PhotoFilename.key))
        let staging = folder.appendingPathComponent(".photoselect-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: staging, withIntermediateDirectories: false)

        var copies: [Photo] = []
        var replacements: [URL: URL] = [:]
        var failures: [String] = []
        var moves: [PhotoFileMove] = []
        for photo in photos {
            do {
                var copy = try autoreleasepool {
                    let temporary = staging.appendingPathComponent("\(UUID().uuidString).jpg", isDirectory: false)
                    try Self.encode(photo, to: temporary)
                    if !keepingOriginals { try Self.verifyJPEG(at: temporary) }
                    return try PhotoFilename.publishCopy(
                        temporary, in: folder, stem: photo.url.deletingPathExtension().lastPathComponent,
                        extensionSuffix: ".jpg", occupied: &occupied, manager: manager
                    )
                }
                if !keepingOriginals {
                    do {
                        try copy.verifyUnchanged()
                        let target = try moveToTrash(photo)
                        moves.append(PhotoFileMove(original: photo.id, destination: target))
                        replacements[photo.id] = copy.id
                        copy.copyReview(from: photo)
                    } catch {
                        failures.append("JPEG создан, но оригинал «\(photo.name)» не отправлен в Корзину: \(error.localizedDescription)")
                    }
                }
                copies.append(copy)
            } catch {
                failures.append("«\(photo.name)»: \(error.localizedDescription)")
            }
        }
        do {
            try manager.removeItem(at: staging)
        } catch {
            failures.append("Не удалось убрать временную папку: \(error.localizedDescription)")
        }
        return Result(copies: copies, replacements: replacements, failures: failures, moves: moves)
    }

    private static func encode(_ photo: Photo, to temporary: URL) throws {
        try photo.verifyUnchanged()
        guard let source = CGImageSourceCreateWithURL(photo.url as CFURL, nil),
              let identifier = CGImageSourceGetType(source) as String?,
              let type = UTType(identifier),
              type.conforms(to: .heic) || type.conforms(to: .heif),
              CGImageSourceGetStatus(source) == .statusComplete else {
            throw ConversionError.invalidSource
        }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard index < CGImageSourceGetCount(source),
              CGImageSourceGetStatusAtIndex(source, index) == .statusComplete else {
            throw ConversionError.invalidSource
        }
        guard let output = CGImageDestinationCreateWithURL(temporary as CFURL, UTType.jpeg.identifier as CFString,
                                                          1, nil) else {
            throw ConversionError.encodingFailed
        }
        let options = [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary
        CGImageDestinationAddImageFromSource(output, source, index, options)
        guard CGImageDestinationFinalize(output) else { throw ConversionError.encodingFailed }
        try photo.verifyUnchanged()
    }

    private static func verifyJPEG(at url: URL) throws {
        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetType(source) as String? == UTType.jpeg.identifier,
              CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceCreateImageAtIndex(source, 0, options) != nil,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else {
            throw ConversionError.verificationFailed
        }
    }

    private enum ConversionError: LocalizedError {
        case invalidSource, encodingFailed, verificationFailed

        var errorDescription: String? {
            switch self {
            case .invalidSource: "Не удалось прочитать снимок HEIC/HEIF."
            case .encodingFailed: "Не удалось записать JPEG."
            case .verificationFailed: "Не удалось проверить созданный JPEG. Оригинал не изменён."
            }
        }
    }
}
