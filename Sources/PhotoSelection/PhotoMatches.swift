import CryptoKit
import Foundation
import ImageIO
import Vision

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
                    if kind != .duplicates { groupedByDigest.append([photo]) }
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

        if kind == .duplicates {
            return MatchResult(groups: groupedByDigest.filter { $0.count > 1 }.map(PhotoGroup.init), failures: failures)
        }
        if kind == .visualDuplicates {
            return try PhotoVisualMatches.scan(groupedByDigest, failures: failures)
        }

        var clusters: [Cluster] = []
        for copies in groupedByDigest {
            try Task.checkCancellation()
            let photo = copies[0]
            do {
                try photo.verifyUnchanged()
                let feature = try autoreleasepool { try featurePrint(photo.url) }
                try photo.verifyUnchanged()
                var best: (index: Int, distance: Float)?
                // Compare with each group's first frame to avoid merging by chains of weak matches.
                for index in clusters.indices {
                    if index.isMultiple(of: 128) { try Task.checkCancellation() }
                    var distance: Float = 0
                    try feature.computeDistance(&distance, to: clusters[index].anchor)
                    if distance <= 8, best.map({ distance < $0.distance }) ?? true {
                        best = (index, distance)
                    }
                }
                if let best {
                    clusters[best.index].photos.append(contentsOf: copies)
                    clusters[best.index].distinctFiles += 1
                } else {
                    clusters.append(Cluster(anchor: feature, photos: copies))
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failures.append(contentsOf: copies.map { "\($0.name): \(error.localizedDescription)" })
            }
        }
        return MatchResult(
            groups: clusters.filter { $0.distinctFiles > 1 }.map { PhotoGroup(photos: $0.photos) },
            failures: failures
        )
    }

    private struct Cluster {
        let anchor: VNFeaturePrintObservation
        var photos: [Photo]
        var distinctFiles = 1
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

    private static func featurePrint(_ url: URL) throws -> VNFeaturePrintObservation {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 512,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw FeatureError.unreadable
        }
        let request = VNGenerateImageFeaturePrintRequest()
        request.revision = VNGenerateImageFeaturePrintRequestRevision1
        try VNImageRequestHandler(cgImage: image).perform([request])
        guard let feature = request.results?.first else { throw FeatureError.unreadable }
        return feature
    }

    private enum FeatureError: LocalizedError {
        case unreadable
        var errorDescription: String? { "Не удалось проанализировать изображение." }
    }
}
