import Darwin
import Foundation
import ImageIO
import OSLog
import UniformTypeIdentifiers

public enum PhotoRotation: Sendable {
    case left, right

    fileprivate var quarterTurns: Int { self == .right ? 1 : 3 }
}

public struct Photo: Identifiable, Sendable {
    public var id: URL { url }
    public let url: URL
    public var name: String { url.lastPathComponent }
    public var keep = false
    public var rating: Int?
    public var isReviewed = false
    public private(set) var previewQuarterTurns = 0
    let stamp: FileStamp
    public var byteCount: UInt64? { stamp.size }
    public var fileVersion: some Hashable { stamp }

    init(url: URL) throws {
        self.url = url
        self.stamp = try FileStamp(url: url)
    }

    init(url: URL, original: Photo, stamp: FileStamp) {
        self.url = url
        self.stamp = stamp
        copyReview(from: original)
        previewQuarterTurns = original.previewQuarterTurns
    }

    public mutating func copyReview(from original: Photo) {
        keep = original.keep
        rating = original.rating
        isReviewed = original.isReviewed
    }

    fileprivate func preservingReview(from previous: Photo?) -> Photo {
        guard let previous, previous.stamp == stamp else { return self }
        return Photo(url: url, original: previous, stamp: stamp)
    }

    func renamed(to name: String, exclusiveRename: (URL, URL) -> Int32 = Self.exclusiveRename) throws -> Photo {
        let destination = url.deletingLastPathComponent().appendingPathComponent(name, isDirectory: false)
        try verifyUnchanged()
        let keptStamp = try Self.moveWithoutReplacing(from: url, to: destination, exclusiveRename: exclusiveRename)
        return Photo(url: destination, original: self, stamp: keptStamp ? stamp : try FileStamp(url: destination))
    }

    @discardableResult
    static func moveWithoutReplacing(from source: URL, to destination: URL,
                                     exclusiveRename: (URL, URL) -> Int32 = Self.exclusiveRename) throws -> Bool {
        switch exclusiveRename(source, destination) {
        case 0:
            return true
        case ENOTSUP, EOPNOTSUPP, EXDEV:
            // Fall back for cross-volume moves and filesystems without RENAME_EXCL.
            try FileManager.default.moveItem(at: source, to: destination)
            return false
        case let status:
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(status))
        }
    }

    private static func exclusiveRename(from url: URL, to destination: URL) -> Int32 {
        url.withUnsafeFileSystemRepresentation { source in
            destination.withUnsafeFileSystemRepresentation { target in
                renamex_np(source, target, UInt32(RENAME_EXCL)) == 0 ? 0 : errno
            }
        }
    }

    @discardableResult
    public func moveToTrash(using fileManager: FileManager = .default) throws -> URL? {
        try verifyUnchanged(using: fileManager)
        var destination: NSURL?
        try fileManager.trashItem(at: url, resultingItemURL: &destination)
        return destination as URL?
    }

    public func verifyUnchanged(using fileManager: FileManager = .default) throws {
        guard try FileStamp(url: url, manager: fileManager) == stamp else {
            throw FileError.changed
        }
    }

    public func rotate(_ direction: PhotoRotation) throws -> Photo {
        try verifyUnchanged()
        let offset = (previewQuarterTurns + direction.quarterTurns) % 4
        if offset == 0 {
            var updated = self
            updated.previewQuarterTurns = 0
            return updated
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let type = CGImageSourceGetType(source),
              CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceGetCount(source) == 1,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              let sourceOrientation = Self.orientation(of: source) else {
            throw FileError.unsupportedRotation
        }

        let orientations: [CGImagePropertyOrientation] = [.up, .right, .down, .left,
                                                           .upMirrored, .rightMirrored, .downMirrored, .leftMirrored]
        guard let index = orientations.firstIndex(of: sourceOrientation) else { throw FileError.unsupportedRotation }
        let orientation = orientations[(index / 4) * 4 + (index + offset) % 4]
        let manager = FileManager.default
        let staging = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                      appropriateFor: url, create: true)
        defer {
            do {
                try manager.removeItem(at: staging)
            } catch {
                Logger(subsystem: "local.photoselect.app", category: "Rotation")
                    .error("Could not remove the image replacement directory: \(error.localizedDescription)")
            }
        }
        let replacement = staging.appendingPathComponent(name)
        guard let destination = CGImageDestinationCreateWithURL(replacement as CFURL, type, 1, nil) else {
            throw FileError.unsupportedRotation
        }
        var copyError: Unmanaged<CFError>?
        let options = [kCGImageDestinationOrientation: orientation.rawValue] as CFDictionary
        guard CGImageDestinationCopyImageSource(destination, source, options, &copyError) else {
            if let copyError { throw copyError.takeRetainedValue() as Error }
            throw FileError.unsupportedRotation
        }
        guard let output = CGImageSourceCreateWithURL(replacement as CFURL, nil),
              CGImageSourceGetType(output) == type,
              CGImageSourceGetStatus(output) == .statusComplete,
              CGImageSourceGetCount(output) == 1,
              Self.orientation(of: output) == orientation else {
            throw FileError.rotationNotSaved
        }

        try verifyUnchanged()
        _ = try manager.replaceItemAt(url, withItemAt: replacement)
        var updated = try Photo(url: url)
        updated.copyReview(from: self)
        return updated
    }

    public mutating func rotatePreview(_ direction: PhotoRotation) {
        previewQuarterTurns = (previewQuarterTurns + direction.quarterTurns) % 4
    }

    private static func orientation(of source: CGImageSource) -> CGImagePropertyOrientation? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return nil }
        guard let value = properties[kCGImagePropertyOrientation] else { return .up }
        guard let rawValue = value as? UInt32 else { return nil }
        return CGImagePropertyOrientation(rawValue: rawValue)
    }

    private enum FileError: LocalizedError {
        case notRegularFile, changed, unsupportedRotation, rotationNotSaved

        var errorDescription: String? {
            switch self {
            case .notRegularFile: return "Это не обычный файл."
            case .changed: return "Файл изменился после открытия папки."
            case .unsupportedRotation: return "Этот снимок нельзя повернуть без перекодирования."
            case .rotationNotSaved: return "Не удалось проверить сохранённый поворот. Исходный файл не изменён."
            }
        }
    }

    struct FileStamp: Codable, Hashable, Sendable {
        let device: UInt64?
        let inode: UInt64?
        let size: UInt64?
        let modified: Date?

        init(url: URL, manager: FileManager = .default) throws {
            let values = try manager.attributesOfItem(atPath: url.path)
            guard values[.type] as? FileAttributeType == .typeRegular else {
                throw FileError.notRegularFile
            }
            device = (values[.systemNumber] as? NSNumber)?.uint64Value
            inode = (values[.systemFileNumber] as? NSNumber)?.uint64Value
            size = (values[.size] as? NSNumber)?.uint64Value
            modified = values[.modificationDate] as? Date
        }
    }
}

public enum CleanupRule: Equatable, Sendable {
    case unmarked
    case ratedAtMost(Int)

    public func candidates(in photos: [Photo], includingUnreviewed: Bool = false) -> [Photo] {
        photos.filter { photo in
            guard !photo.keep else { return false }
            switch self {
            case .unmarked: return photo.isReviewed || includingUnreviewed
            case .ratedAtMost(let threshold):
                return photo.rating.map { $0 >= 1 && $0 <= min(threshold, 5) } ?? false
            }
        }
    }
}

public enum PhotoFilter: Hashable, Sendable {
    case all, unreviewed, reviewed, kept, rated, unrated
    case ratingRange(ClosedRange<Int>)
    case tag(UUID)

    public func includes(_ photo: Photo) -> Bool {
        includes(photo, tagIDs: [])
    }

    public func includes(_ photo: Photo, tagIDs: Set<UUID>) -> Bool {
        switch self {
        case .all: return true
        case .unreviewed: return !photo.isReviewed
        case .reviewed: return photo.isReviewed
        case .kept: return photo.keep
        case .rated: return photo.rating != nil
        case .unrated: return photo.rating == nil
        case .ratingRange(let range): return photo.rating.map(range.contains) ?? false
        case .tag(let id): return tagIDs.contains(id)
        }
    }
}

public struct SelectionCleanupChallenge: Sendable {
    public static let minimumThreshold = 2

    public let left: Int
    public let right: Int
    private let threshold: Int

    public init?(photoCount: Int, enabled: Bool, threshold: Int) {
        let threshold = max(Self.minimumThreshold, threshold)
        guard enabled, photoCount >= threshold else { return nil }
        self.threshold = threshold
        left = Int.random(in: 2...9)
        right = Int.random(in: 2...9)
    }

    public func isRequired(forPhotoCount count: Int) -> Bool {
        count >= threshold
    }

    public func accepts(_ answer: String) -> Bool {
        Int(answer.trimmingCharacters(in: .whitespacesAndNewlines)) == left + right
    }
}

public struct PhotoStorageSummary: Sendable {
    public private(set) var count = 0
    public private(set) var bytes: Decimal = 0
    public private(set) var unknownSizeCount = 0

    public init(photos: [Photo] = [], including ids: Set<URL>? = nil) {
        for photo in photos where ids?.contains(photo.id) ?? true {
            count += 1
            if let size = photo.byteCount {
                bytes += Decimal(size)
            } else {
                unknownSizeCount += 1
            }
        }
    }

    public mutating func add(_ other: Self) {
        count += other.count
        bytes += other.bytes
        unknownSizeCount += other.unknownSizeCount
    }
}

public enum PhotoFolder {
    public struct Listing: Sendable {
        public let photos: [Photo]
        public let hasSubfolders: Bool
    }

    public static func load(_ folder: URL, includingSubfolders: Bool = false) throws -> [Photo] {
        try listing(folder, includingSubfolders: includingSubfolders).photos
    }

    public static func listing(_ folder: URL, includingSubfolders: Bool = false) throws -> Listing {
        struct DirectoryIdentity: Hashable {
            let volume: AnyHashable
            let file: AnyHashable
        }
        let identityKeys: Set<URLResourceKey> = [.fileResourceIdentifierKey, .volumeIdentifierKey, .isSymbolicLinkKey]
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .contentTypeKey, .isDirectoryKey, .isPackageKey]
        let propertyKeys = Array(keys)
        var pending = [folder]
        var visited: Set<DirectoryIdentity> = []
        var photos: [Photo] = []
        var hasSubfolders = false
        while var directory = pending.popLast() {
            if includingSubfolders {
                directory.removeAllCachedResourceValues()
                let values = try directory.resourceValues(forKeys: identityKeys)
                if directory != folder && values.isSymbolicLink == true { continue }
                if let volume = values.volumeIdentifier as? AnyHashable,
                   let file = values.fileResourceIdentifier as? AnyHashable,
                   !visited.insert(DirectoryIdentity(volume: volume, file: file)).inserted { continue }
            }
            let entries = try FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: propertyKeys, options: .skipsHiddenFiles
            )
            for url in entries {
                let values = try url.resourceValues(forKeys: keys)
                guard values.isSymbolicLink != true else { continue }
                if values.isDirectory == true, values.isPackage != true {
                    hasSubfolders = true
                    if includingSubfolders { pending.append(url) }
                } else if values.isRegularFile == true, values.contentType?.conforms(to: .image) == true {
                    photos.append(try Photo(url: url))
                }
            }
        }
        return Listing(photos: photos.sorted(by: namePrecedes), hasSubfolders: hasSubfolders)
    }

    public static func namePrecedes(_ first: Photo, _ second: Photo) -> Bool {
        let order = first.name.localizedStandardCompare(second.name)
        return order == .orderedSame ? first.url.path < second.url.path : order == .orderedAscending
    }

    public static func relativePath(of url: URL, in folder: URL) -> String? {
        let path = url.standardizedFileURL.pathComponents
        let root = folder.standardizedFileURL.pathComponents
        guard path.count > root.count, path.starts(with: root) else { return nil }
        return path.dropFirst(root.count).joined(separator: "/")
    }

    public static func hasSameFiles(_ first: [Photo], as second: [Photo]) -> Bool {
        first.elementsEqual(second) { $0.id == $1.id && $0.fileVersion == $1.fileVersion }
    }

    public static func updates(from loaded: [Photo], preserving previousPhotos: [Photo]) -> [Photo]? {
        guard !hasSameFiles(loaded, as: previousPhotos) else { return nil }
        let previousByURL = Dictionary(previousPhotos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return loaded.map { $0.preservingReview(from: previousByURL[$0.id]) }
    }
}
