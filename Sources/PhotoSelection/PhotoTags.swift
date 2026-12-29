import Foundation

public struct PhotoTag: Codable, Identifiable, Equatable, Sendable {
    public enum Color: String, Codable, CaseIterable, Identifiable, Sendable {
        case red, orange, yellow, green, blue, purple
        public var id: Self { self }
    }

    public let id: UUID
    public var name: String
    public var color: Color

    public init(name: String, color: Color) {
        id = UUID()
        self.name = name
        self.color = color
    }
}

public struct PhotoTags: Codable, Equatable, Sendable {
    public enum ValidationError: LocalizedError {
        case emptyName
        case duplicateName(String)

        public var errorDescription: String? {
            switch self {
            case .emptyName: "Введите имя для каждого тега."
            case .duplicateName(let name): "Тег «\(name)» уже есть. Имена должны быть разными."
            }
        }
    }

    public private(set) var definitions: [PhotoTag]
    private var assignments: [String: Set<UUID>] = [:]

    public init() { definitions = [] }

    public func ids(for url: URL) -> Set<UUID> { assignments[url.path] ?? [] }

    public func tags(for url: URL) -> [PhotoTag] {
        let ids = ids(for: url)
        return ids.isEmpty ? [] : definitions.filter { ids.contains($0.id) }
    }

    public mutating func updateDefinitions(_ definitions: [PhotoTag]) throws {
        var names: Set<String> = []
        let normalized = try definitions.map { definition in
            var tag = definition
            tag.name = tag.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tag.name.isEmpty else { throw ValidationError.emptyName }
            guard names.insert(tag.name.lowercased()).inserted else { throw ValidationError.duplicateName(tag.name) }
            return tag
        }
        let removed = Set(self.definitions.map(\.id)).subtracting(normalized.map(\.id))
        self.definitions = normalized
        guard !removed.isEmpty else { return }
        for path in Array(assignments.keys) {
            setAssignments((assignments[path] ?? []).subtracting(removed), at: path)
        }
    }

    public mutating func assign(_ tag: UUID, to urls: [URL], adding: Bool) {
        guard definitions.contains(where: { $0.id == tag }) else { return }
        for url in urls {
            var ids = ids(for: url)
            if adding { ids.insert(tag) }
            else { ids.remove(tag) }
            setAssignments(ids, at: url.path)
        }
    }

    public mutating func remap(_ replacements: [URL: URL], removing unmapped: Set<URL> = []) {
        let previous = assignments
        for source in unmapped { assignments.removeValue(forKey: source.path) }
        for source in replacements.keys { assignments.removeValue(forKey: source.path) }
        for (source, destination) in replacements {
            setAssignments(previous[source.path] ?? [], at: destination.path)
        }
    }

    public mutating func copyAssignments(from source: URL, to destination: URL) {
        setAssignments(ids(for: destination).union(ids(for: source)), at: destination.path)
    }

    private mutating func setAssignments(_ ids: Set<UUID>, at path: String) {
        assignments[path] = ids.isEmpty ? nil : ids
    }
}

public struct PhotoTagsStore: Sendable {
    private let directory: URL
    private var file: URL { directory.appendingPathComponent("PhotoTags.json", isDirectory: false) }

    public init(directory: URL) { self.directory = directory }

    public func load() throws -> PhotoTags? {
        do {
            return try JSONDecoder().decode(PhotoTags.self, from: Data(contentsOf: file))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    public func save(_ tags: PhotoTags) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(tags).write(to: file, options: .atomic)
    }

    public func reset() throws {
        do {
            try FileManager.default.removeItem(at: file)
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            return
        }
    }
}
