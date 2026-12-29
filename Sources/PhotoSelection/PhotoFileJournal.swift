import Foundation

public struct PhotoFileMove: Codable, Identifiable, Sendable {
    public var id: URL { original }
    public let original: URL
    public let destination: URL?
    private let stamp: Photo.FileStamp?
    public private(set) var restored = false
    public private(set) var failure: String?
    public var canAttemptRestore: Bool { !restored && stamp != nil }

    init(original: URL, renamed: Photo) {
        self.original = original
        destination = renamed.url
        stamp = renamed.stamp
    }

    init(original: URL, destination: URL?) {
        self.original = original
        self.destination = destination
        if let destination {
            do {
                stamp = try Photo.FileStamp(url: destination)
            } catch {
                stamp = nil
                failure = "Не удалось проверить перемещённый файл: \(error.localizedDescription)"
            }
        } else {
            stamp = nil
            failure = "macOS не вернула путь перемещённого файла."
        }
    }

    public func matchesDestination(_ photo: Photo) -> Bool {
        photo.url == destination && photo.stamp == stamp
    }

    fileprivate mutating func restore() {
        guard !restored, let destination, let stamp else { return }
        do {
            guard try Photo.FileStamp(url: destination) == stamp else {
                failure = "Файл по новому пути был изменён или заменён."
                return
            }
            try Photo.moveWithoutReplacing(from: destination, to: original)
            restored = true
            failure = nil
        } catch let error as POSIXError where error.code == .EEXIST {
            failure = "Исходный путь занят."
        } catch let error as CocoaError where error.code == .fileWriteFileExists {
            failure = "Исходный путь занят."
        } catch {
            failure = error.localizedDescription
        }
    }
}

public struct PhotoFileJournal: Codable, Sendable {
    public enum Operation: String, Codable, Sendable {
        case rename, trash, moveToFolder
    }

    public let operation: Operation
    public let date: Date
    public private(set) var moves: [PhotoFileMove]

    public init?(operation: Operation, moves: [PhotoFileMove]) {
        guard !moves.isEmpty else { return nil }
        self.operation = operation
        date = Date()
        self.moves = moves
    }

    public mutating func restore() -> [PhotoFileMove] {
        var restored: [PhotoFileMove] = []
        for index in moves.indices where moves[index].canAttemptRestore {
            moves[index].restore()
            if moves[index].restored { restored.append(moves[index]) }
        }
        return restored
    }
}

public struct PhotoFileJournalStore: Sendable {
    private let directory: URL
    private var file: URL { directory.appendingPathComponent("FileJournal.json", isDirectory: false) }

    public init(directory: URL) {
        self.directory = directory
    }

    public func load() throws -> PhotoFileJournal? {
        do {
            return try JSONDecoder().decode(PhotoFileJournal.self, from: Data(contentsOf: file))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    public func save(_ journal: PhotoFileJournal) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(journal).write(to: file, options: .atomic)
    }

    public func reset() throws {
        do {
            try FileManager.default.removeItem(at: file)
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            return
        }
    }
}
