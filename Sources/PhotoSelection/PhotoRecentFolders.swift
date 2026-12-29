public struct PhotoRecentFolders {
    private static let limit = 10
    public private(set) var paths: [String]

    public init(paths: [String] = []) {
        self.paths = Array(paths.prefix(Self.limit))
    }

    public mutating func record(_ path: String) {
        remove(path)
        paths.insert(path, at: 0)
        if paths.count > Self.limit { paths.removeLast() }
    }

    public mutating func remove(_ path: String) {
        paths.removeAll { $0 == path }
    }
}
