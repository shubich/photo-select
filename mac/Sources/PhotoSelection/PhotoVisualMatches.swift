import CoreGraphics
import Foundation
import ImageIO

enum PhotoVisualMatches {
    static func scan(_ exactGroups: [[Photo]], failures: [String]) throws -> MatchResult {
        var failures = failures
        var clusters: [Cluster] = []
        for copies in exactGroups {
            try Task.checkCancellation()
            let photo = copies[0]
            do {
                try photo.verifyUnchanged()
                let signatures = try autoreleasepool { try signatures(for: photo.url) }
                try photo.verifyUnchanged()
                var best: (index: Int, error: Int)?
                // Always compare to the anchor, not to its matches, to avoid chains of near-misses.
                for index in clusters.indices {
                    if index.isMultiple(of: 128) { try Task.checkCancellation() }
                    for candidate in signatures {
                        for anchor in clusters[index].signatures {
                            if let error = candidate.matchError(to: anchor), error < (best?.error ?? .max) {
                                best = (index, error)
                            }
                        }
                    }
                }
                if let best {
                    clusters[best.index].photos.append(contentsOf: copies)
                    clusters[best.index].hasVisualMatch = true
                } else {
                    clusters.append(Cluster(signatures: signatures, photos: copies))
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failures.append(contentsOf: copies.map { "\($0.name): \(error.localizedDescription)" })
            }
        }
        return MatchResult(groups: clusters.filter(\.hasVisualMatch).map { PhotoGroup(photos: $0.photos) },
                           failures: failures)
    }

    private struct Cluster {
        let signatures: [Signature]
        var photos: [Photo]
        var hasVisualMatch = false
    }

    private static func signatures(for url: URL) throws -> [Signature] {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 384,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let raster = rasterizing(thumbnail, width: thumbnail.width, height: thumbnail.height),
              let pixels = raster.data?.assumingMemoryBound(to: UInt8.self),
              let normalized = raster.makeImage() else { throw UnreadableImage() }
        var result = [try Signature(normalized)]
        let bounds = withExtendedLifetime(raster) {
            unframedBounds(width: raster.width, height: raster.height, stride: raster.bytesPerRow, pixels: pixels)
        }
        if let bounds {
            guard let unframed = normalized.cropping(to: bounds) else { throw UnreadableImage() }
            result.append(try Signature(unframed))
        }
        return result
    }

    private static func rasterizing(_ image: CGImage, width: Int, height: Int) -> CGContext? {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue |
                                          CGBitmapInfo.byteOrder32Big.rawValue) else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(bounds)
        context.interpolationQuality = .high
        context.draw(image, in: bounds)
        return context
    }

    private static func unframedBounds(width: Int, height: Int, stride: Int,
                                       pixels: UnsafePointer<UInt8>) -> CGRect? {
        func inset(depth: Int, span: Range<Int>, offset: (Int, Int) -> Int) -> Int {
            let limit = depth * 2 / 5
            guard limit > 2, span.count >= 8 else { return 0 }
            let reference = offset(0, span.lowerBound + span.count / 2)
            for line in 0...limit {
                var deviations = 0
                for position in span {
                    let pixel = offset(line, position)
                    if (0..<3).contains(where: { abs(Int(pixels[pixel + $0]) - Int(pixels[reference + $0])) > 16 }) {
                        deviations += 1
                        if deviations > span.count / 100 { break }
                    }
                }
                if deviations > span.count / 100 { return line >= 2 ? line : 0 }
            }
            return 0
        }

        let top = inset(depth: height, span: 0..<width) { $0 * stride + $1 * 4 }
        let bottom = inset(depth: height, span: 0..<width) { (height - 1 - $0) * stride + $1 * 4 }
        let rows = top..<(height - bottom)
        let left = inset(depth: width, span: rows) { $1 * stride + $0 * 4 }
        let right = inset(depth: width, span: rows) { $1 * stride + (width - 1 - $0) * 4 }
        guard top + bottom + left + right > 0, width - left - right >= 8, rows.count >= 8 else { return nil }
        return CGRect(x: left, y: top, width: width - left - right, height: rows.count)
    }

    private struct Signature {
        static let side = 32
        static let coarseSide = 4
        static let fineRotations = rotations(side: side)
        static let coarseRotations = rotations(side: coarseSide)

        let logAspect: Double
        let pixels: [UInt8]
        let blocks: [UInt8]

        init(_ image: CGImage) throws {
            let side = Self.side
            guard let raster = rasterizing(image, width: side, height: side),
                  let bytes = raster.data?.assumingMemoryBound(to: UInt8.self) else { throw UnreadableImage() }
            logAspect = log(Double(image.width) / Double(image.height))
            var pixels: [UInt8] = []
            pixels.reserveCapacity(side * side * 3)
            withExtendedLifetime(raster) {
                let stride = raster.bytesPerRow
                for y in 0..<side {
                    for x in 0..<side {
                        let offset = y * stride + x * 4
                        pixels.append(contentsOf: UnsafeBufferPointer(start: bytes + offset, count: 3))
                    }
                }
            }
            self.pixels = pixels

            let blockSide = side / Self.coarseSide
            var sums = [Int](repeating: 0, count: Self.coarseSide * Self.coarseSide * 3)
            for y in 0..<side {
                for x in 0..<side {
                    let block = (y / blockSide * Self.coarseSide + x / blockSide) * 3
                    for channel in 0..<3 {
                        sums[block + channel] += Int(pixels[(y * side + x) * 3 + channel])
                    }
                }
            }
            blocks = sums.map { UInt8($0 / (blockSide * blockSide)) }
        }

        func matchError(to other: Signature) -> Int? {
            var best: Int?
            orientation: for turn in 0..<4 {
                let aspect = turn.isMultiple(of: 2) ? other.logAspect : -other.logAspect
                guard abs(logAspect - aspect) <= 0.045 else { continue }
                // Averaging blocks cannot increase mean absolute error (allow one level for rounding).
                let coarseRotation = Self.coarseRotations[turn]
                let coarseLimit = blocks.count * 10
                var coarse = 0
                for i in blocks.indices {
                    coarse += abs(Int(blocks[i]) - Int(other.blocks[coarseRotation[i]]))
                    if coarse > coarseLimit { continue orientation }
                }
                let rotation = Self.fineRotations[turn]
                let absoluteLimit = pixels.count * 9
                let squaredLimit = pixels.count * 18 * 18
                var absolute = 0
                var squared = 0
                for i in pixels.indices {
                    let delta = Int(pixels[i]) - Int(other.pixels[rotation[i]])
                    absolute += abs(delta)
                    squared += delta * delta
                    if absolute > absoluteLimit || squared > squaredLimit { break }
                }
                if absolute <= absoluteLimit, squared <= squaredLimit {
                    if absolute == 0 { return 0 }
                    best = min(best ?? .max, absolute)
                }
            }
            return best
        }

        private static func rotations(side: Int) -> [[Int]] {
            (0..<4).map { turn in
                (0..<(side * side * 3)).map { index in
                    var x = index / 3 % side
                    var y = index / 3 / side
                    for _ in 0..<turn { (x, y) = (side - 1 - y, x) }
                    return (y * side + x) * 3 + index % 3
                }
            }
        }
    }

    private struct UnreadableImage: LocalizedError {
        var errorDescription: String? { "Не удалось проанализировать изображение." }
    }
}
