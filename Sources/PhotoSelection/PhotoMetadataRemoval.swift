import Foundation
import OSLog
import UniformTypeIdentifiers

package enum PhotoMetadataRemoval {
    package static func supports(_ photo: Photo) -> Bool {
        UTType(filenameExtension: photo.url.pathExtension.lowercased())
            .map(PhotoExportEncoding.originalTypes.contains) ?? false
    }

    package static func apply(_ photos: [Photo]) -> (updated: [URL: Photo], failures: [String]) {
        var updated: [URL: Photo] = [:]
        var failures: [String] = []
        for photo in photos {
            do {
                updated[photo.id] = try autoreleasepool { try remove(from: photo) }
            } catch {
                failures.append("\(photo.name): \(error.localizedDescription)")
            }
        }
        return (updated, failures)
    }

    private static func remove(from photo: Photo) throws -> Photo {
        guard supports(photo) else { throw PhotoExportEncoding.Failure.unsupported }
        try photo.verifyUnchanged()
        let manager = FileManager.default
        let staging = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                      appropriateFor: photo.url, create: true)
        defer {
            do {
                try manager.removeItem(at: staging)
            } catch {
                Logger(subsystem: "local.photoselect.app", category: "MetadataRemoval")
                    .error("Could not remove the image replacement directory: \(error.localizedDescription)")
            }
        }
        let replacement = staging.appendingPathComponent(photo.name)
        let suffix = try PhotoExportEncoding.write(photo, to: replacement, options: .init(includesMetadata: false))
        // An in-place operation must not leave the real format mismatched with the original name.
        let originalType = UTType(filenameExtension: photo.url.pathExtension.lowercased())
        let encodedType = UTType(filenameExtension: suffix.lowercased())
        if encodedType != originalType && !(encodedType == .heic && originalType == .heif) {
            throw PhotoExportEncoding.Failure.unsupported
        }
        try photo.verifyUnchanged()
        _ = try manager.replaceItemAt(photo.url, withItemAt: replacement)
        return try Photo(url: photo.url, original: photo, stamp: Photo.FileStamp(url: photo.url))
    }
}
