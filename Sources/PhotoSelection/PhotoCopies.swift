import Foundation

public struct PhotoCopies: Sendable {
    public private(set) var copies: [Photo] = []
    public private(set) var sources: [Photo] = []
    public private(set) var failures: [String] = []
    public private(set) var replacements: [URL: URL] = [:]

    public static func export(_ photos: [Photo], to folder: URL) throws -> Self {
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
                try manager.copyItem(at: photo.url, to: temporary)
                try photo.verifyUnchanged()
                let ext = photo.url.pathExtension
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

    public static func compress(_ photos: [Photo], using preset: PhotoResize.Preset, keepingOriginals: Bool = true) -> Self {
        compress(photos, using: preset, keepingOriginals: keepingOriginals, moveToTrash: { try $0.moveToTrash() })
    }

    static func compress(_ photos: [Photo], using preset: PhotoResize.Preset, keepingOriginals: Bool,
                         moveToTrash: (Photo) throws -> Void) -> Self {
        var result = Self()
        for photo in photos {
            do {
                let resized = try PhotoResize(photo: photo).apply(.preset(preset), keepingOriginal: keepingOriginals,
                                                                  moveToTrash: moveToTrash)
                result.copies.append(resized.copy)
                result.sources.append(photo)
                if resized.replacedOriginal { result.replacements[photo.id] = resized.copy.id }
                if let failure = resized.trashFailure {
                    result.failures.append("\(photo.name): копия сохранена, оригинал не перенесён в Корзину. \(failure)")
                }
            } catch {
                result.failures.append("\(photo.name): \(error.localizedDescription)")
            }
        }
        return result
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
