import CoreGraphics
import Foundation

public enum PhotoDifference {
    public static let maximumEdge = 1600

    public struct Images: Sendable {
        public let overlay: CGImage
        public let candidate: CGImage
    }

    public struct RenderingError: LocalizedError {
        public var errorDescription: String? { "Не удалось построить наложение." }
    }

    public static func render(reference: CGImage, candidate: CGImage) throws -> Images {
        try Task.checkCancellation()
        let longEdge = min(maximumEdge, max(reference.width, reference.height, candidate.width, candidate.height))
        let referenceSize = Size(fitting: reference, longEdge: longEdge)
        let candidateSize = Size(fitting: candidate, longEdge: longEdge)
        let width = max(referenceSize.width, candidateSize.width)
        let height = max(referenceSize.height, candidateSize.height)
        let referenceFrame = Frame(size: referenceSize, width: width, height: height)
        let candidateFrame = Frame(size: candidateSize, width: width, height: height)
        let baseline = try raster(reference, in: referenceFrame, width: width, height: height)
        try Task.checkCancellation()
        let comparison = try raster(candidate, in: candidateFrame, width: width, height: height)
        guard let base = baseline.data?.assumingMemoryBound(to: UInt8.self),
              let other = comparison.data?.assumingMemoryBound(to: UInt8.self) else { throw RenderingError() }

        for y in 0..<height {
            try Task.checkCancellation()
            let hasReferenceRow = referenceFrame.rows.contains(y)
            let hasCandidateRow = candidateFrame.rows.contains(y)
            var index = y * baseline.bytesPerRow
            for x in 0..<width {
                let inReference = hasReferenceRow && referenceFrame.columns.contains(x)
                let inCandidate = hasCandidateRow && candidateFrame.columns.contains(x)
                let delta: Int
                if inReference && inCandidate {
                    delta = max(abs(Int(base[index]) - Int(other[index])),
                                abs(Int(base[index + 1]) - Int(other[index + 1])),
                                abs(Int(base[index + 2]) - Int(other[index + 2])))
                } else {
                    delta = inReference == inCandidate ? 0 : 255
                }
                // Ignore tiny encoding differences; keep the reference visible beneath the heatmap.
                let strength = min(224, max(0, delta - 4) * 4)
                base[index] = blend(base[index], with: 255, strength: strength)
                base[index + 1] = blend(base[index + 1], with: 145, strength: strength)
                base[index + 2] = blend(base[index + 2], with: 32, strength: strength)
                index += 4
            }
        }
        guard let overlay = baseline.makeImage(), let alignedCandidate = comparison.makeImage() else {
            throw RenderingError()
        }
        return Images(overlay: overlay, candidate: alignedCandidate)
    }

    private static func blend(_ channel: UInt8, with tint: Int, strength: Int) -> UInt8 {
        let dimmed = Int(channel) * 2 / 3
        return UInt8((dimmed * (255 - strength) + tint * strength) / 255)
    }

    private struct Size {
        let width: Int
        let height: Int

        init(fitting image: CGImage, longEdge: Int) {
            let scale = Double(longEdge) / Double(max(image.width, image.height))
            width = max(1, Int((Double(image.width) * scale).rounded()))
            height = max(1, Int((Double(image.height) * scale).rounded()))
        }
    }

    private struct Frame {
        let columns: Range<Int>
        let rows: Range<Int>

        init(size: Size, width: Int, height: Int) {
            let x = (width - size.width) / 2
            let y = (height - size.height) / 2
            columns = x..<(x + size.width)
            rows = y..<(y + size.height)
        }
    }

    private static func raster(_ image: CGImage, in frame: Frame, width: Int, height: Int) throws -> CGContext {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let raster = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                     bytesPerRow: width * 4, space: space,
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue |
                                         CGBitmapInfo.byteOrder32Big.rawValue) else { throw RenderingError() }
        raster.setFillColor(gray: 0.18, alpha: 1)
        raster.fill(CGRect(x: 0, y: 0, width: width, height: height))
        raster.interpolationQuality = .high
        raster.draw(image, in: CGRect(x: frame.columns.lowerBound, y: height - frame.rows.upperBound,
                                      width: frame.columns.count, height: frame.rows.count))
        return raster
    }
}
