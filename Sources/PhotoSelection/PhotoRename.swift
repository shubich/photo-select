import Foundation
import ImageIO

public enum PhotoNamePart: CaseIterable, Hashable, Sendable {
    case date, camera, text, originalName, sequence
}

public struct PhotoRenameFolder: Sendable {
    private struct Item: Sendable {
        let photo: Photo
        let date: String?
        let camera: String?
    }

    private let items: [Item]
    private let occupiedNames: Set<String>

    public init(folder: URL, photos: [Photo]) throws {
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        occupiedNames = Set((names + photos.map(\.name)).map(Self.nameKey))
        let dateFormat = Date.ISO8601FormatStyle(timeZone: .gmt)
            .year().month().day().dateSeparator(.dash)
        items = try photos.map { photo in
            try Task.checkCancellation()
            guard let source = CGImageSourceCreateWithURL(photo.url as CFURL, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(
                    source, CGImageSourceGetPrimaryImageIndex(source), nil
                  ) as? [String: Any] else {
                return Item(photo: photo, date: nil, camera: nil)
            }
            return Item(photo: photo,
                        date: PhotoMetadata.captureDate(in: properties).map { $0.formatted(dateFormat) },
                        camera: PhotoMetadata.cameraModel(in: properties))
        }
    }

    public func plan(parts: [PhotoNamePart], text: String) -> PhotoRenamePlan {
        // Keep current names reserved even if their owners will move, so writes never depend on another rename succeeding.
        var occupied = occupiedNames
        var nextSuffix: [String: Int] = [:]
        let sequenceWidth = max(3, String(items.count).count)
        let customText = Self.cleanPart(text)
        let entries = items.enumerated().map { index, item in
            let photo = item.photo
            let ext = photo.url.pathExtension
            let extensionSuffix = ext.isEmpty ? "" : ".\(ext)"
            let stem = parts.compactMap { part -> String? in
                switch part {
                case .date: return item.date
                case .camera: return item.camera.flatMap(Self.cleanPart)
                case .text: return customText
                case .originalName: return Self.cleanPart(photo.url.deletingPathExtension().lastPathComponent)
                case .sequence:
                    let number = String(index + 1)
                    return String(repeating: "0", count: sequenceWidth - number.count) + number
                }
            }.joined(separator: "_")
            let newName = Self.availableName(stem: stem, extensionSuffix: extensionSuffix, original: photo.name,
                                             occupied: &occupied, nextSuffix: &nextSuffix)
            return PhotoRenamePlan.Entry(photo: photo, newName: newName)
        }
        return PhotoRenamePlan(entries: entries)
    }

    private static func availableName(stem: String, extensionSuffix: String, original: String,
                                      occupied: inout Set<String>, nextSuffix: inout [String: Int]) -> String? {
        guard let base = filename(stem: stem, suffix: "", extensionSuffix: extensionSuffix) else { return nil }
        if base == original { return nil }
        let key = nameKey(base)
        if occupied.insert(key).inserted { return base }

        let originalStem = original.dropLast(extensionSuffix.count)
        if let underscore = originalStem.lastIndex(of: "_"),
           let number = Int(originalStem[originalStem.index(after: underscore)...]), number >= 2,
           filename(stem: stem, suffix: "_\(number)", extensionSuffix: extensionSuffix) == original {
            return nil
        }

        var number = nextSuffix[key] ?? 2
        while let candidate = filename(stem: stem, suffix: "_\(number)", extensionSuffix: extensionSuffix) {
            number += 1
            if occupied.insert(nameKey(candidate)).inserted {
                nextSuffix[key] = number
                return candidate
            }
        }
        return nil
    }

    private static func filename(stem: String, suffix: String, extensionSuffix: String) -> String? {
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

    private static func cleanPart(_ value: String) -> String? {
        let unsafe = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/:\\"))
        let trimmed = value.components(separatedBy: unsafe).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
            .precomposedStringWithCanonicalMapping
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func nameKey(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping
            .folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
    }
}

public struct PhotoRenamePlan: Sendable {
    public struct Entry: Identifiable, Sendable {
        public var id: URL { photo.id }
        public let photo: Photo
        public let newName: String?
    }

    public struct Result: Sendable {
        public let renamed: [URL: Photo]
        public let failures: [String]
    }

    public let entries: [Entry]

    public func apply() -> Result {
        var renamed: [URL: Photo] = [:]
        var failures: [String] = []
        for entry in entries {
            guard let name = entry.newName else { continue }
            do {
                renamed[entry.id] = try entry.photo.renamed(to: name)
            } catch {
                failures.append("«\(entry.photo.name)» → «\(name)»: \(error.localizedDescription)")
            }
        }
        return Result(renamed: renamed, failures: failures)
    }
}
