import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct HEICConversion: Sendable {
    public struct Result: Sendable {
        public let copies: [Photo]
        public let replacements: [URL: URL]
        public let failures: [String]
    }

    private let folder: URL
    private let photos: [Photo]
    private let knownNames: [String]

    public var count: Int { photos.count }
    public var singleName: String? { count == 1 ? photos.first?.name : nil }

    public init(folder: URL, photos: [Photo], only photoID: URL? = nil) {
        self.folder = folder
        self.photos = photos.filter { Self.supports($0) && (photoID == nil || photoID == $0.id) }
        knownNames = photos.map(\.name)
    }

    public static func supports(_ photo: Photo) -> Bool {
        let ext = photo.url.pathExtension.lowercased()
        return ext == "heic" || ext == "heif"
    }

    public func apply(keepingOriginals: Bool = true) throws -> Result {
        try apply(keepingOriginals: keepingOriginals, moveToTrash: { try $0.moveToTrash() })
    }

    func apply(keepingOriginals: Bool, moveToTrash: (Photo) throws -> Void) throws -> Result {
        guard !photos.isEmpty else { return Result(copies: [], replacements: [:], failures: []) }
        let manager = FileManager.default
        let existing = try manager.contentsOfDirectory(atPath: folder.path)
        var occupied = Set((existing + knownNames).map(PhotoFilename.key))
        let staging = folder.appendingPathComponent(".photoselect-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: staging, withIntermediateDirectories: false)

        var copies: [Photo] = []
        var replacements: [URL: URL] = [:]
        var failures: [String] = []
        for photo in photos {
            do {
                var copy = try autoreleasepool {
                    let temporary = staging.appendingPathComponent("\(UUID().uuidString).jpg", isDirectory: false)
                    try Self.encode(photo, to: temporary)
                    if !keepingOriginals { try Self.verifyJPEG(at: temporary) }
                    return try publish(temporary, stem: photo.url.deletingPathExtension().lastPathComponent,
                                       occupied: &occupied, manager: manager)
                }
                if !keepingOriginals {
                    do {
                        try copy.verifyUnchanged()
                        try moveToTrash(photo)
                        replacements[photo.id] = copy.id
                        copy.keep = photo.keep
                        copy.rating = photo.rating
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
        return Result(copies: copies, replacements: replacements, failures: failures)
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

    private func publish(_ temporary: URL, stem: String, occupied: inout Set<String>,
                         manager: FileManager) throws -> Photo {
        var number = 1
        while let name = PhotoFilename.make(stem: stem, suffix: number == 1 ? "" : "_\(number)",
                                            extensionSuffix: ".jpg") {
            number += 1
            guard occupied.insert(PhotoFilename.key(name)).inserted else { continue }
            let target = folder.appendingPathComponent(name, isDirectory: false)
            do {
                try manager.moveItem(at: temporary, to: target)
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                continue
            }
            return try Photo(url: target)
        }
        throw ConversionError.nameUnavailable
    }

    private enum ConversionError: LocalizedError {
        case invalidSource, encodingFailed, verificationFailed, nameUnavailable

        var errorDescription: String? {
            switch self {
            case .invalidSource: "Не удалось прочитать снимок HEIC/HEIF."
            case .encodingFailed: "Не удалось записать JPEG."
            case .verificationFailed: "Не удалось проверить созданный JPEG. Оригинал не изменён."
            case .nameUnavailable: "Не удалось подобрать имя для JPEG."
            }
        }
    }
}
