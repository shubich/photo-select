import Foundation

public struct PhotoCopies: Sendable {
    public private(set) var copies: [Photo] = []
    public private(set) var sources: [Photo] = []
    public private(set) var failures: [String] = []

    public static func export(_ photos: [Photo], to folder: URL) throws -> Self {
        try export(photos, to: folder, options: PhotoExportOptions())
    }

    package static func export(_ photos: [Photo], to folder: URL, options: PhotoExportOptions) throws -> Self {
        try options.validate()
        let destination = folder.resolvingSymlinksInPath().standardizedFileURL.path
        guard !photos.contains(where: {
            $0.url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path == destination
        }) else { throw ExportError.originalFolder }

        let manager = FileManager.default
        var occupied = Set(try manager.contentsOfDirectory(atPath: folder.path).map(PhotoFilename.key))
        var result = Self()
        let staging = folder.appendingPathComponent(".photoselect-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: staging, withIntermediateDirectories: false)
        for (index, photo) in photos.enumerated() {
            let temporary = staging.appendingPathComponent(String(index))
            result.addCopy(of: photo) {
                try photo.verifyUnchanged()
                let ext: String
                if options.copiesOriginal {
                    try manager.copyItem(at: photo.url, to: temporary)
                    ext = photo.url.pathExtension
                } else {
                    ext = try autoreleasepool { try PhotoExportEncoding.write(photo, to: temporary, options: options) }
                }
                try photo.verifyUnchanged()
                return try PhotoFilename.publishCopy(temporary, in: folder,
                                                      stem: photo.url.deletingPathExtension().lastPathComponent,
                                                      extensionSuffix: ext.isEmpty ? "" : ".\(ext)",
                                                      occupied: &occupied, manager: manager)
            }
        }
        do {
            try manager.removeItem(at: staging)
        } catch {
            result.failures.append("Не удалось убрать временную папку: \(error.localizedDescription)")
        }
        return result
    }

    public static func compress(_ photos: [Photo], using preset: PhotoResize.Preset) -> Self {
        var result = Self()
        for photo in photos {
            result.addCopy(of: photo) {
                try PhotoResize(photo: photo).makeCopy(.preset(preset))
            }
        }
        return result
    }

    package static func resize(_ resize: PhotoResize, using options: PhotoResize.Options,
                               requiresSavings: Bool) throws -> Self {
        var result = Self()
        result.copies = [try resize.makeCopy(options, requiresSavings: requiresSavings)]
        result.sources = [resize.photo]
        return result
    }

    public var replacementBatches: [TrashBatch] {
        zip(sources, copies).map { TrashBatch(photos: [$0], retained: [$1]) }
    }

    private mutating func addCopy(of photo: Photo, using makeCopy: () throws -> Photo) {
        do {
            copies.append(try makeCopy())
            sources.append(photo)
        } catch {
            failures.append("\(photo.name): \(error.localizedDescription)")
        }
    }

    private enum ExportError: LocalizedError {
        case originalFolder

        var errorDescription: String? { "Выберите папку, отличную от папки с исходными снимками." }
    }
}
