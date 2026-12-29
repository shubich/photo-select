import Foundation
import ImageIO
import Vision

public struct SimilarSearchOptions: Equatable, Sendable {
    public enum Strictness: String, CaseIterable, Sendable {
        case strict, balanced, loose

        fileprivate var maximumDistance: Float {
            switch self {
            case .strict: return 4
            case .balanced: return 8
            case .loose: return 12
            }
        }
    }

    public enum CaptureWindow: Int, CaseIterable, Sendable {
        case unlimited = 0
        case oneMinute = 60
        case tenMinutes = 600
        case oneHour = 3600
    }

    public var strictness: Strictness
    public var captureWindow: CaptureWindow

    public init(strictness: Strictness = .balanced, captureWindow: CaptureWindow = .unlimited) {
        self.strictness = strictness
        self.captureWindow = captureWindow
    }
}

public actor SimilarPhotoSearch {
    private let prepared: PreparedSimilarSearch

    init(exactGroups: [[Photo]], failures: [String]) throws {
        prepared = try PreparedSimilarSearch(exactGroups: exactGroups, failures: failures)
    }

    public func matches(for options: SimilarSearchOptions) throws -> MatchResult {
        try prepared.matches(for: options)
    }
}

struct PreparedSimilarSearch {
    private let entries: [Entry]
    private let failures: [String]

    init(exactGroups: [[Photo]], failures: [String]) throws {
        var entries: [Entry] = []
        var failures = failures
        for copies in exactGroups {
            try Task.checkCancellation()
            let photo = copies[0]
            do {
                try photo.verifyUnchanged()
                let entry = try autoreleasepool { try Entry(photos: copies) }
                try photo.verifyUnchanged()
                entries.append(entry)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failures.append(contentsOf: copies.map { "\($0.name): \(error.localizedDescription)" })
            }
        }
        self.entries = entries
        self.failures = failures
    }

    func matches(for options: SimilarSearchOptions) throws -> MatchResult {
        var clusters: [Cluster] = []
        var failures = failures
        let maximumSpan = TimeInterval(options.captureWindow.rawValue)
        for entry in entries {
            try Task.checkCancellation()
            if maximumSpan > 0, entry.captureDate == nil { continue }
            do {
                var best: (index: Int, distance: Float)?
                // Compare to the anchor to avoid linking a chain of progressively less similar frames.
                for index in clusters.indices {
                    if index.isMultiple(of: 128) { try Task.checkCancellation() }
                    if maximumSpan > 0, let date = entry.captureDate, let range = clusters[index].captureDates,
                       max(range.upperBound, date).timeIntervalSince(min(range.lowerBound, date)) > maximumSpan {
                        continue
                    }
                    var distance: Float = 0
                    try entry.feature.computeDistance(&distance, to: clusters[index].anchor)
                    if distance <= options.strictness.maximumDistance, best.map({ distance < $0.distance }) ?? true {
                        best = (index, distance)
                    }
                }
                if let best {
                    clusters[best.index].append(entry)
                } else {
                    clusters.append(Cluster(entry))
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failures.append(contentsOf: entry.photos.map { "\($0.name): \(error.localizedDescription)" })
            }
        }
        return MatchResult(groups: clusters.filter { $0.distinctFiles > 1 }.map { PhotoGroup(photos: $0.photos) },
                           failures: failures)
    }

    private struct Cluster {
        let anchor: VNFeaturePrintObservation
        var photos: [Photo]
        var distinctFiles = 1
        var captureDates: ClosedRange<Date>?

        init(_ entry: Entry) {
            anchor = entry.feature
            photos = entry.photos
            captureDates = entry.captureDate.map { $0...$0 }
        }

        mutating func append(_ entry: Entry) {
            photos.append(contentsOf: entry.photos)
            distinctFiles += 1
            if let date = entry.captureDate, let range = captureDates {
                captureDates = min(range.lowerBound, date)...max(range.upperBound, date)
            }
        }
    }

    private struct Entry {
        let feature: VNFeaturePrintObservation
        let photos: [Photo]
        let captureDate: Date?

        init(photos: [Photo]) throws {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 512,
            ]
            guard let source = CGImageSourceCreateWithURL(photos[0].url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                throw UnreadableImage()
            }
            let request = VNGenerateImageFeaturePrintRequest()
            request.revision = VNGenerateImageFeaturePrintRequestRevision1
            try VNImageRequestHandler(cgImage: image).perform([request])
            guard let feature = request.results?.first else { throw UnreadableImage() }
            self.feature = feature
            self.photos = photos
            captureDate = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
                .flatMap(PhotoMetadata.captureDate(in:))
        }
    }

    private struct UnreadableImage: LocalizedError {
        var errorDescription: String? { "Не удалось проанализировать изображение." }
    }
}
