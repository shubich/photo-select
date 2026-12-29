import Foundation
import ImageIO

package struct PhotoSeriesQuality: Sendable {
    package struct Entry: Identifiable, Sendable {
        package let photo: Photo
        package let sharpness: Double
        package let exposure: Double
        package let blur: Double?
        package let darkFraction: Double
        package let brightFraction: Double
        package var id: URL { photo.id }

        fileprivate var score: Double {
            0.45 * sharpness + 0.35 * exposure + 0.2 * (1 - (blur ?? 0.5))
        }
    }

    package let ranked: [Entry]
    package let failures: [String]

    package var recommended: Entry? {
        guard ranked.count >= 2, ranked[0].score - ranked[1].score >= 0.03 else { return nil }
        return ranked[0]
    }

    package func excluding(_ moved: Set<URL>) -> Self {
        Self(ranked: ranked.filter { !moved.contains($0.id) }, failures: failures)
    }

    package static func analyze(_ photos: [Photo]) throws -> Self {
        var entries: [(offset: Int, entry: Entry)] = []
        var failures: [String] = []
        for (offset, photo) in photos.enumerated() {
            try Task.checkCancellation()
            do {
                let entry = try measure(photo)
                entries.append((offset, entry))
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failures.append("\(photo.name): \(error.localizedDescription)")
            }
        }
        try Task.checkCancellation()
        let ranked = entries.sorted {
            $0.entry.score == $1.entry.score ? $0.offset < $1.offset : $0.entry.score > $1.entry.score
        }.map(\.entry)
        return Self(ranked: ranked, failures: failures)
    }

    package static func measure(_ photo: Photo) throws -> Entry {
        try autoreleasepool { try measureImage(photo) }
    }

    private static func measureImage(_ photo: Photo) throws -> Entry {
        try Task.checkCancellation()
        try photo.verifyUnchanged()
        guard let source = CGImageSourceCreateWithURL(photo.url as CFURL, nil) else { throw AnalysisError.unreadable }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 512,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, index) == .statusComplete,
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { throw AnalysisError.unreadable }
        let width = image.width
        let height = image.height
        var rgba = [UInt8](repeating: 0, count: 4 * width * height)
        try rgba.withUnsafeMutableBytes { buffer in
            let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: 4 * width,
                                          space: space, bitmapInfo: bitmapInfo) else { throw AnalysisError.unreadable }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        try photo.verifyUnchanged()
        var luma = [Double](repeating: -1, count: width * height)
        var sum = 0.0
        var visible = 0
        var dark = 0
        var bright = 0
        for i in luma.indices {
            if i.isMultiple(of: 8192) { try Task.checkCancellation() }
            let p = i * 4
            let alpha = Double(rgba[p + 3])
            guard alpha >= 250 else { continue }
            let value = (0.2126 * Double(rgba[p]) + 0.7152 * Double(rgba[p + 1])
                         + 0.0722 * Double(rgba[p + 2])) / alpha
            luma[i] = value
            sum += value
            visible += 1
            if value < 0.025 { dark += 1 }
            if value > 0.975 { bright += 1 }
        }
        guard visible > 0, width > 6, height > 6 else { throw AnalysisError.insufficientPixels }

        var fine = 0.0
        var coarse = 0.0
        var sampled = 0
        let strides = [1, width]
        for y in 3..<(height - 3) {
            try Task.checkCancellation()
            for x in 3..<(width - 3) {
                let i = y * width + x
                guard luma[i] >= 0 else { continue }
                for stride in strides where luma[i - stride] >= 0 && luma[i + stride] >= 0
                    && luma[i - 3 * stride] >= 0 && luma[i + 3 * stride] >= 0 {
                    let near = luma[i + stride] - luma[i - stride]
                    let far = luma[i + 3 * stride] - luma[i - 3 * stride]
                    fine += near * near
                    coarse += far * far
                    sampled += 1
                }
            }
        }
        guard sampled > 0 else { throw AnalysisError.insufficientPixels }
        let sharpness = min(1, sqrt(fine / Double(sampled)) / 0.12)
        // Blur spreads edges: their contrast drops more at the shorter sampling distance.
        let blur = coarse / Double(sampled) > 0.0001
            ? 1 - min(1, max(0, (fine / coarse - 1.0 / 9) / (1.0 / 3 - 1.0 / 9))) : nil
        let darkFraction = Double(dark) / Double(visible)
        let brightFraction = Double(bright) / Double(visible)
        let brightness = sum / Double(visible)
        let exposure = max(0, 1 - 0.65 * (darkFraction + brightFraction)
                           - max(0, abs(brightness - 0.5) - 0.16) / 0.68)
        try photo.verifyUnchanged()
        return Entry(photo: photo, sharpness: sharpness, exposure: exposure, blur: blur,
                     darkFraction: darkFraction, brightFraction: brightFraction)
    }

    private enum AnalysisError: LocalizedError {
        case unreadable, insufficientPixels

        var errorDescription: String? {
            switch self {
            case .unreadable: "Не удалось прочитать снимок."
            case .insufficientPixels: "Недостаточно видимых пикселей для анализа."
            }
        }
    }
}
