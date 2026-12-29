import Foundation
import ImageIO
import OSLog
import UniformTypeIdentifiers

public struct PhotoResize: Sendable {
    public enum Axis: Sendable {
        case width, height
    }

    public struct Size: Equatable, Sendable {
        public let width: Int
        public let height: Int

        public subscript(axis: Axis) -> Int { axis == .width ? width : height }
    }

    public enum Preset: Int, CaseIterable, Sendable {
        case highQuality = 75
        case balanced = 50
        case compact = 25

        var quality: Double {
            switch self {
            case .highQuality: 0.9
            case .balanced: 0.8
            case .compact: 0.7
            }
        }

        func targetLongEdge(from pixels: Int) -> Int {
            max(1, Int((Double(pixels) * Double(rawValue) / 100).rounded()))
        }
    }

    public enum Options: Sendable {
        case preset(Preset)
        case custom(pixels: Int, axis: Axis)

        fileprivate var quality: Double {
            if case .preset(let preset) = self { return preset.quality }
            return 0.95
        }

        fileprivate var requiresSavings: Bool {
            if case .preset = self { return true }
            return false
        }
    }

    public struct Result: Sendable {
        public let copy: Photo
        public let replacedOriginal: Bool
        public let trashFailure: String?
        public let move: PhotoFileMove?
    }

    public let photo: Photo
    public let original: Size
    private let fileExtension: String

    public static func supports(_ photo: Photo) -> Bool {
        ["jpg", "jpeg", "png", "heic", "heif", "tif", "tiff"].contains(photo.url.pathExtension.lowercased())
    }

    public init(photo: Photo) throws {
        try photo.verifyUnchanged()
        let source = try Self.open(photo.url)
        self.photo = photo
        original = source.size
        if UTType(filenameExtension: photo.url.pathExtension) == source.type {
            fileExtension = photo.url.pathExtension
        } else {
            fileExtension = source.fileExtension
        }
    }

    public func targetSize(pixels: Int, along axis: Axis) -> Size? {
        let maxSide = 16_384
        guard (1...maxSide).contains(pixels) else { return nil }
        let other = axis == .width ? original.height : original.width
        let scaled = (Double(pixels) * Double(other) / Double(original[axis])).rounded()
        guard scaled <= Double(maxSide) else { return nil }
        let second = max(1, Int(scaled))
        guard pixels * second <= 40_000_000 else { return nil }
        return axis == .width ? Size(width: pixels, height: second) : Size(width: second, height: pixels)
    }

    public func targetSize(for options: Options) -> Size? {
        switch options {
        case .preset(let preset):
            let axis: Axis = original.width >= original.height ? .width : .height
            let pixels = preset.targetLongEdge(from: original[axis])
            guard let size = targetSize(pixels: pixels, along: axis), size != original else { return nil }
            return size
        case .custom(let pixels, let axis):
            return targetSize(pixels: pixels, along: axis)
        }
    }

    public func apply(_ options: Options, keepingOriginal: Bool = true) throws -> Result {
        try apply(options, keepingOriginal: keepingOriginal, moveToTrash: { try $0.moveToTrash() })
    }

    func apply(_ options: Options, keepingOriginal: Bool, moveToTrash: (Photo) throws -> URL?) throws -> Result {
        var copy = try makeCopy(options, requiresSavings: !keepingOriginal)
        if !keepingOriginal {
            do {
                try copy.verifyUnchanged()
                let target = try moveToTrash(photo)
                copy.copyReview(from: photo)
                return Result(copy: copy, replacedOriginal: true, trashFailure: nil,
                              move: PhotoFileMove(original: photo.id, destination: target))
            } catch {
                return Result(copy: copy, replacedOriginal: false, trashFailure: error.localizedDescription, move: nil)
            }
        }
        return Result(copy: copy, replacedOriginal: false, trashFailure: nil, move: nil)
    }

    func makeCopy(_ options: Options, requiresSavings: Bool = false) throws -> Photo {
        guard let size = targetSize(for: options), size != original else { throw ResizeError.invalidSize }
        try photo.verifyUnchanged()
        let source = try Self.open(photo.url)
        let manager = FileManager.default
        let folder = photo.url.deletingLastPathComponent()
        let staging = folder.appendingPathComponent(".photoselect-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: staging, withIntermediateDirectories: false)
        defer {
            do {
                try manager.removeItem(at: staging)
            } catch {
                Logger(subsystem: "local.photoselect.app", category: "Resize")
                    .error("Could not remove the resize staging directory: \(error.localizedDescription)")
            }
        }

        let temporary = staging.appendingPathComponent("resized.\(fileExtension)")
        let image = try Self.resample(source.image, original: original, target: size)
        guard let destination = CGImageDestinationCreateWithURL(
            temporary as CFURL, source.type.identifier as CFString, 1, nil
        ) else {
            throw ResizeError.encodingFailed
        }
        var properties: [CFString: Any] = [kCGImagePropertyOrientation: CGImagePropertyOrientation.up.rawValue]
        if source.type == .jpeg || source.type == .heic || source.type == .heif {
            properties[kCGImageDestinationLossyCompressionQuality] = options.quality
        }
        if let exif = source.properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
           let date = exif[kCGImagePropertyExifDateTimeOriginal] {
            properties[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifDateTimeOriginal: date]
        }
        if let tiff = source.properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            properties[kCGImagePropertyTIFFDictionary] = tiff.filter {
                $0.key == kCGImagePropertyTIFFMake || $0.key == kCGImagePropertyTIFFModel
            }
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ResizeError.encodingFailed }

        let output = try Self.open(temporary)
        guard output.type == source.type, output.size == size,
              CGImageSourceCreateImageAtIndex(output.image, 0,
                  [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) != nil,
              CGImageSourceGetStatusAtIndex(output.image, 0) == .statusComplete else {
            throw ResizeError.verificationFailed
        }
        try photo.verifyUnchanged()
        if options.requiresSavings || requiresSavings {
            let encoded = try Photo(url: temporary)
            guard let before = photo.byteCount, let after = encoded.byteCount, after < before else {
                throw ResizeError.noSavings
            }
        }
        var occupied = Set(try manager.contentsOfDirectory(atPath: folder.path).map(PhotoFilename.key))
        let stem = "\(photo.url.deletingPathExtension().lastPathComponent)_\(size.width)x\(size.height)"
        return try PhotoFilename.publishCopy(temporary, in: folder, stem: stem,
                                              extensionSuffix: ".\(fileExtension)",
                                              occupied: &occupied, manager: manager)
    }

    package static func comparisonImages(original: Photo, copy: Photo) throws -> (before: CGImage, after: CGImage) {
        try Task.checkCancellation()
        try original.verifyUnchanged()
        try copy.verifyUnchanged()
        let source = try open(original.url)
        let output = try open(copy.url)
        let before = try resample(source.image, original: source.size, target: output.size)
        try Task.checkCancellation()
        guard let after = CGImageSourceCreateImageAtIndex(output.image, 0,
                  [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              after.width == output.size.width, after.height == output.size.height,
              CGImageSourceGetStatusAtIndex(output.image, 0) == .statusComplete else {
            throw ResizeError.unreadable
        }
        try original.verifyUnchanged()
        try copy.verifyUnchanged()
        return (before, after)
    }

    private static func resample(_ source: CGImageSource, original: Size, target: Size) throws -> CGImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(max(original.width, original.height),
                                                      max(target.width, target.height)),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else {
            throw ResizeError.unreadable
        }
        if image.width == target.width && image.height == target.height { return image }
        let space = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
            ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let alpha: CGImageAlphaInfo
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: alpha = .noneSkipLast
        default: alpha = .premultipliedLast
        }
        guard let context = CGContext(data: nil, width: target.width, height: target.height,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: alpha.rawValue) else { throw ResizeError.encodingFailed }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: target.width, height: target.height))
        guard let resized = context.makeImage() else { throw ResizeError.encodingFailed }
        return resized
    }

    private static func open(_ url: URL) throws
        -> (image: CGImageSource, type: UTType, fileExtension: String, size: Size, properties: [CFString: Any]) {
        guard let image = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetStatus(image) == .statusComplete,
              let identifier = CGImageSourceGetType(image) as String?,
              let type = UTType(identifier) else { throw ResizeError.unreadable }
        guard [UTType.jpeg, .png, .heic, .heif, .tiff].contains(type),
              (CGImageDestinationCopyTypeIdentifiers() as? [String])?.contains(identifier) == true,
              CGImageSourceGetCount(image) == 1,
              let ext = type.preferredFilenameExtension else { throw ResizeError.unsupported }
        guard let properties = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, width > 0,
              let height = properties[kCGImagePropertyPixelHeight] as? Int, height > 0 else {
            throw ResizeError.unreadable
        }
        let orientation = (properties[kCGImagePropertyOrientation] as? UInt32)
            .flatMap(CGImagePropertyOrientation.init(rawValue:)) ?? .up
        let size: Size
        switch orientation {
        case .left, .leftMirrored, .right, .rightMirrored: size = Size(width: height, height: width)
        default: size = Size(width: width, height: height)
        }
        return (image, type, ext, size, properties)
    }

    private enum ResizeError: LocalizedError {
        case unreadable, unsupported, invalidSize, encodingFailed, verificationFailed, noSavings

        var errorDescription: String? {
            switch self {
            case .unreadable: "Не удалось прочитать снимок."
            case .unsupported: "Формат снимка или файл с несколькими кадрами не поддерживается."
            case .invalidSize: "Укажите новое разрешение: до 16 384 пикселей на сторону и до 40 мегапикселей."
            case .encodingFailed: "Не удалось сохранить копию снимка."
            case .verificationFailed: "Не удалось проверить разрешение созданной копии."
            case .noSavings: "Новый файл не меньше оригинала. Попробуйте выбрать меньшее разрешение. Исходный файл не изменён."
            }
        }
    }
}
