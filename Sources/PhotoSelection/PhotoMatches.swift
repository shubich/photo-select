import CryptoKit
import Foundation

public enum MatchKind: String, Identifiable, Sendable {
    case duplicates, visualDuplicates, similar

    public var id: String { rawValue }
}

public struct PhotoGroup: Identifiable, Sendable {
    public let photos: [Photo]
    public var id: URL { photos[0].id }

    public var protectedIDs: Set<URL> { Set(photos.filter(\.keep).map(\.id)) }

    public func removingMovedPhotos(_ moved: Set<URL>) -> PhotoGroup? {
        let remaining = photos.filter { !moved.contains($0.id) }
        return remaining.count > 1 ? PhotoGroup(photos: remaining) : nil
    }

    public func initialSelection(for kind: MatchKind) -> Set<URL> {
        let protected = protectedIDs
        guard kind == .duplicates, protected.isEmpty else { return protected }
        let preferred = photos.max { ($0.rating ?? 0) < ($1.rating ?? 0) } ?? photos[0]
        return [preferred.id]
    }

    public func cleanup(keeping ids: Set<URL>, for kind: MatchKind) -> TrashBatch? {
        let retained = photos.filter { ids.contains($0.id) || $0.keep }
        guard !retained.isEmpty, retained.count < photos.count,
              kind != .duplicates || retained.count == max(1, protectedIDs.count) else { return nil }
        let retainedIDs = Set(retained.map(\.id))
        return TrashBatch(photos: photos.filter { !retainedIDs.contains($0.id) }, retained: retained)
    }
}

public struct TrashBatch: Sendable {
    public struct Result: Sendable {
        public let moves: [PhotoFileMove]
        public let failures: [String]
        public var moved: Set<URL> { Set(moves.map(\.original)) }
    }

    public let photos: [Photo]
    public let retained: [Photo]

    public init(photos: [Photo], retained: [Photo] = []) {
        self.photos = photos
        self.retained = retained
    }

    public func excludingFavorites(_ paths: Set<String>) -> Self {
        Self(photos: photos.filter { !paths.contains($0.url.path) }, retained: retained)
    }

    public func moveToTrash() -> Result {
        move(to: .trash)
    }

    public func move(to destination: PhotoRemovalDestination) -> Result {
        do {
            for photo in retained { try photo.verifyUnchanged() }
        } catch {
            return Result(moves: [], failures: photos.map {
                "\($0.name): оставляемый файл недоступен или изменился. \(error.localizedDescription)"
            })
        }

        var moves: [PhotoFileMove] = []
        var failures: [String] = []
        for photo in photos {
            do {
                let target = try destination.move(photo)
                moves.append(PhotoFileMove(original: photo.id, destination: target))
            } catch {
                failures.append("\(photo.name): \(error.localizedDescription)")
            }
        }
        return Result(moves: moves, failures: failures)
    }
}

public struct MatchResult: Sendable {
    public let groups: [PhotoGroup]
    public let failures: [String]
}

public enum PhotoMatches {
    public static func scan(_ photos: [Photo], for kind: MatchKind) throws -> MatchResult {
        switch kind {
        case .duplicates:
            let (groups, failures) = try groupByDigest(photos, includesUniqueFiles: false)
            return MatchResult(groups: groups.filter { $0.count > 1 }.map(PhotoGroup.init), failures: failures)
        case .visualDuplicates:
            let (groups, failures) = try groupByDigest(photos, includesUniqueFiles: true)
            return try PhotoVisualMatches.scan(groups, failures: failures)
        case .similar:
            let (groups, failures) = try groupByDigest(photos, includesUniqueFiles: true)
            return try PreparedSimilarSearch(exactGroups: groups, failures: failures).matches(for: SimilarSearchOptions())
        }
    }

    public static func prepareSimilarSearch(_ photos: [Photo]) throws -> SimilarPhotoSearch {
        let (groups, failures) = try groupByDigest(photos, includesUniqueFiles: true)
        return try SimilarPhotoSearch(exactGroups: groups, failures: failures)
    }

    private static func groupByDigest(_ photos: [Photo], includesUniqueFiles: Bool) throws -> ([[Photo]], [String]) {
        var groupedByDigest: [[Photo]] = []
        var digestIndices: [SHA256.Digest: Int] = [:]
        var failures: [String] = []
        let sizeCounts = photos.reduce(into: [UInt64: Int]()) { counts, photo in
            if let size = photo.byteCount { counts[size, default: 0] += 1 }
        }
        for photo in photos {
            try Task.checkCancellation()
            do {
                try photo.verifyUnchanged()
                if let size = photo.byteCount, sizeCounts[size] == 1 {
                    if includesUniqueFiles { groupedByDigest.append([photo]) }
                    continue
                }
                let digest = try fileDigest(photo.url)
                try photo.verifyUnchanged()
                if let index = digestIndices[digest] {
                    groupedByDigest[index].append(photo)
                } else {
                    digestIndices[digest] = groupedByDigest.count
                    groupedByDigest.append([photo])
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failures.append("\(photo.name): \(error.localizedDescription)")
            }
        }

        return (groupedByDigest, failures)
    }

    private static func fileDigest(_ url: URL) throws -> SHA256.Digest {
        let file = try FileHandle(forReadingFrom: url)
        var hash = SHA256()
        while let data = try file.read(upToCount: 1024 * 1024), !data.isEmpty {
            try Task.checkCancellation()
            hash.update(data: data)
        }
        try file.close()
        return hash.finalize()
    }
}
