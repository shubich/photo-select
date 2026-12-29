import Foundation
import ImageIO
import UniformTypeIdentifiers
import zlib

public struct SuspectPhoto: Identifiable, Sendable {
    public let photo: Photo
    public let reason: String
    public var id: URL { photo.id }
}

public struct IntegrityResult: Sendable {
    public let suspects: [SuspectPhoto]
    public let skipped: [String]

    public func selectedForTrash(_ ids: Set<URL>) -> [Photo] {
        suspects.filter { ids.contains($0.id) && !$0.photo.keep }.map(\.photo)
    }
}

public enum PhotoIntegrity {
    public static func scan(_ photos: [Photo]) throws -> IntegrityResult {
        let supported = Set(CGImageSourceCopyTypeIdentifiers() as? [String] ?? [])
        var suspects: [SuspectPhoto] = []
        var skipped: [String] = []
        for photo in photos {
            try Task.checkCancellation()
            do {
                try photo.verifyUnchanged()
                let issue = try autoreleasepool { try inspect(photo.url, supported: supported) }
                try photo.verifyUnchanged()
                switch issue {
                case .none: break
                case .suspect(let reason): suspects.append(SuspectPhoto(photo: photo, reason: reason))
                case .skipped(let reason): skipped.append("\(photo.name): \(reason)")
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                skipped.append("\(photo.name): \(error.localizedDescription)")
            }
        }
        return IntegrityResult(suspects: suspects, skipped: skipped)
    }

    private enum Issue {
        case none
        case suspect(String)
        case skipped(String)
    }

    private static func inspect(_ url: URL, supported: Set<String>) throws -> Issue {
        let file = try FileHandle(forReadingFrom: url)
        let issue = try inspect(url, file: file, supported: supported)
        try file.close()
        return issue
    }

    private static func inspect(_ url: URL, file: FileHandle, supported: Set<String>) throws -> Issue {
        let firstByte = try file.read(upToCount: 1)
        if firstByte?.isEmpty != false { return .suspect("Файл пустой.") }

        let invalidHeader = "Не удалось распознать заголовок изображения."
        let unsupported = "Формат не удалось проверить средствами macOS."
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
              let type = CGImageSourceGetType(source) else {
            let declared = UTType(filenameExtension: url.pathExtension)
            return declared.map { supported.contains($0.identifier) } == true
                ? .suspect(invalidHeader) : .skipped(unsupported)
        }
        let identifier = type as String
        guard supported.contains(identifier) else { return .skipped(unsupported) }
        if let reason = statusIssue(CGImageSourceGetStatus(source)) { return .suspect(reason) }

        // ImageIO can return a partial image with a "complete" status.
        if identifier == UTType.jpeg.identifier || identifier == UTType.png.identifier {
            let size = try file.seekToEnd()
            guard size <= 128 * 1024 * 1024 else {
                return .skipped("Файл больше 128 МиБ; проверка структуры пропущена.")
            }
            try file.seek(toOffset: 0)
            guard let data = try file.read(upToCount: Int(size)), data.count == size else {
                return .skipped("Не удалось прочитать файл целиком.")
            }
            if identifier == UTType.jpeg.identifier {
                guard try hasJPEGEnd(data) else { return .suspect("Структура JPEG повреждена или конец изображения отсутствует.") }
            } else if let reason = try pngIssue(data) {
                return .suspect(reason)
            }
        }

        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return .suspect("В файле не найдено ни одного кадра.") }
        for index in 0..<count {
            try Task.checkCancellation()
            let issue = autoreleasepool { inspectFrame(source, at: index) }
            switch issue {
            case .none: continue
            case .suspect(let reason): return .suspect("Кадр \(index + 1): \(reason)")
            case .skipped(let reason): return .skipped("Кадр \(index + 1): \(reason)")
            }
        }
        return .none
    }

    private static func hasJPEGEnd(_ data: Data) throws -> Bool {
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            guard let base = bytes.baseAddress, bytes.count >= 4, bytes[0] == 0xff, bytes[1] == 0xd8 else {
                return false
            }
            var index = 2
            var inScan = false
            var sawScan = false
            while index < bytes.count {
                try Task.checkCancellation()
                if inScan {
                    guard let next = memchr(base + index, 0xff, bytes.count - index) else { return false }
                    index = base.distance(to: next.assumingMemoryBound(to: UInt8.self))
                } else if bytes[index] != 0xff {
                    return false
                }
                while index < bytes.count && bytes[index] == 0xff { index += 1 }
                guard index < bytes.count else { return false }
                let marker = bytes[index]
                index += 1
                switch marker {
                case 0xd9: return sawScan
                case 0x00, 0xd0...0xd7:
                    if !inScan { return false }
                    continue
                case 0x01: continue
                case 0xd8: return false
                default: break
                }
                guard bytes.count - index >= 2 else { return false }
                let length = Int(bytes[index]) * 256 + Int(bytes[index + 1])
                guard length >= 2, length <= bytes.count - index else { return false }
                index += length
                if marker == 0xda {
                    inScan = true
                    sawScan = true
                } else if marker != 0xdc {
                    inScan = false
                }
            }
            return false
        }
    }

    private static func pngIssue(_ data: Data) throws -> String? {
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            guard let base = bytes.baseAddress else { return "Файл PNG пустой." }
            func readWord(_ offset: Int) -> UInt32 {
                bytes[offset..<offset + 4].reduce(0) { ($0 << 8) | UInt32($1) }
            }
            let truncated = "Данные PNG обрываются до конца изображения."
            var offset = 8
            while bytes.count - offset >= 12 {
                try Task.checkCancellation()
                let length = Int(readWord(offset))
                guard length <= bytes.count - offset - 12 else { return truncated }
                let type = readWord(offset + 4)
                let expected = readWord(offset + 8 + length)
                let actual = crc32(0, base + offset + 4, UInt32(length + 4))
                guard actual == expected else { return "Контрольная сумма блока PNG не совпадает." }
                if type == 0x49454e44 { // IEND
                    return length == 0 ? nil : "Некорректный завершающий блок PNG."
                }
                offset += length + 12
            }
            return truncated
        }
    }

    private static func inspectFrame(_ source: CGImageSource, at index: Int) -> Issue {
        if let reason = statusIssue(CGImageSourceGetStatusAtIndex(source, index)) { return .suspect(reason) }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        guard let width = properties?[kCGImagePropertyPixelWidth] as? Int, width > 0,
              let height = properties?[kCGImagePropertyPixelHeight] as? Int, height > 0 else {
            return .skipped("Не удалось определить размер для безопасного декодирования.")
        }
        guard height <= 64_000_000 / width else {
            return .skipped("Изображение больше 64 Мп; полная проверка пропущена.")
        }
        // A thumbnail or metadata read can succeed even when decoding the actual frame fails.
        let options = [
            kCGImageSourceShouldCache: true,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary
        guard CGImageSourceCreateImageAtIndex(source, index, options) != nil else {
            return .suspect("Не удалось декодировать изображение.")
        }
        if let reason = statusIssue(CGImageSourceGetStatusAtIndex(source, index)) { return .suspect(reason) }
        return .none
    }

    private static func statusIssue(_ status: CGImageSourceStatus) -> String? {
        switch status {
        case .statusComplete: return nil
        case .statusUnexpectedEOF, .statusIncomplete: return "Данные изображения обрываются."
        case .statusReadingHeader, .statusUnknownType: return "Не удалось прочитать заголовок изображения."
        case .statusInvalidData: return "В изображении обнаружены некорректные данные."
        @unknown default: return "Не удалось проверить целостность изображения."
        }
    }
}
