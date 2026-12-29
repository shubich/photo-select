import Foundation

enum PhotoFilename {
    static func make(stem: String, suffix: String, extensionSuffix: String) -> String? {
        guard !stem.isEmpty else { return nil }
        var remaining = 255 - suffix.utf8.count - extensionSuffix.utf8.count
        if stem.utf8.count <= remaining { return stem + suffix + extensionSuffix }
        let prefix = stem.prefix { character in
            remaining -= String(character).utf8.count
            return remaining >= 0
        }
        guard !prefix.isEmpty else { return nil }
        return prefix + suffix + extensionSuffix
    }

    static func key(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping
            .folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
    }

    static func publishCopy(_ temporary: URL, in folder: URL, stem: String, extensionSuffix: String,
                            occupied: inout Set<String>, manager: FileManager) throws -> Photo {
        var number = 1
        while let name = make(stem: stem, suffix: number == 1 ? "" : "_\(number)",
                              extensionSuffix: extensionSuffix) {
            number += 1
            guard occupied.insert(key(name)).inserted else { continue }
            let target = folder.appendingPathComponent(name, isDirectory: false)
            do {
                try manager.moveItem(at: temporary, to: target)
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                continue
            }
            return try Photo(url: target)
        }
        throw CopyError.nameUnavailable
    }

    private enum CopyError: LocalizedError {
        case nameUnavailable

        var errorDescription: String? { "Не удалось подобрать имя для копии." }
    }
}
