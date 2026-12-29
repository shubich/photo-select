import CoreImage
import Foundation
import ImageIO
import OSLog
import UniformTypeIdentifiers
import Vision

package enum PhotoRedaction {
    package enum Effect: Sendable {
        case blur, cover
    }

    package enum CopyFormat: Hashable, Sendable {
        case jpeg, png
    }

    package struct Region: Identifiable, Sendable {
        package static let angleRange: ClosedRange<Double> = -90...90

        package let id = UUID()
        package var rect: CGRect
        package var effect: Effect
        package var angle: Double

        package init(rect: CGRect, effect: Effect = .blur, angle: Double = 0) {
            self.rect = rect
            self.effect = effect
            self.angle = angle
        }

        package var rotation: CGAffineTransform {
            CGAffineTransform(rotationAngle: angle * .pi / 180)
        }

        package mutating func rotate(from previous: CGVector, to current: CGVector) {
            let cross = previous.dx * current.dy - previous.dy * current.dx
            let dot = previous.dx * current.dx + previous.dy * current.dy
            guard cross != 0 || dot != 0 else { return }
            let degrees = atan2(cross, dot) * 180 / .pi
            angle = min(max(angle + degrees, Self.angleRange.lowerBound), Self.angleRange.upperBound)
        }

        package func rect(in size: CGSize) -> CGRect {
            rect.applying(.init(scaleX: size.width, y: size.height))
        }
    }

    private static let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
    private static let context = CIContext(options: [.cacheIntermediates: false])

    package static func load(_ photo: Photo, maxPixels: Int? = nil) throws -> CGImage {
        try photo.verifyUnchanged()
        guard let source = CGImageSourceCreateWithURL(photo.url as CFURL, nil),
              CGImageSourceGetStatus(source) == .statusComplete else { throw Failure.unreadable }
        guard CGImageSourceGetCount(source) == 1 else { throw Failure.multipleFrames }
        guard let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int, width > 0,
              let height = info[kCGImagePropertyPixelHeight] as? Int, height > 0,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxPixels ?? max(width, height),
                  kCGImageSourceShouldCacheImmediately: true,
              ] as CFDictionary), CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else {
            throw Failure.unreadable
        }
        try photo.verifyUnchanged()
        guard photo.previewQuarterTurns != 0 else { return image }
        let orientation: CGImagePropertyOrientation =
            photo.previewQuarterTurns == 1 ? .right : photo.previewQuarterTurns == 2 ? .down : .left
        let rotated = CIImage(cgImage: image).oriented(orientation)
        guard let result = context.createCGImage(rotated, from: rotated.extent) else { throw Failure.render }
        return result
    }

    package static func blurred(_ image: CGImage) throws -> CGImage {
        let input = CIImage(cgImage: image)
        let radius = Double(max(image.width, image.height)) * 0.02
        let output = input.clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: input.extent)
        guard let result = context.createCGImage(output, from: output.extent) else { throw Failure.render }
        return result
    }

    package static func faces(in image: CGImage) throws -> [Region] {
        let request = VNDetectFaceRectanglesRequest()
        try VNImageRequestHandler(cgImage: image, orientation: .up).perform([request])
        return (request.results ?? []).map { observation in
            let box = observation.boundingBox
            let topLeft = CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
            return Region(rect: topLeft.insetBy(dx: -box.width * 0.15, dy: -box.height * 0.2).intersection(unit))
        }
    }

    package static func licensePlates(in photo: Photo) throws -> [Region] {
        let image = try load(photo, maxPixels: 4000)
        // The accurate Vision model can take much longer to initialize on the first search.
        let quick = try licensePlateBoxes(in: image, level: .fast)
        var boxes = if quick.boxes.isEmpty || quick.hasUnresolvedCandidate {
            try licensePlateBoxes(in: image, level: .accurate).boxes + quick.boxes
        } else {
            quick.boxes
        }
        if boxes.isEmpty {
            boxes = try tiledPlateBoxes(in: image)
        }
        return mergedPlateBoxes(boxes).map { box in
            let topLeft = CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
            return Region(rect: topLeft.insetBy(dx: -box.width * 0.30, dy: -box.height * 0.40).intersection(unit))
        }
    }

    private static func tiledPlateBoxes(in image: CGImage) throws -> [CGRect] {
        let source = CIImage(cgImage: image)
        let size = source.extent.size
        let tiles: [CGPoint] = [
            .init(x: 0, y: 0), .init(x: 0.45, y: 0),
            .init(x: 0, y: 0.45), .init(x: 0.45, y: 0.45),
            .init(x: 0.225, y: 0.225),
        ]
        var boxes: [CGRect] = []
        for origin in tiles {
            let tile = CGRect(x: origin.x * size.width, y: origin.y * size.height,
                              width: 0.55 * size.width, height: 0.55 * size.height)
                .integral.intersection(source.extent)
            guard let crop = context.createCGImage(source, from: tile) else { throw Failure.render }
            for box in try licensePlateBoxes(in: crop, level: .accurate).boxes {
                let pixels = box.applying(.init(scaleX: tile.width, y: tile.height))
                    .offsetBy(dx: tile.minX, dy: tile.minY)
                boxes.append(pixels.applying(.init(scaleX: 1 / size.width, y: 1 / size.height)))
            }
        }
        return boxes
    }

    private static func licensePlateBoxes(in image: CGImage, level: VNRequestTextRecognitionLevel) throws
        -> (boxes: [CGRect], hasUnresolvedCandidate: Bool) {
        let source = CIImage(cgImage: image)
        let size = source.extent.size
        var boxes: [CGRect] = []
        var hasUnresolvedCandidate = false
        let lines = try recognizeText(in: image, level: level)
        for line in lines {
            let candidates = line.topCandidates(3)
            var box = line.boundingBox
            if !candidates.contains(where: { isLicensePlateText($0.string) }) {
                guard candidates.contains(where: {
                    let digits = $0.string.filter(\.isNumber).count
                    let length = $0.string.filter { $0.isLetter || $0.isNumber }.count
                    return (3...7).contains(digits) && (6...11).contains(length) && length > digits
                }) else { continue }

                // The fast model sometimes reads the Russian region code as a separate line.
                if let region = adjacentRegionCode(to: line, in: lines) {
                    boxes.append(box.union(region))
                    continue
                }
                // A close crop can recover a region code or characters missed on an angled plate.
                let pixels = box.applying(.init(scaleX: size.width, y: size.height))
                let crop = pixels.insetBy(dx: -pixels.width * 0.25, dy: -pixels.height * 0.35)
                    .intersection(source.extent)
                guard let matched = try rereadLicensePlate(in: source, crop: crop, near: pixels, level: level) else {
                    hasUnresolvedCandidate = true
                    continue
                }
                box = box.union(matched.applying(.init(scaleX: 1 / size.width, y: 1 / size.height)))
            }
            boxes.append(box)
        }
        return (boxes, hasUnresolvedCandidate)
    }

    private static func adjacentRegionCode(to line: VNRecognizedTextObservation,
                                           in lines: [VNRecognizedTextObservation]) -> CGRect? {
        let serial = line.boundingBox
        for neighbor in lines {
            let region = neighbor.boundingBox
            let gap = region.minX - serial.maxX
            let verticalOverlap = min(serial.maxY, region.maxY) - max(serial.minY, region.minY)
            guard gap >= 0, gap <= serial.width * 0.25,
                  verticalOverlap >= min(serial.height, region.height) * 0.5 else { continue }
            for code in neighbor.topCandidates(3).map(\.string)
                where code.wholeMatch(of: #/[0-9]{2,3}/#) != nil {
                if line.topCandidates(3).contains(where: { isLicensePlateText($0.string + " " + code) }) {
                    return region
                }
            }
        }
        return nil
    }

    private static func mergedPlateBoxes(_ boxes: [CGRect]) -> [CGRect] {
        var merged: [CGRect] = []
        for box in boxes {
            if let duplicate = merged.firstIndex(where: {
                let overlap = $0.intersection(box)
                return !overlap.isNull && overlap.width * overlap.height >
                    min($0.width * $0.height, box.width * box.height) * 0.5
            }) {
                merged[duplicate] = merged[duplicate].union(box)
            } else {
                merged.append(box)
            }
        }
        return merged
    }

    static func isLicensePlateText(_ text: String) -> Bool {
        let lookalikes: [Character: Character] = [
            "А": "A", "В": "B", "С": "C", "Е": "E", "Н": "H", "І": "I", "К": "K",
            "М": "M", "О": "O", "Р": "P", "Т": "T", "Х": "X", "У": "Y",
        ]
        let normalized = String(text.uppercased()
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            .filter { !$0.isWhitespace && !"-–—−~,.".contains($0) }
            .map { lookalikes[$0] ?? $0 })
        let russian = #/^[ABCEHKMOPTXY][0-9]{3}[ABCEHKMOPTXY]{2}[0-9]{2,3}(?:RUS)?$/#
        let belarusian = #/^(?:BY)?(?:[0-9]{4}|E[0-9]{3})[ABCEHIKMOPTXY]{2}[1-7]$/#
        return normalized.wholeMatch(of: russian) != nil || normalized.wholeMatch(of: belarusian) != nil
    }

    private static func recognizeText(in image: CGImage, level: VNRequestTextRecognitionLevel) throws -> [VNRecognizedTextObservation] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = level
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image, orientation: .up).perform([request])
        return request.results ?? []
    }

    private static func rereadLicensePlate(in source: CIImage, crop: CGRect, near seed: CGRect,
                                          level: VNRequestTextRecognitionLevel) throws -> CGRect? {
        guard !crop.isEmpty, let color = context.createCGImage(source, from: crop) else { return nil }
        func match(in image: CGImage, level: VNRequestTextRecognitionLevel, bounds: CGRect,
                   toSource: CGAffineTransform = .identity) throws -> CGRect? {
            for line in try recognizeText(in: image, level: level)
                where line.topCandidates(3).contains(where: { isLicensePlateText($0.string) }) {
                let placement = CGAffineTransform(scaleX: bounds.width, y: bounds.height)
                    .concatenating(.init(translationX: bounds.minX, y: bounds.minY))
                let box: CGRect
                if toSource.isIdentity {
                    box = line.boundingBox.applying(placement)
                } else {
                    // Transform the text corners, not its already enlarged axis-aligned bounds.
                    let transform = placement.concatenating(toSource)
                    let outline = CGMutablePath()
                    outline.addLines(between: [line.topLeft, line.topRight, line.bottomRight, line.bottomLeft]
                        .map { $0.applying(transform) })
                    box = outline.boundingBox
                }
                if box.intersects(seed) { return box }
            }
            return nil
        }
        if let box = try match(in: color, level: level, bounds: crop) { return box }
        guard level == .accurate else { return nil }
        if let box = try match(in: color, level: .fast, bounds: crop) { return box }
        let grayscale = source.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
        if let image = context.createCGImage(grayscale, from: crop),
           let box = try match(in: image, level: .accurate, bounds: crop) { return box }
        let closeup = source.cropped(to: crop)
        for angle in [-20.0, 20.0] {
            let rotation = CGAffineTransform(rotationAngle: angle * .pi / 180)
            let straightened = closeup.transformed(by: rotation)
            let bounds = straightened.extent.integral
            if let image = context.createCGImage(straightened, from: bounds),
               let box = try match(in: image, level: .accurate, bounds: bounds, toSource: rotation.inverted()) {
                return box
            }
        }
        return nil
    }

    static func render(_ image: CGImage, regions: [Region]) throws -> CGImage {
        guard !regions.isEmpty, regions.allSatisfy({
            let rect = $0.rect
            return $0.angle.isFinite && rect.width.isFinite && rect.height.isFinite &&
                rect.width > 0 && rect.height > 0 && (0...1).contains(rect.midX) && (0...1).contains(rect.midY)
        }) else { throw Failure.invalidRegions }
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let bitmap = CGContext(data: nil, width: image.width, height: image.height,
                                     bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw Failure.render }
        func mask(for effect: Effect) -> CGPath {
            let mask = CGMutablePath()
            let flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: height)
            for region in regions where region.effect == effect {
                let rect = region.rect(in: bounds.size).applying(flip)
                if region.angle == 0 {
                    mask.addRect(rect.integral)
                } else {
                    let center = CGAffineTransform(translationX: rect.midX, y: rect.midY)
                    let transform = region.rotation.inverted().concatenating(center)
                    // Round coverage outward at diagonal edges, as with integral axis-aligned masks.
                    mask.addRect(rect.offsetBy(dx: -rect.midX, dy: -rect.midY).insetBy(dx: -1, dy: -1),
                                 transform: transform)
                }
            }
            return mask
        }
        bitmap.setBlendMode(.copy)
        bitmap.draw(image, in: bounds)
        bitmap.setShouldAntialias(false)
        let blurs = mask(for: .blur)
        if !blurs.isEmpty {
            let blurred = try blurred(image)
            bitmap.saveGState()
            bitmap.addPath(blurs)
            bitmap.clip()
            bitmap.draw(blurred, in: bounds)
            bitmap.restoreGState()
        }
        bitmap.setFillColor(gray: 0, alpha: 1)
        bitmap.addPath(mask(for: .cover))
        bitmap.fillPath()
        guard let result = bitmap.makeImage() else { throw Failure.render }
        return result
    }

    package static func saveCopy(of photo: Photo, regions: [Region], in folder: URL,
                                 format: CopyFormat = .jpeg) throws -> URL {
        let result = try render(load(photo), regions: regions)
        let manager = FileManager.default
        var occupied = Set(try manager.contentsOfDirectory(atPath: folder.path).map(PhotoFilename.key))
        let staging = folder.appendingPathComponent(".photoselect-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: staging, withIntermediateDirectories: false)
        defer {
            do {
                try manager.removeItem(at: staging)
            } catch {
                Logger(subsystem: "local.photoselect.app", category: "Redaction")
                    .error("Could not remove redaction staging directory: \(error.localizedDescription, privacy: .private)")
            }
        }
        let suffix = format == .jpeg ? ".jpg" : ".png"
        let type: UTType = format == .jpeg ? .jpeg : .png
        let temporary = staging.appendingPathComponent("copy" + suffix)
        guard let destination = CGImageDestinationCreateWithURL(temporary as CFURL, type.identifier as CFString, 1, nil)
        else { throw Failure.save }
        let properties: [CFString: Any] = format == .jpeg ? [
            kCGImageDestinationLossyCompressionQuality: 0.85,
            kCGImageDestinationBackgroundColor: CGColor(gray: 1, alpha: 1),
        ] : [:]
        CGImageDestinationAddImage(destination, result, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Failure.save }
        try photo.verifyUnchanged()
        let stem = photo.url.deletingPathExtension().lastPathComponent + "_redacted"
        return try PhotoFilename.publishCopy(temporary, in: folder, stem: stem, extensionSuffix: suffix,
                                             occupied: &occupied, manager: manager).url
    }

    private enum Failure: LocalizedError {
        case unreadable, multipleFrames, invalidRegions, render, save

        var errorDescription: String? {
            switch self {
            case .unreadable: "Не удалось прочитать снимок."
            case .multipleFrames: "Редактор не поддерживает изображения с несколькими кадрами."
            case .invalidRegions: "Добавьте области внутри изображения."
            case .render: "Не удалось обработать изображение."
            case .save: "Не удалось записать файл копии."
            }
        }
    }
}
