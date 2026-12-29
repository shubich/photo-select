import CryptoKit
import Foundation

public struct PhotoFolderProgress: Codable, Equatable, Sendable {
    private struct Entry: Codable, Equatable, Sendable {
        let stamp: Photo.FileStamp
        let keep: Bool
        let rating: Int?
        let reviewed: Bool
    }

    private struct Cursor: Codable, Equatable, Sendable {
        let name: String
        let stamp: Photo.FileStamp
        let showsPreview: Bool
    }

    private let entries: [String: Entry]
    private let cursor: Cursor?
    public let eventGrouping: PhotoEventGrouping?

    public init(photos: [Photo], selection: URL?, showsPreview: Bool,
                eventGrouping: PhotoEventGrouping = PhotoEventGrouping(), folder: URL? = nil,
                preservingSubfoldersFrom previous: Self? = nil) {
        var entries = previous?.entries.filter { $0.key.contains("/") } ?? [:]
        var cursor: Cursor?
        for photo in photos {
            let path = folder.flatMap { PhotoFolder.relativePath(of: photo.url, in: $0) } ?? photo.name
            if photo.keep || photo.rating != nil || photo.isReviewed {
                entries[path] = Entry(stamp: photo.stamp, keep: photo.keep,
                                      rating: photo.rating, reviewed: photo.isReviewed)
            }
            if photo.id == selection {
                cursor = Cursor(name: path, stamp: photo.stamp, showsPreview: showsPreview)
            }
        }
        self.entries = entries
        self.cursor = cursor
        self.eventGrouping = eventGrouping == PhotoEventGrouping() ? nil : eventGrouping
    }

    public func restoring(_ photos: [Photo], in folder: URL? = nil) -> (photos: [Photo], selection: URL?, showsPreview: Bool) {
        var selection: URL?
        let restored = photos.map { photo in
            let path = folder.flatMap { PhotoFolder.relativePath(of: photo.url, in: $0) } ?? photo.name
            if let cursor, cursor.name == path, cursor.stamp == photo.stamp { selection = photo.id }
            guard let entry = entries[path], entry.stamp == photo.stamp else { return photo }
            var updated = photo
            updated.keep = entry.keep
            updated.rating = entry.rating
            updated.isReviewed = entry.reviewed
            return updated
        }
        return (restored, selection, selection != nil && cursor?.showsPreview == true)
    }
}

public struct PhotoProgressStore: Sendable {
    private let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public func load(for folder: URL) throws -> PhotoFolderProgress? {
        do {
            let data = try Data(contentsOf: file(for: folder))
            return try JSONDecoder().decode(PhotoFolderProgress.self, from: data)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    public func save(_ progress: PhotoFolderProgress, for folder: URL) throws {
        let data = try JSONEncoder().encode(progress)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: file(for: folder), options: .atomic)
    }

    public func reset() throws {
        do {
            try FileManager.default.removeItem(at: directory)
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            return
        }
    }

    private func file(for folder: URL) -> URL {
        let path = folder.resolvingSymlinksInPath().standardizedFileURL.path
        let identifier = SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(identifier).appendingPathExtension("json")
    }
}
