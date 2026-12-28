import Foundation
import UniformTypeIdentifiers

public struct Photo: Identifiable, Sendable {
    public var id: URL { url }
    public let url: URL
    public var name: String { url.lastPathComponent }
    public var keep = false
    public var rating: Int?
    private let stamp: FileStamp
    public var byteCount: UInt64? { stamp.size }

    init(url: URL) throws {
        self.url = url
        self.stamp = try FileStamp(url: url)
    }

    public func moveToTrash(using fileManager: FileManager = .default) throws {
        try verifyUnchanged(using: fileManager)
        try fileManager.trashItem(at: url, resultingItemURL: nil)
    }

    public func verifyUnchanged(using fileManager: FileManager = .default) throws {
        guard try FileStamp(url: url, manager: fileManager) == stamp else {
            throw FileError.changed
        }
    }

    private enum FileError: LocalizedError {
        case notRegularFile, changed

        var errorDescription: String? {
            switch self {
            case .notRegularFile: return "Это не обычный файл."
            case .changed: return "Файл изменился после открытия папки."
            }
        }
    }

    private struct FileStamp: Equatable, Sendable {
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

    public func candidates(in photos: [Photo]) -> [Photo] {
        photos.filter { photo in
            guard !photo.keep else { return false }
            switch self {
            case .unmarked: return true
            case .ratedAtMost(let threshold):
                return photo.rating.map { $0 >= 1 && $0 <= min(threshold, 5) } ?? false
            }
        }
    }
}

public enum PhotoFolder {
    public static func load(_ folder: URL) throws -> [Photo] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .contentTypeKey]
        return try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles
        ).compactMap { url -> Photo? in
            let values = try url.resourceValues(forKeys: keys)
            guard values.isRegularFile == true, values.isSymbolicLink != true,
                  values.contentType?.conforms(to: .image) == true else { return nil }
            return try Photo(url: url)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
