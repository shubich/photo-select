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
}
