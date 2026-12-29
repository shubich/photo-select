import Foundation

public enum PhotoRemovalDestination: Sendable {
    case trash
    case folder(URL)

    func move(_ photo: Photo, using manager: FileManager = .default) throws -> URL? {
        switch self {
        case .trash:
            return try photo.moveToTrash(using: manager)
        case .folder(let folder):
            let sourceFolder = photo.url.deletingLastPathComponent().resolvingSymlinksInPath()
            let targetFolder = folder.resolvingSymlinksInPath()
            let keys: Set<URLResourceKey> = [.isDirectoryKey, .fileResourceIdentifierKey]
            let source = try sourceFolder.resourceValues(forKeys: keys)
            let target = try targetFolder.resourceValues(forKeys: keys)
            guard target.isDirectory == true else { throw MoveError.notDirectory }
            if sourceFolder.path == targetFolder.path {
                throw MoveError.sameDirectory
            }
            if let sourceID = source.fileResourceIdentifier as? NSObject, sourceID.isEqual(target.fileResourceIdentifier) {
                throw MoveError.sameDirectory
            }

            let ext = photo.url.pathExtension
            let extensionSuffix = ext.isEmpty ? "" : ".\(ext)"
            let stem = photo.url.deletingPathExtension().lastPathComponent
            var name = photo.name
            var number = 2
            while true {
                try photo.verifyUnchanged(using: manager)
                do {
                    let targetURL = targetFolder.appendingPathComponent(name, isDirectory: false)
                    try manager.moveItem(at: photo.url, to: targetURL)
                    return targetURL
                } catch let error as CocoaError where error.code == .fileWriteFileExists {
                    guard let nextName = PhotoFilename.make(stem: stem, suffix: "_\(number)", extensionSuffix: extensionSuffix) else {
                        throw MoveError.nameUnavailable
                    }
                    name = nextName
                    number += 1
                }
            }
        }
    }

    private enum MoveError: LocalizedError {
        case notDirectory, sameDirectory, nameUnavailable

        var errorDescription: String? {
            switch self {
            case .notDirectory: "Место назначения не является папкой."
            case .sameDirectory: "Выберите папку, отличную от папки исходных снимков."
            case .nameUnavailable: "Не удалось подобрать свободное имя для снимка."
            }
        }
    }
}
