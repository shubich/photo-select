import CoreGraphics
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import PhotoSelection

final class PhotoSelectionTests: XCTestCase {
    func testLicensePlateOCRRecognizesSupportedFormatsAndRejectsUnrelatedText() {
        for text in ["А123КХ 77", "М456ОР, 799.", "BY 1234 АВ-7", "BYЕ567 СТ–2", "E891 KM 1"] {
            XCTAssertTrue(PhotoRedaction.isLicensePlateText(text), text)
        }
        for text in ["DONGFENG", "375 (44) 591 00 00", "ABC-1234", "1234 AB-9", "E123 AB", "A123BC 1234"] {
            XCTAssertFalse(PhotoRedaction.isLicensePlateText(text), text)
        }
    }

    func testRedactionBlursOnlyMarkedPixelsAndCoverWinsInOverlap() throws {
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: 100, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.setFillColor(gray: 1, alpha: 1)
        bitmap.fill(CGRect(x: 0, y: 0, width: 100, height: 80))
        bitmap.setFillColor(gray: 0, alpha: 1)
        bitmap.fill(CGRect(x: 50, y: 0, width: 50, height: 80))
        let input = try XCTUnwrap(bitmap.makeImage())
        let output = try PhotoRedaction.render(input, regions: [
            .init(rect: CGRect(x: 0.4, y: 0, width: 0.2, height: 0.5)),
            .init(rect: CGRect(x: 0.1, y: 0, width: 0.34, height: 0.5), effect: .cover),
            .init(rect: CGRect(x: 0.58, y: 0.75, width: 0.12, height: 0.25), effect: .blur)
        ])
        XCTAssertEqual(try differencePixel(output, x: 42, row: 20), [0, 0, 0])
        XCTAssertEqual(try differencePixel(output, x: 20, row: 60), [255, 255, 255])
        let blurred = try differencePixel(output, x: 49, row: 20)
        XCTAssertTrue(blurred.allSatisfy { $0 > 0 && $0 < 255 })
        XCTAssertEqual(try differencePixel(output, x: 49, row: 60), [255, 255, 255])
    }

    func testRedactionSavesOrientedCopyWithoutOverwritingOrCopyingPrivateMetadata() throws {
        try withFolder { folder in
            let original = try makePhotoWithMetadata(in: folder)
            let bytes = try Data(contentsOf: original)
            let collision = try makeFile("photo_redacted.jpg", in: folder)
            let collisionBytes = try Data(contentsOf: collision)
            var before = try PhotoFolder.load(folder)
            let index = try XCTUnwrap(before.firstIndex { $0.name == original.lastPathComponent })
            before[index].keep = true
            let photo = before[index]
            let areas: [PhotoRedaction.Region] = [
                .init(rect: CGRect(x: 0, y: 0, width: 0.5, height: 0.5), effect: .cover)
            ]
            let copy = try PhotoRedaction.saveCopy(of: photo, regions: areas, in: folder)
            XCTAssertEqual(copy.lastPathComponent, "photo_redacted_2.jpg")
            XCTAssertEqual(try Data(contentsOf: collision), collisionBytes)
            XCTAssertEqual(try Data(contentsOf: original), bytes)
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(copy as CFURL, nil))
            XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.jpeg.identifier)
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertEqual(image.width, 160)
            XCTAssertEqual(image.height, 240)
            let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
            XCTAssertNil(properties[kCGImagePropertyGPSDictionary])
            let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
            let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
            XCTAssertNil(exif?[kCGImagePropertyExifDateTimeOriginal])
            XCTAssertNil(tiff?[kCGImagePropertyTIFFMake])
            XCTAssertNil(tiff?[kCGImagePropertyTIFFModel])
            XCTAssertNil(properties[kCGImagePropertyIPTCDictionary])
            if let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil) {
                XCTAssertNil(CGImageMetadataCopyTagWithPath(metadata, nil, "xmp:CreatorTool" as CFString))
            }
            let updated = try XCTUnwrap(PhotoFolder.updates(from: PhotoFolder.load(folder), preserving: before))
            XCTAssertEqual(updated.first(where: { $0.name == original.lastPathComponent })?.keep, true)
            XCTAssertEqual(updated.first(where: { $0.name == copy.lastPathComponent })?.keep, false)
            let png = try PhotoRedaction.saveCopy(of: photo, regions: areas, in: folder, format: .png)
            let pngSource = try XCTUnwrap(CGImageSourceCreateWithURL(png as CFURL, nil))
            XCTAssertEqual(CGImageSourceGetType(pngSource) as String?, UTType.png.identifier)
            XCTAssertLessThan(try Data(contentsOf: copy).count, try Data(contentsOf: png).count)
            XCTAssertThrowsError(try PhotoRedaction.saveCopy(of: photo, regions: [], in: folder))
            try Data([0]).write(to: original)
            XCTAssertThrowsError(try PhotoRedaction.saveCopy(of: photo, regions: areas, in: folder))
            XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)),
                           [original.lastPathComponent, collision.lastPathComponent, copy.lastPathComponent,
                            png.lastPathComponent])
        }
    }

    func testRedactionRotationFollowsThePointerAcrossTheAngleWrapAndRespectsLimits() {
        let beforeWrap = CGVector(dx: -1, dy: 0.02)
        let afterWrap = CGVector(dx: -1, dy: -0.02)
        var region = PhotoRedaction.Region(rect: CGRect(x: 0, y: 0, width: 1, height: 1), angle: -1)
        region.rotate(from: beforeWrap, to: afterWrap)
        XCTAssertEqual(region.angle, 1.29, accuracy: 0.01)
        region.rotate(from: afterWrap, to: beforeWrap)
        XCTAssertEqual(region.angle, -1, accuracy: 0.01)
        region.rotate(from: CGVector(dx: 1, dy: 0), to: CGVector(dx: -1, dy: 1))
        XCTAssertEqual(region.angle, 90)
        region.rotate(from: beforeWrap, to: afterWrap)
        region.rotate(from: afterWrap, to: beforeWrap)
        XCTAssertEqual(region.angle, 87.71, accuracy: 0.01)
    }

    func testRotatedRedactionUsesTheVisibleAngleAndDoesNotLeaveHolesInOverlap() throws {
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: 100, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.setFillColor(gray: 0, alpha: 1)
        bitmap.fill(CGRect(x: 0, y: 0, width: 100, height: 80))
        bitmap.setFillColor(gray: 1, alpha: 1)
        bitmap.fill(CGRect(x: 0, y: 0, width: 70, height: 80))

        let image = try XCTUnwrap(bitmap.makeImage())
        let output = try PhotoRedaction.render(image, regions: [
            .init(rect: CGRect(x: 0.15, y: 0.4375, width: 0.5, height: 0.125), effect: .cover, angle: 45),
            .init(rect: CGRect(x: 0.35, y: 0.44, width: 0.1, height: 0.12), effect: .cover),
            .init(rect: CGRect(x: 0.45, y: 0.4375, width: 0.5, height: 0.125), angle: 45)
        ])
        XCTAssertEqual(try differencePixel(output, x: 53, row: 53), [0, 0, 0])
        XCTAssertEqual(try differencePixel(output, x: 53, row: 27), [255, 255, 255])
        XCTAssertEqual(try differencePixel(output, x: 40, row: 40), [0, 0, 0])
        XCTAssertTrue(try differencePixel(output, x: 69, row: 40).allSatisfy { $0 > 0 && $0 < 255 })
        XCTAssertEqual(try differencePixel(output, x: 69, row: 24), [255, 255, 255])
    }

    func testSlideshowStartsAtCurrentFrameAndAdvancesOnlyWhenReady() throws {
        try withFolder { folder in
            var first = try Photo(url: makeFile("first.jpg", in: folder))
            var second = try Photo(url: makeFile("second.jpg", in: folder))
            let third = try Photo(url: makeFile("third.jpg", in: folder))
            first.keep = true
            second.rating = 4
            var show = try XCTUnwrap(PhotoSlideshow(photos: [first, second, third], startingAt: second.id, interval: .three))
            XCTAssertEqual(show.photo.id, second.id)
            XCTAssertEqual(show.photo.rating, 4)
            XCTAssertTrue(show.isPlaying)
            show.markReady(first.id)
            show.advance(ifWaitingAt: 1)
            XCTAssertEqual(show.photo.id, second.id)
            show.markReady(second.id)
            show.advance(ifWaitingAt: 1)
            XCTAssertEqual(show.photo.id, third.id)
            XCTAssertFalse(show.isPlaying)
            XCTAssertFalse(show.photo.isReviewed)
            show.togglePlayback()
            show.advance(ifWaitingAt: 2)
            XCTAssertEqual(show.photo.id, third.id)
            XCTAssertFalse(show.isPlaying)
        }
    }

    func testSlideshowPauseManualNavigationAndMissingStartingFrame() throws {
        try withFolder { folder in
            let photos = try ["a.jpg", "b.jpg", "c.jpg"].map { try Photo(url: makeFile($0, in: folder)) }
            let missing = folder.appendingPathComponent("not-in-selection.jpg")
            XCTAssertNil(PhotoSlideshow(photos: [], startingAt: missing, interval: .five))
            var show = try XCTUnwrap(PhotoSlideshow(photos: photos, startingAt: missing, interval: .five))
            XCTAssertEqual(show.photo.id, photos[0].id)
            show.markReady(photos[0].id)
            show.togglePlayback()
            show.advance(ifWaitingAt: 0)
            XCTAssertEqual(show.photo.id, photos[0].id)
            show.step(1)
            XCTAssertEqual(show.photo.id, photos[1].id)
            show.togglePlayback()
            XCTAssertNil(show.timerIndex)
            show.markReady(photos[1].id)
            show.advance(ifWaitingAt: 0)
            XCTAssertEqual(show.timerIndex, 1)
            show.advance(ifWaitingAt: 1)
            XCTAssertEqual(show.photo.id, photos[2].id)
            XCTAssertFalse(show.isPlaying)
            show.step(1)
            XCTAssertEqual(show.photo.id, photos[2].id)
            show.step(-1)
            XCTAssertEqual(show.photo.id, photos[1].id)
            XCTAssertFalse(show.isPlaying)
        }
    }

    func testSlideshowWithOneFrameDoesNotStartATimer() throws {
        try withFolder { folder in
            let photo = try Photo(url: makeFile("only.jpg", in: folder))
            var show = try XCTUnwrap(PhotoSlideshow(photos: [photo], startingAt: photo.id, interval: .two))
            show.markReady(photo.id)
            show.togglePlayback()
            show.step(-1)
            XCTAssertNil(show.timerIndex)
            XCTAssertFalse(show.hasPrevious)
            XCTAssertFalse(show.hasNext)
        }
    }

    func testPhotoTagsPersistAndFilterIndependentlyOfRatingAndReview() throws {
        try withFolder { folder in
            var first = try Photo(url: makeFile("Кадр 1.jpg", in: folder))
            let second = try Photo(url: makeFile("Кадр 2.jpg", in: folder))
            first.rating = 5
            first.keep = true
            let store = PhotoTagsStore(directory: folder)
            let print = PhotoTag(name: "  На печать ", color: .orange)
            let send = PhotoTag(name: "Отправить", color: .blue)
            var tags = PhotoTags()
            try tags.updateDefinitions([print, send])
            tags.assign(print.id, to: [first.url, second.url], adding: true)
            tags.assign(print.id, to: [first.url], adding: false)
            tags.assign(send.id, to: [first.url, second.url], adding: true)
            try store.save(tags)

            let loaded = try XCTUnwrap(store.load())
            XCTAssertEqual(loaded.definitions.map(\.name), ["На печать", "Отправить"])
            XCTAssertEqual(loaded.tags(for: second.url).map(\.id), [print.id, send.id])
            XCTAssertFalse(PhotoFilter.tag(print.id).includes(first, tagIDs: loaded.ids(for: first.url)))
            XCTAssertTrue(PhotoFilter.tag(print.id).includes(second, tagIDs: loaded.ids(for: second.url)))
            XCTAssertTrue(PhotoFilter.rated.includes(first, tagIDs: loaded.ids(for: first.url)))
            XCTAssertTrue(PhotoFilter.kept.includes(first, tagIDs: loaded.ids(for: first.url)))
            try store.reset()
            XCTAssertNil(try store.load())
        }
    }

    func testEditingPhotoTagsKeepsAssignmentsAndDeletingClearsOnlyThatTag() throws {
        let photo = URL(fileURLWithPath: "/photos/frame.jpg")
        var first = PhotoTag(name: "На печать", color: .orange)
        let second = PhotoTag(name: "Отправить", color: .blue)
        var tags = PhotoTags()
        try tags.updateDefinitions([first, second])
        for tag in [first, second] { tags.assign(tag.id, to: [photo], adding: true) }

        XCTAssertThrowsError(try tags.updateDefinitions([first, PhotoTag(name: " НА ПЕЧАТЬ ", color: .green)]))
        XCTAssertThrowsError(try tags.updateDefinitions([PhotoTag(name: " ", color: .green)]))
        XCTAssertEqual(tags.tags(for: photo), [first, second])
        first.name = "Печать"
        first.color = .green
        try tags.updateDefinitions([first])
        XCTAssertEqual(tags.tags(for: photo), [first])
        XCTAssertEqual(tags.ids(for: photo), [first.id])
    }

    func testPhotoTagRemappingPreservesTagsThroughSwapAndRestore() throws {
        let first = URL(fileURLWithPath: "/photos/a.jpg")
        let second = URL(fileURLWithPath: "/photos/b.jpg")
        let moved = URL(fileURLWithPath: "/archive/b.jpg")
        let tag = PhotoTag(name: "Печать", color: .orange)
        var tags = PhotoTags()
        try tags.updateDefinitions([tag])
        tags.assign(tag.id, to: [first], adding: true)
        tags.remap([first: second, second: first])
        XCTAssertTrue(tags.ids(for: first).isEmpty)
        XCTAssertEqual(tags.ids(for: second), [tag.id])
        tags.copyAssignments(from: second, to: first)
        tags.remap([second: moved])
        XCTAssertTrue(tags.ids(for: second).isEmpty)
        XCTAssertEqual(tags.ids(for: first), [tag.id])
        tags.remap([moved: second])
        XCTAssertEqual(tags.ids(for: second), [tag.id])
        XCTAssertTrue(tags.ids(for: moved).isEmpty)
    }

    func testSeriesQualityPrefersSharpWellExposedFrameOverBlurAndClipping() throws {
        try withFolder { folder in
            let sharp = try makeQualityImage("sharp.png", in: folder, transition: 0, exposure: 0)
            let blurred = try makeQualityImage("blurred.png", in: folder, transition: 5, exposure: 0)
            let dark = try makeQualityImage("dark.png", in: folder, transition: 0, exposure: -0.65)
            let broken = try Photo(url: makeFile("broken.png", in: folder))
            let result = try PhotoSeriesQuality.analyze([blurred, broken, dark, sharp])
            let entries = Dictionary(uniqueKeysWithValues: result.ranked.map { ($0.id, $0) })
            let sharpEntry = try XCTUnwrap(entries[sharp.id])
            let blurredEntry = try XCTUnwrap(entries[blurred.id])
            let darkEntry = try XCTUnwrap(entries[dark.id])

            XCTAssertEqual(result.recommended?.id, sharp.id)
            XCTAssertGreaterThan(sharpEntry.sharpness, blurredEntry.sharpness)
            XCTAssertLessThan(try XCTUnwrap(sharpEntry.blur), try XCTUnwrap(blurredEntry.blur))
            XCTAssertGreaterThan(sharpEntry.exposure, darkEntry.exposure)
            XCTAssertTrue(try XCTUnwrap(result.failures.first).hasPrefix("broken.png:"))
            XCTAssertNoThrow(try sharp.verifyUnchanged())
        }
    }

    func testSeriesQualityDoesNotRecommendATieOrTheOnlyReadableFrame() throws {
        try withFolder { folder in
            let first = try makeQualityImage("first.png", in: folder, transition: 0, exposure: 0)
            let second = try makeQualityImage("second.png", in: folder, transition: 0, exposure: 0)
            let broken = try Photo(url: makeFile("broken.png", in: folder))
            let tied = try PhotoSeriesQuality.analyze([second, first])
            XCTAssertEqual(tied.ranked.map(\.id), [second.id, first.id])
            XCTAssertNil(tied.recommended)
            XCTAssertNil(try PhotoSeriesQuality.analyze([first, broken]).recommended)

            let remaining = tied.excluding([second.id])
            XCTAssertEqual(remaining.ranked.map(\.id), [first.id])
            XCTAssertNil(remaining.recommended)
        }
    }

    private func makeQualityImage(_ name: String, in folder: URL, transition: Int, exposure: CGFloat) throws -> Photo {
        let size = 128
        let context = try XCTUnwrap(CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ))
        for x in 0..<size {
            let block = x / 16
            let distance = CGFloat(x % 16) + 0.5
            let fraction = transition == 0 ? 0 : max(0, 0.5 - min(distance, 16 - distance) / CGFloat(2 * transition))
            let tone = block.isMultiple(of: 2) ? fraction : 1 - fraction
            let shade = min(1, max(0, 0.15 + 0.7 * tone + exposure))
            context.setFillColor(gray: shade, alpha: 1)
            context.fill(CGRect(x: x, y: 0, width: 1, height: size))
        }
        let url = folder.appendingPathComponent(name)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return try Photo(url: url)
    }

    func testComparisonStartsWithAnotherSelectedFrameAndSkipsThePinnedReference() throws {
        try withFolder { folder in
            let paths = try (1...4).map { try makeFile("photo\($0).jpg", in: folder) }
            let photos = try paths.map(Photo.init(url:))
            var comparison = try XCTUnwrap(PhotoComparison(photos: photos, reference: paths[1],
                                                           selected: [paths[0], paths[1]]))
            XCTAssertEqual(comparison.candidate.id, paths[0])
            XCTAssertFalse(comparison.canStep(-1))
            comparison.step(1)
            XCTAssertEqual(comparison.candidate.id, paths[2])
            XCTAssertEqual(comparison.reference.id, paths[1])
            comparison.swap()
            XCTAssertEqual(comparison.reference.id, paths[2])
            comparison.step(1)
            comparison.step(1)
            XCTAssertEqual(comparison.candidate.id, paths[3])
            XCTAssertFalse(comparison.canStep(1))
            XCTAssertEqual(PhotoComparison(photos: photos, reference: paths[3], selected: [])?.candidate.id, paths[2])
            XCTAssertNil(PhotoComparison(photos: [photos[0]], reference: paths[0], selected: []))
        }
    }

    func testDifferenceHighlightsOnlyChangedPixelsAndKeepsCandidateVisible() throws {
        let reference = try differenceFixture(width: 8, height: 6)
        let candidate = try differenceFixture(width: 8, height: 6, change: CGRect(x: 3, y: 4, width: 1, height: 1))
        let identical = try PhotoDifference.render(reference: reference, candidate: reference)
        let result = try PhotoDifference.render(reference: reference, candidate: candidate)
        let changed = try differencePixel(result.overlay, x: 3, row: 1)
        let unchanged = try differencePixel(result.overlay, x: 3, row: 2)

        XCTAssertEqual(try differencePixel(identical.overlay, x: 3, row: 1), unchanged)
        XCTAssertEqual(unchanged[0], unchanged[1])
        XCTAssertEqual(unchanged[1], unchanged[2])
        XCTAssertGreaterThan(changed[0], changed[1])
        XCTAssertGreaterThan(changed[1], changed[2])
        XCTAssertEqual(try differencePixel(result.candidate, x: 3, row: 1), [0, 0, 255])
    }

    func testDifferenceCentersDifferentAspectRatiosWithoutStretching() throws {
        let landscape = try differenceFixture(width: 8, height: 4)
        let portrait = try differenceFixture(width: 2, height: 4)
        let result = try PhotoDifference.render(reference: landscape, candidate: portrait)

        XCTAssertEqual(result.overlay.width, 8)
        XCTAssertEqual(result.overlay.height, 8)
        XCTAssertEqual(result.candidate.width, result.overlay.width)
        XCTAssertEqual(result.candidate.height, result.overlay.height)
        let corner = try differencePixel(result.overlay, x: 0, row: 0)
        let overlap = try differencePixel(result.overlay, x: 3, row: 3)
        let landscapeOnly = try differencePixel(result.overlay, x: 0, row: 3)
        let portraitOnly = try differencePixel(result.overlay, x: 3, row: 0)
        XCTAssertEqual(corner[0], corner[2])
        XCTAssertEqual(overlap[0], overlap[2])
        XCTAssertGreaterThan(landscapeOnly[0], landscapeOnly[2])
        XCTAssertGreaterThan(portraitOnly[0], portraitOnly[2])
    }

    private func differenceFixture(width: Int, height: Int, change: CGRect? = nil) throws -> CGImage {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let raster = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                            bytesPerRow: 0, space: space,
                                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue |
                                                CGBitmapInfo.byteOrder32Big.rawValue))
        raster.setFillColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)
        raster.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if let change {
            raster.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
            raster.fill(change)
        }
        return try XCTUnwrap(raster.makeImage())
    }

    private func differencePixel(_ image: CGImage, x: Int, row: Int) throws -> [UInt8] {
        let data = try XCTUnwrap(image.dataProvider?.data) as Data
        let offset = row * image.bytesPerRow + x * 4
        return Array(data[offset..<(offset + 3)])
    }

    func testComparisonCameraKeepsCursorAnchorAndSharesFramingAcrossAspectRatios() {
        let viewport = CGRect(x: 0, y: 0, width: 400, height: 400)
        let landscape = CGSize(width: 800, height: 400)
        let portrait = CGSize(width: 400, height: 800)
        var camera = PhotoComparisonCamera()

        camera.magnify(by: 2, around: CGPoint(x: 300, y: 250), in: viewport, imageSize: landscape)
        XCTAssertEqual(camera.imageRect(in: viewport, imageSize: landscape), CGRect(x: -300, y: -50, width: 800, height: 400))
        XCTAssertEqual(camera.center, CGPoint(x: 0.625, y: 0.625))
        XCTAssertEqual(camera.imageRect(in: viewport, imageSize: portrait), CGRect(x: -50, y: -300, width: 400, height: 800))

        camera.pan(by: CGSize(width: 50, height: -100), in: viewport, imageSize: portrait)
        XCTAssertEqual(camera.center, CGPoint(x: 0.5, y: 0.75))
        XCTAssertEqual(camera.imageRect(in: viewport, imageSize: landscape).origin, CGPoint(x: -200, y: -100))

        camera.magnify(by: 0.1)
        XCTAssertEqual(camera, PhotoComparisonCamera())
    }

    func testActualSizeComparisonUsesDisplayPixelsAndPansOnlyOverflowingAxes() {
        let viewport = CGRect(x: 0, y: 0, width: 300, height: 220)
        let image = CGSize(width: 1600, height: 400)
        var camera = PhotoComparisonCamera(actualSize: true)
        XCTAssertEqual(camera.imageRect(in: viewport, imageSize: image, backingScale: 2),
                       CGRect(x: -250, y: 10, width: 800, height: 200))
        camera.pan(by: CGSize(width: 40, height: 50), in: viewport, imageSize: image, backingScale: 2)
        XCTAssertEqual(camera.imageRect(in: viewport, imageSize: image, backingScale: 2),
                       CGRect(x: -210, y: 10, width: 800, height: 200))
        camera.pan(by: CGSize(width: 1000, height: 0), in: viewport, imageSize: image, backingScale: 2)
        camera.magnify(by: 2)
        XCTAssertEqual(camera.imageRect(in: viewport, imageSize: image, backingScale: 2),
                       CGRect(x: 0, y: 10, width: 800, height: 200))
    }

    func testCleanupRulesProtectKeptPhotosAndExcludeUnratedPhotosFromRatingMode() throws {
        try withFolder { folder in
            let paths = try (1...4).map { try makeFile("photo\($0).jpg", in: folder) }
            var photos = try paths.map(Photo.init(url:))
            photos[0].keep = true
            photos[0].rating = 1
            photos[0].isReviewed = true
            photos[1].rating = 2
            photos[1].isReviewed = true
            photos[2].rating = 3

            XCTAssertEqual(CleanupRule.unmarked.candidates(in: photos).map(\.id), [paths[1]])
            XCTAssertEqual(CleanupRule.unmarked.candidates(in: photos, includingUnreviewed: true).map(\.id),
                           Array(paths.dropFirst()))
            XCTAssertEqual(CleanupRule.ratedAtMost(2).candidates(in: photos).map(\.id), [paths[1]])
        }
    }

    func testSelectionFiltersKeepReviewStatusIndependentOfStarsAndKeepMarks() throws {
        try withFolder { folder in
            let paths = try (1...4).map { try makeFile("photo\($0).jpg", in: folder) }
            var photos = try paths.map(Photo.init(url:))
            photos[0].isReviewed = true
            photos[0].keep = true
            photos[1].rating = 1
            photos[2].rating = 3
            photos[3].rating = 5

            XCTAssertEqual(photos.filter(PhotoFilter.unreviewed.includes).map(\.id), Array(paths.dropFirst()))
            XCTAssertEqual(photos.filter(PhotoFilter.reviewed.includes).map(\.id), [paths[0]])
            XCTAssertEqual(photos.filter(PhotoFilter.kept.includes).map(\.id), [paths[0]])
            XCTAssertEqual(photos.filter(PhotoFilter.rated.includes).map(\.id), Array(paths.dropFirst()))
            XCTAssertEqual(photos.filter(PhotoFilter.unrated.includes).map(\.id), [paths[0]])
            XCTAssertEqual(photos.filter(PhotoFilter.ratingRange(1...3).includes).map(\.id), [paths[1], paths[2]])
        }
    }

    func testSelectionCleanupChallengeStartsAtConfiguredThresholdOnlyWhenEnabled() {
        XCTAssertNil(SelectionCleanupChallenge(photoCount: 20, enabled: false, threshold: 2))
        XCTAssertNil(SelectionCleanupChallenge(photoCount: 1, enabled: true, threshold: 1))
        XCTAssertNotNil(SelectionCleanupChallenge(photoCount: 2, enabled: true, threshold: 2))
        XCTAssertNil(SelectionCleanupChallenge(photoCount: 4, enabled: true, threshold: 5))
        XCTAssertNotNil(SelectionCleanupChallenge(photoCount: 5, enabled: true, threshold: 5))
        XCTAssertNotNil(SelectionCleanupChallenge(photoCount: 6, enabled: true, threshold: 5))
    }

    func testPhotoGridRangeKeepsItsAnchorAndCommandClickTogglesOnlyTheTarget() throws {
        try withFolder { folder in
            let ids = try (1...5).map { try makeFile("photo\($0).jpg", in: folder) }
            let visible = [ids[2], ids[4], ids[0], ids[3]]
            var selection = PhotoListSelection()
            selection.select(visible[0])
            selection.selectTile(visible[3], in: visible, extendingRange: true, toggling: false)
            XCTAssertEqual(selection.ids, Set(visible))
            XCTAssertEqual(selection.preview, visible[3])

            selection.selectTile(visible[1], in: visible, extendingRange: true, toggling: false)
            XCTAssertEqual(selection.ids, Set(visible.prefix(2)))
            XCTAssertEqual(selection.preview, visible[1])
            selection.selectTile(visible[3], in: visible, extendingRange: false, toggling: true)
            XCTAssertEqual(selection.ids, [visible[0], visible[1], visible[3]])
            XCTAssertEqual(selection.preview, visible[3])
            selection.selectTile(visible[3], in: visible, extendingRange: false, toggling: true)
            XCTAssertEqual(selection.ids, Set(visible.prefix(2)))
            XCTAssertEqual(selection.preview, visible[0])

            selection.selectTile(ids[1], in: visible, extendingRange: false, toggling: false)
            XCTAssertEqual(selection.ids, Set(visible.prefix(2)))
            selection.selectTile(visible[2], in: visible, extendingRange: false, toggling: false)
            XCTAssertEqual(selection.ids, [visible[2]])
        }
    }

    func testPhotoGridContextActionsUseVisibleSelectionOnlyWhenClickingASelectedTile() throws {
        try withFolder { folder in
            let photos = try (1...4).map { try Photo(url: makeFile("photo\($0).jpg", in: folder)) }
            let ids = photos.map(\.id)
            var selection = PhotoListSelection()
            selection.replace(with: [ids[0], ids[2], ids[3]], in: ids)
            let visible = [photos[2], photos[1], photos[0]]

            XCTAssertEqual(selection.photos(forContextClick: photos[0], in: visible).map(\.id), [ids[2], ids[0]])
            XCTAssertEqual(selection.photos(forContextClick: photos[1], in: visible).map(\.id), [ids[1]])
            XCTAssertEqual(selection.ids, [ids[0], ids[2], ids[3]])
        }
    }

    func testPhotoGridArrowsWrapAcrossRowsAndMoveVerticallyInTheSameColumn() throws {
        try withFolder { folder in
            let visible = try (1...7).map { try makeFile("photo\($0).jpg", in: folder) }
            var selection = PhotoListSelection()

            selection.stepInGrid(.down, columns: 3, in: visible)
            XCTAssertEqual(selection.preview, visible[0])
            selection.select(visible[2])
            selection.stepInGrid(.right, columns: 3, in: visible)
            XCTAssertEqual(selection.ids, [visible[3]])
            selection.stepInGrid(.left, columns: 3, in: visible)
            XCTAssertEqual(selection.preview, visible[2])
            selection.stepInGrid(.down, columns: 3, in: visible)
            XCTAssertEqual(selection.preview, visible[5])
            selection.stepInGrid(.down, columns: 3, in: visible)
            XCTAssertEqual(selection.preview, visible[5])
            selection.stepInGrid(.up, columns: 3, in: visible)
            XCTAssertEqual(selection.preview, visible[2])
            selection.stepInGrid(.up, columns: 3, in: visible)
            XCTAssertEqual(selection.preview, visible[2])
            selection.stepInGrid(.down, columns: 4, in: visible)
            XCTAssertEqual(selection.preview, visible[6])
            selection.stepInGrid(.right, columns: 4, in: visible)
            XCTAssertEqual(selection.preview, visible[6])
        }
    }

    func testNextUnreviewedUsesVisibleOrderWithoutWrappingOrSelectingAnything() throws {
        try withFolder { folder in
            let urls = try (1...5).map { try makeFile("photo\($0).jpg", in: folder) }
            var photos = try urls.map(Photo.init(url:))
            photos[2].isReviewed = true
            let visible = [photos[3], photos[1], photos[2], photos[0]]
            var selection = PhotoListSelection()

            XCTAssertEqual(selection.nextUnreviewed(in: visible), urls[3])
            selection.select(urls[1])
            XCTAssertEqual(selection.nextUnreviewed(in: visible), urls[0])
            XCTAssertEqual(selection.preview, urls[1])
            selection.select(urls[0])
            XCTAssertNil(selection.nextUnreviewed(in: visible))
            selection.select(urls[4])
            XCTAssertEqual(selection.nextUnreviewed(in: visible), urls[3])
            XCTAssertNil(selection.nextUnreviewed(in: [photos[2]]))
        }
    }

    func testListSelectionPreviewsAddedRowsAndDoesNotRestoreHiddenRows() throws {
        try withFolder { folder in
            let ids = try (1...5).map { try makeFile("photo\($0).jpg", in: folder) }
            let photos = try ids.map(Photo.init(url:))
            var selection = PhotoListSelection()
            selection.select(ids[1])
            selection.replace(with: Set(ids[1...3]), in: ids)
            XCTAssertEqual(selection.preview, ids[3])
            selection.replace(with: Set(ids[1...3]).union([ids[0]]), in: ids)
            XCTAssertEqual(selection.preview, ids[0])
            selection.replace(with: Set(ids[1...3]), in: ids)
            XCTAssertEqual(selection.preview, ids[1])

            let visible = [photos[4], photos[3], photos[2]]
            XCTAssertEqual(selection.photos(in: visible).map(\.id), [ids[3], ids[2]])
            selection.reconcile(in: visible.map(\.id))
            XCTAssertEqual(selection.preview, ids[3])
            selection.reconcile(in: ids)
            XCTAssertEqual(selection.photos(in: photos).map(\.id), [ids[2], ids[3]])

            selection.select(nil)
            selection.reconcile(in: ids)
            XCTAssertNil(selection.preview)
            XCTAssertTrue(selection.photos(in: photos).isEmpty)
        }
    }

    func testExportCopiesOnlySelectedUnchangedPhotosWithoutOverwriting() throws {
        try withFolder { folder in
            let destination = folder.appendingPathComponent("export", isDirectory: true)
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
            let first = try Photo(url: makeFile("one.jpg", in: folder))
            let changed = try Photo(url: makeFile("two.jpg", in: folder))
            let unselected = try Photo(url: makeFile("three.jpg", in: folder))
            let existing = destination.appendingPathComponent("ONE.jpg")
            let existingData = Data([8, 9])
            try existingData.write(to: existing)
            try Data([1, 2, 3]).write(to: changed.url, options: .atomic)

            var selection = PhotoListSelection()
            let photos = [first, changed, unselected]
            selection.replace(with: [first.id, changed.id], in: photos.map(\.id))
            let result = try PhotoCopies.export(selection.photos(in: photos), to: destination)
            XCTAssertEqual(result.copies.map(\.name), ["one_2.jpg"])
            XCTAssertEqual(result.failures.count, 1)
            XCTAssertTrue(result.failures[0].hasPrefix("two.jpg:"))
            XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: destination.path)), ["ONE.jpg", "one_2.jpg"])
            XCTAssertEqual(try Data(contentsOf: existing), existingData)
            XCTAssertEqual(try Data(contentsOf: XCTUnwrap(result.copies.first).url), try Data(contentsOf: first.url))
        }
    }

    func testBatchCompressionKeepsOriginalsAndReportsFilesWithoutSmallerCopies() throws {
        try withFolder { folder in
            let first = try Photo(url: makeImage("one.jpg", in: folder, offset: 0, type: .jpeg, width: 256, height: 128))
            let tiny = try Photo(url: makeImage("tiny.jpg", in: folder, offset: 0, type: .jpeg, width: 1, height: 1))
            let second = try Photo(url: makeImage("two.jpg", in: folder, offset: 8, type: .jpeg, width: 256, height: 128))
            let result = PhotoCopies.compress([first, tiny, second], using: .balanced)

            XCTAssertEqual(result.sources.map(\.id), [first.id, second.id])
            XCTAssertEqual(result.copies.map(\.name), ["one_128x64.jpg", "two_128x64.jpg"])
            XCTAssertEqual(result.failures.count, 1)
            for (original, copy) in zip(result.sources, result.copies) {
                XCTAssertNoThrow(try original.verifyUnchanged())
                XCTAssertLessThan(try XCTUnwrap(copy.byteCount), try XCTUnwrap(original.byteCount))
            }
            XCTAssertNoThrow(try tiny.verifyUnchanged())
        }
    }

    func testCompressionComparisonUsesOrientedOutputDimensionsAndRejectsChangedCopies() throws {
        try withFolder { folder in
            let original = try Photo(url: makeImage("rotated.jpg", in: folder, offset: 0, type: .jpeg,
                                                   width: 256, height: 128, properties: [
                                                    kCGImagePropertyOrientation: CGImagePropertyOrientation.right.rawValue,
                                                   ]))
            let result = PhotoCopies.compress([original], using: .balanced)
            let copy = try XCTUnwrap(result.copies.first)
            let images = try PhotoResize.comparisonImages(original: original, copy: copy)
            XCTAssertEqual(images.before.width, 64)
            XCTAssertEqual(images.before.height, 128)
            XCTAssertEqual(images.after.width, images.before.width)
            XCTAssertEqual(images.after.height, images.before.height)

            try Data([1, 2, 3]).write(to: copy.url, options: .atomic)
            XCTAssertThrowsError(try PhotoResize.comparisonImages(original: original, copy: copy))
            XCTAssertNoThrow(try original.verifyUnchanged())
        }
    }

    func testCompressionCleanupProtectsFavoritesAndRequiresTheirOwnUnchangedCopies() throws {
        try withFolder { folder in
            let first = try Photo(url: makeImage("one.jpg", in: folder, offset: 0, type: .jpeg, width: 256, height: 128))
            let second = try Photo(url: makeImage("two.jpg", in: folder, offset: 8, type: .jpeg, width: 256, height: 128))
            let tiny = try Photo(url: makeImage("tiny.jpg", in: folder, offset: 0, type: .jpeg, width: 1, height: 1))
            let result = PhotoCopies.compress([first, tiny, second], using: .balanced)
            XCTAssertEqual(result.replacementBatches.flatMap(\.photos).map(\.id), [first.id, second.id])
            XCTAssertEqual(result.replacementBatches.map { $0.retained.map(\.name) }, [["one_128x64.jpg"], ["two_128x64.jpg"]])
            XCTAssertNoThrow(try first.verifyUnchanged())
            XCTAssertNoThrow(try second.verifyUnchanged())

            let candidates = result.replacementBatches
                .map { $0.excludingFavorites([first.url.path]) }
                .filter { !$0.photos.isEmpty }
            let batch = try XCTUnwrap(candidates.first)
            XCTAssertEqual(candidates.flatMap(\.photos).map(\.id), [second.id])
            let copy = try XCTUnwrap(batch.retained.first)
            try Data([1, 2, 3]).write(to: copy.url, options: .atomic)

            let cleanup = batch.moveToTrash()
            XCTAssertTrue(cleanup.moved.isEmpty)
            XCTAssertEqual(cleanup.failures.count, 1)
            XCTAssertNoThrow(try first.verifyUnchanged())
            XCTAssertNoThrow(try second.verifyUnchanged())
            XCTAssertNoThrow(try tiny.verifyUnchanged())
        }
    }

    func testFavoriteProtectionNarrowsTheTrashBatchAndChallengeWithoutChangingRetainedPhotos() throws {
        try withFolder { folder in
            let favorite = try Photo(url: makeFile("favorite.jpg", in: folder))
            let other = try Photo(url: makeFile("other.jpg", in: folder))
            let retained = try Photo(url: makeFile("retained.jpg", in: folder))
            let batch = TrashBatch(photos: [favorite, other], retained: [retained])
            let challenge = try XCTUnwrap(SelectionCleanupChallenge(photoCount: 2, enabled: true, threshold: 2))
            let filtered = batch.excludingFavorites([favorite.url.path, retained.url.path])

            XCTAssertEqual(filtered.photos.map(\.id), [other.id])
            XCTAssertEqual(filtered.retained.map(\.id), [retained.id])
            XCTAssertEqual(PhotoStorageSummary(photos: filtered.photos).bytes, 1)
            XCTAssertFalse(challenge.isRequired(forPhotoCount: filtered.photos.count))
            XCTAssertTrue(challenge.isRequired(forPhotoCount: batch.photos.count))
            XCTAssertTrue(batch.excludingFavorites([favorite.url.path, other.url.path]).photos.isEmpty)
        }
    }

    func testSelectionCleanupChallengeAcceptsOnlyTheCorrectSum() throws {
        let challenge = try XCTUnwrap(SelectionCleanupChallenge(photoCount: 2, enabled: true, threshold: 2))
        let sum = challenge.left + challenge.right
        XCTAssertFalse(challenge.accepts(""))
        XCTAssertFalse(challenge.accepts(String(sum + 1)))
        XCTAssertFalse(challenge.accepts("\(sum)abc"))
        XCTAssertTrue(challenge.accepts(" \(sum) "))
    }

    func testCleanupSummarySeparatesPlannedAndSuccessfullyMovedBytes() throws {
        try withFolder { folder in
            let moved = try makeFile("moved.jpg", in: folder)
            let failed = folder.appendingPathComponent("failed.jpg")
            try Data(repeating: 0, count: 42).write(to: failed)
            let photos = try [moved, failed].map(Photo.init(url:))

            let planned = PhotoStorageSummary(photos: photos)
            XCTAssertEqual(planned.count, 2)
            XCTAssertEqual(planned.bytes, 43)

            var trashed = PhotoStorageSummary(photos: photos, including: [moved])
            XCTAssertEqual(trashed.count, 1)
            XCTAssertEqual(trashed.bytes, 1)
            trashed.add(PhotoStorageSummary(photos: photos, including: [failed]))
            XCTAssertEqual(trashed.count, 2)
            XCTAssertEqual(trashed.bytes, 43)
        }
    }

    func testPhotoSortUsesNaturalNamesSizesAndRatingsInBothDirections() throws {
        try withFolder { folder in
            let first = try makeFile("photo2.jpg", in: folder)
            let second = folder.appendingPathComponent("photo10.jpg")
            try Data(repeating: 0, count: 42).write(to: second)
            var photos = try [first, second].map(Photo.init(url:))
            photos[0].rating = 5
            photos[1].rating = 2
            func order(_ field: PhotoSort.Field, ascending: Bool) -> [URL] {
                PhotoSort(field: field, ascending: ascending).sorted(photos).map(\.id)
            }
            for field in [PhotoSort.Field.name, .size] {
                XCTAssertEqual(order(field, ascending: true), [first, second])
                XCTAssertEqual(order(field, ascending: false), [second, first])
            }
            XCTAssertEqual(order(.rating, ascending: true), [second, first])
            XCTAssertEqual(order(.rating, ascending: false), [first, second])
            photos[0].rating = nil
            XCTAssertEqual(order(.rating, ascending: false), [second, first])
        }
    }

    func testFocalLengthReadsActualEXIFMillimetersAndIgnoresMissingOrInvalidValues() throws {
        try withFolder { folder in
            let url = try makeImage("focal-length.jpg", in: folder, offset: 0, type: .jpeg, properties: [
                kCGImagePropertyExifDictionary: [
                    kCGImagePropertyExifFocalLength: 4.25,
                    kCGImagePropertyExifFocalLenIn35mmFilm: 26
                ]
            ])
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
            let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
            XCTAssertEqual(PhotoMetadata.focalLength(in: properties), 4.25)
        }
        let exif = kCGImagePropertyExifDictionary as String
        XCTAssertNil(PhotoMetadata.focalLength(in: [exif: [kCGImagePropertyExifFocalLenIn35mmFilm as String: 26]]))
        for value in [0, -1, Double.infinity] {
            XCTAssertNil(PhotoMetadata.focalLength(in: [exif: [kCGImagePropertyExifFocalLength as String: value]]))
        }
    }

    func testPhotoSortReadsCaptureDatesAndPixelCountsAndKeepsMissingDataLast() throws {
        try withFolder { folder in
            let older = try makeImage("wide.jpg", in: folder, offset: 0, type: .jpeg, width: 128, height: 32,
                                      properties: [kCGImagePropertyExifDictionary: [
                                        kCGImagePropertyExifDateTimeOriginal: "2025:01:01 00:05:00"
                                      ]])
            let newer = try makeImage("tall.jpg", in: folder, offset: 0, type: .jpeg, width: 64, height: 128,
                                      properties: [kCGImagePropertyExifDictionary: [
                                        kCGImagePropertyExifDateTimeOriginal: "2025:01:02 00:05:00"
                                      ]])
            let missing = try makeFile("missing.jpg", in: folder)
            let photos = try [missing, newer, older].map(Photo.init(url:))
            let metadata = Dictionary(uniqueKeysWithValues: photos.map {
                (PhotoSortMetadata.Key($0), PhotoSortMetadata(photo: $0))
            })
            for field in [PhotoSort.Field.captureDate, .resolution] {
                XCTAssertEqual(PhotoSort(field: field).sorted(photos, metadata: metadata).map(\.id), [older, newer, missing])
                XCTAssertEqual(PhotoSort(field: field, ascending: false).sorted(photos, metadata: metadata).map(\.id),
                               [newer, older, missing])
            }
        }
    }

    func testPhotoSearchCombinesNameCameraLensDateAndFormat() throws {
        try withFolder { folder in
            let url = try makeImage("Café.jpg", in: folder, offset: 0, type: .jpeg, properties: [
                kCGImagePropertyTIFFDictionary: [
                    kCGImagePropertyTIFFMake: "Canon",
                    kCGImagePropertyTIFFModel: "EOS R5",
                ],
                kCGImagePropertyExifDictionary: [
                    kCGImagePropertyExifLensModel: "RF 24-70mm F2.8",
                    kCGImagePropertyExifDateTimeOriginal: "2026:12:29 00:05:00",
                ],
            ])
            let photo = try Photo(url: url)
            let metadata = PhotoSortMetadata(photo: photo)
            for query in ["  cafe  ", "canon eos r5", "24-70", "2026-12", "2026-12-29", "jpeg",
                          "cafe R5 24-70 2026-12 JPEG"] {
                XCTAssertTrue(PhotoSearchQuery(query).matches(photo, metadata: metadata), query)
            }
            for query in ["Canon 2025", "Nikon JPEG", "70-200", "PNG"] {
                XCTAssertFalse(PhotoSearchQuery(query).matches(photo, metadata: metadata), query)
            }
        }
    }

    func testPhotoSearchStillMatchesNameWhenMetadataIsUnavailable() throws {
        try withFolder { folder in
            let photo = try Photo(url: makeFile("broken.PNG", in: folder))
            let metadata = PhotoSortMetadata(photo: photo)
            XCTAssertTrue(PhotoSearchQuery("broken png").matches(photo, metadata: metadata))
            XCTAssertFalse(PhotoSearchQuery("broken Canon").matches(photo, metadata: metadata))
            XCTAssertTrue(PhotoSearchQuery(" \n\t ").isEmpty)
            XCTAssertTrue(PhotoSearchQuery("").matches(photo, metadata: nil))
        }
    }

    func testFolderLoadsOnlyVisibleTopLevelImageFilesInNaturalOrder() throws {
        try withFolder { folder in
            let second = try makeFile("photo2.jpg", in: folder)
            _ = try makeFile("photo10.png", in: folder)
            _ = try makeFile(".hidden.jpg", in: folder)
            _ = try makeFile("notes.txt", in: folder)
            let subfolder = folder.appendingPathComponent("nested.jpg", isDirectory: true)
            try FileManager.default.createDirectory(at: subfolder, withIntermediateDirectories: false)
            _ = try makeFile("nested.jpg", in: subfolder)
            try FileManager.default.createSymbolicLink(
                at: folder.appendingPathComponent("link.jpg"), withDestinationURL: second
            )

            XCTAssertEqual(try PhotoFolder.load(folder).map(\.name), ["photo2.jpg", "photo10.png"])
        }
    }

    func testFolderRecursiveLoadIncludesNestedPhotosButSkipsLinksHiddenFoldersAndPackages() throws {
        try withFolder { folder in
            try withFolder { outside in
                let manager = FileManager.default
                _ = try makeFile("outside.jpg", in: outside)
                _ = try makeFile("photo2.jpg", in: folder)
                for path in ["Day 1/Camera", ".hidden", "Archive.app/Contents"] {
                    let directory = folder.appendingPathComponent(path, isDirectory: true)
                    try manager.createDirectory(at: directory, withIntermediateDirectories: true)
                    _ = try makeFile("photo2.jpg", in: directory)
                }
                let day = folder.appendingPathComponent("Day 1", isDirectory: true)
                _ = try makeFile("photo10.jpg", in: day)
                try manager.createSymbolicLink(at: day.appendingPathComponent("loop"), withDestinationURL: folder)
                try manager.createSymbolicLink(at: folder.appendingPathComponent("external"), withDestinationURL: outside)
                try manager.createSymbolicLink(at: folder.appendingPathComponent("day-alias"), withDestinationURL: day)

                let photos = try PhotoFolder.load(folder, includingSubfolders: true)
                let paths = photos.compactMap { PhotoFolder.relativePath(of: $0.url, in: folder) }
                XCTAssertEqual(Set(paths), ["photo2.jpg", "Day 1/Camera/photo2.jpg", "Day 1/photo10.jpg"])
                XCTAssertEqual(photos.count, 3)
                XCTAssertNil(PhotoFolder.relativePath(of: outside.appendingPathComponent("outside.jpg"), in: folder))
            }
        }
    }

    func testFolderListingReportsOnlyBrowsableSubfoldersWithoutLoadingTheirPhotos() throws {
        try withFolder { folder in
            let manager = FileManager.default
            let rootPhoto = try makeFile("root.jpg", in: folder)
            for name in [".hidden", "Archive.app"] {
                try manager.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: false)
            }
            try manager.createSymbolicLink(at: folder.appendingPathComponent("loop"), withDestinationURL: folder)
            XCTAssertFalse(try PhotoFolder.listing(folder).hasSubfolders)

            let nested = folder.appendingPathComponent("Day 1", isDirectory: true)
            try manager.createDirectory(at: nested, withIntermediateDirectories: false)
            XCTAssertTrue(try PhotoFolder.listing(folder).hasSubfolders)
            _ = try makeFile("nested.jpg", in: nested)
            let listing = try PhotoFolder.listing(folder)
            XCTAssertTrue(listing.hasSubfolders)
            XCTAssertEqual(listing.photos.map(\.name), [rootPhoto.lastPathComponent])
        }
    }

    func testFolderProgressKeepsMarksForIdenticallyNamedPhotosWhenSubfoldersAreHidden() throws {
        try withFolder { folder in
            _ = try makeFile("same.jpg", in: folder)
            let child = folder.appendingPathComponent("Day 1", isDirectory: true)
            try FileManager.default.createDirectory(at: child, withIntermediateDirectories: false)
            _ = try makeFile("same.jpg", in: child)
            let fresh = try PhotoFolder.load(folder, includingSubfolders: true)
            let root = try XCTUnwrap(fresh.first { PhotoFolder.relativePath(of: $0.url, in: folder) == "same.jpg" }?.id)
            let nested = try XCTUnwrap(fresh.first { PhotoFolder.relativePath(of: $0.url, in: folder) == "Day 1/same.jpg" }?.id)
            let marked = fresh.map { photo in
                var photo = photo
                photo.rating = photo.id == root ? 5 : 2
                return photo
            }
            let recursive = PhotoFolderProgress(photos: marked, selection: nested, showsPreview: true, folder: folder)
            let decoded = try JSONDecoder().decode(PhotoFolderProgress.self, from: JSONEncoder().encode(recursive))
            let resumed = decoded.restoring(fresh, in: folder)
            XCTAssertEqual(resumed.selection, nested)
            XCTAssertTrue(resumed.showsPreview)

            var topLevel = decoded.restoring(try PhotoFolder.load(folder), in: folder).photos
            XCTAssertEqual(topLevel.map(\.rating), [5])
            topLevel[0].rating = nil
            let savedWhileHidden = PhotoFolderProgress(photos: topLevel, selection: root, showsPreview: true,
                                                       folder: folder, preservingSubfoldersFrom: decoded)
            let reopened = savedWhileHidden.restoring(fresh, in: folder)
            XCTAssertEqual(reopened.selection, root)
            XCTAssertNil(reopened.photos.first { $0.id == root }?.rating)
            XCTAssertEqual(reopened.photos.first { $0.id == nested }?.rating, 2)
        }
    }

    func testFolderRefreshAddsNewFilesAndOnlyKeepsReviewForUnchangedPhotos() throws {
        try withFolder { folder in
            _ = try makeFile("photo2.jpg", in: folder)
            let replaced = try makeFile("photo3.jpg", in: folder)
            let removed = try makeFile("photo4.jpg", in: folder)
            let previous = try PhotoFolder.load(folder).map { photo in
                var marked = photo
                marked.keep = true
                marked.rating = 4
                marked.isReviewed = true
                return marked
            }
            try FileManager.default.removeItem(at: removed)
            let newBytes = Data("replacement image".utf8)
            try newBytes.write(to: replaced, options: .atomic)
            _ = try makeImage("photo10.jpg", in: folder, offset: 0, type: .jpeg)

            let loaded = try PhotoFolder.load(folder)
            let updated = try XCTUnwrap(PhotoFolder.updates(from: loaded, preserving: previous))
            XCTAssertEqual(updated.map(\.name), ["photo2.jpg", "photo3.jpg", "photo10.jpg"])
            XCTAssertEqual(updated.map(\.keep), [true, false, false])
            XCTAssertEqual(updated.map(\.rating), [4, nil, nil])
            XCTAssertEqual(updated.map(\.isReviewed), [true, false, false])
            XCTAssertEqual(updated.first { $0.name == replaced.lastPathComponent }?.byteCount, UInt64(newBytes.count))
        }
    }

    func testFolderRefreshReturnsNoUpdateWhenOnlyReviewMarksDiffer() throws {
        try withFolder { folder in
            _ = try makeFile("photo.jpg", in: folder)
            var previous = try PhotoFolder.load(folder)
            previous[0].keep = true
            previous[0].rating = 5
            XCTAssertNil(PhotoFolder.updates(from: try PhotoFolder.load(folder), preserving: previous))
        }
    }

    func testEventStacksUseGapsBetweenAdjacentCaptureTimesAndGroupUndatedPhotosLast() throws {
        try withFolder { folder in
            for (name, time) in [("e.jpg", "09:00:00"), ("c.jpg", "09:10:00"),
                                 ("a.jpg", "09:20:00"), ("d.jpg", "09:30:01")] {
                _ = try makeImage(name, in: folder, offset: 0, type: .jpeg, properties: [
                    kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2025:01:02 \(time)"]
                ])
            }
            _ = try makeImage("b.png", in: folder, offset: 0, type: .png)
            _ = try makeImage("f.png", in: folder, offset: 0, type: .png)
            let photos = try PhotoFolder.load(folder)
            let metadata = Dictionary(uniqueKeysWithValues: photos.map {
                (PhotoSortMetadata.Key($0), PhotoSortMetadata(photo: $0))
            })
            var grouping = PhotoEventGrouping()
            let stacks = grouping.stacks(photos, metadata: metadata)
            XCTAssertEqual(stacks.map { $0.photos.map(\.name) }, [
                ["e.jpg", "c.jpg", "a.jpg"], ["d.jpg"], ["b.png", "f.png"]
            ])
            XCTAssertNil(stacks.last?.start)
            grouping.gapMinutes = 15
            XCTAssertEqual(grouping.stacks(photos, metadata: metadata).map(\.photos.count), [4, 2])
        }
    }

    func testManualEventBoundariesSurviveReopeningButNotFileReplacement() throws {
        try withFolder { folder in
            for (name, time) in [("a.jpg", "09:00:00"), ("b.jpg", "09:05:00"), ("c.jpg", "09:30:00")] {
                _ = try makeImage(name, in: folder, offset: 0, type: .jpeg, properties: [
                    kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2025:01:02 \(time)"]
                ])
            }
            func counts(_ grouping: PhotoEventGrouping, _ photos: [Photo]) -> [Int] {
                let metadata = Dictionary(uniqueKeysWithValues: photos.map {
                    (PhotoSortMetadata.Key($0), PhotoSortMetadata(photo: $0))
                })
                return grouping.stacks(photos, metadata: metadata).map(\.photos.count)
            }
            let photos = try PhotoFolder.load(folder)
            var grouping = PhotoEventGrouping()
            grouping.isEnabled = true
            grouping.split(between: photos[0], and: photos[1])
            grouping.join(between: photos[1], and: photos[2])
            let store = PhotoProgressStore(directory: folder.appendingPathComponent("progress"))
            try store.save(PhotoFolderProgress(photos: photos, selection: nil, showsPreview: false,
                                               eventGrouping: grouping), for: folder)

            let saved = try XCTUnwrap(store.load(for: folder)?.eventGrouping)
            XCTAssertEqual(saved, grouping)
            XCTAssertEqual(counts(saved, try PhotoFolder.load(folder)), [1, 2])
            grouping.gapMinutes = 15
            XCTAssertEqual(counts(grouping, photos), [1, 2])
            grouping.resetManualEdits()
            XCTAssertEqual(counts(grouping, photos), [2, 1])

            let replaced = photos[1].url
            try Data(contentsOf: replaced).write(to: replaced, options: .atomic)
            XCTAssertEqual(counts(saved, try PhotoFolder.load(folder)), [2, 1])
        }
    }

    func testRecentFoldersKeepTenUniqueEntriesInLastOpenedOrder() {
        let paths = (1...11).map { "/Photos/Trip \($0)" }
        var history = PhotoRecentFolders()
        for path in paths { history.record(path) }
        XCTAssertEqual(history.paths, Array(paths.dropFirst().reversed()))

        var reopened = PhotoRecentFolders(paths: history.paths)
        reopened.record(paths[1])
        XCTAssertEqual(reopened.paths, [paths[1]] + paths.dropFirst(2).reversed())
    }

    func testRemovingRecentFolderPreservesOrderAndDoesNotAffectTheFolder() throws {
        try withFolder { folder in
            let photo = try makeFile("photo.jpg", in: folder)
            let previous = ["/Photos/Newest", folder.path, "/Photos/Oldest"]
            var history = PhotoRecentFolders(paths: previous)
            history.remove(folder.path)
            XCTAssertEqual(history.paths, [previous[0], previous[2]])
            XCTAssertTrue(FileManager.default.fileExists(atPath: photo.path))
        }
    }

    func testFolderProgressWithoutEventGroupingStillDecodes() throws {
        let legacy = Data(#"{"entries":{}}"#.utf8)
        let progress = try JSONDecoder().decode(PhotoFolderProgress.self, from: legacy)
        XCTAssertNil(progress.eventGrouping)
    }

    func testFolderProgressRestoresUnchangedPhotosAndCursorButIgnoresReplacement() throws {
        try withFolder { folder in
            _ = try makeFile("first.jpg", in: folder)
            let second = try makeFile("second.jpg", in: folder)
            var photos = try PhotoFolder.load(folder)
            photos[0].keep = true
            photos[0].isReviewed = true
            photos[1].rating = 4
            let directory = folder.appendingPathComponent("progress", isDirectory: true)
            try PhotoProgressStore(directory: directory).save(
                PhotoFolderProgress(photos: photos, selection: photos[1].id, showsPreview: true), for: folder
            )

            let saved = try XCTUnwrap(PhotoProgressStore(directory: directory).load(for: folder))
            let restored = saved.restoring(try PhotoFolder.load(folder))
            XCTAssertEqual(restored.selection, photos[1].id)
            XCTAssertTrue(restored.showsPreview)
            XCTAssertEqual(restored.photos.map(\.rating), [nil, 4])
            XCTAssertEqual(restored.photos.map(\.keep), [true, false])
            XCTAssertEqual(restored.photos.map(\.isReviewed), [true, false])

            try Data(contentsOf: second).write(to: second, options: .atomic)
            let reopened = saved.restoring(try PhotoFolder.load(folder))
            XCTAssertNil(reopened.selection)
            XCTAssertFalse(reopened.showsPreview)
            XCTAssertNil(reopened.photos[1].rating)
            XCTAssertEqual(reopened.photos[0].id, photos[0].id)
            XCTAssertTrue(reopened.photos[0].keep)
        }
    }

    func testFolderProgressIsIndependentAndResetLeavesPhotosUntouched() throws {
        try withFolder { root in
            let first = root.appendingPathComponent("first", isDirectory: true)
            let second = root.appendingPathComponent("second", isDirectory: true)
            let store = PhotoProgressStore(directory: root.appendingPathComponent("progress", isDirectory: true))
            for folder in [first, second] {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                _ = try makeFile("photo.jpg", in: folder)
            }
            XCTAssertNil(try store.load(for: first))
            for (folder, rating) in [(first, 2), (second, 5)] {
                var photos = try PhotoFolder.load(folder)
                photos[0].rating = rating
                try store.save(PhotoFolderProgress(photos: photos, selection: photos[0].id, showsPreview: false),
                               for: folder)
            }
            for (folder, rating) in [(first, 2), (second, 5)] {
                let progress = try XCTUnwrap(store.load(for: folder))
                let restored = progress.restoring(try PhotoFolder.load(folder))
                XCTAssertEqual(restored.photos[0].rating, rating)
                XCTAssertEqual(restored.selection, restored.photos[0].id)
                XCTAssertFalse(restored.showsPreview)
            }

            try store.reset()
            try store.reset()
            for folder in [first, second] {
                XCTAssertNil(try store.load(for: folder))
                XCTAssertEqual(try PhotoFolder.load(folder).map(\.name), ["photo.jpg"])
            }
        }
    }

    func testRenamePreviewUsesOrderedPartsAndSkipsMissingMetadata() throws {
        try withFolder { folder in
            let original = try makeImage("a.JPG", in: folder, offset: 0, type: .jpeg, properties: [
                kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2025:01:02 00:05:00"],
                kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: " Nikon "],
            ])
            _ = try makeImage("b.png", in: folder, offset: 0, type: .png)
            let photos = try PhotoFolder.load(folder)
            let source = try PhotoRenameFolder(folder: folder, photos: photos)
            let plan = source.plan(parts: [.camera, .text, .date, .sequence], text: "../Trip:2025")

            XCTAssertEqual(plan.entries.map(\.newName), ["Nikon_-Trip-2025_2025-01-02_001.JPG", "-Trip-2025_002.png"])
            XCTAssertEqual(source.plan(parts: [.date], text: "").entries.map(\.newName), ["2025-01-02.JPG", nil])
            XCTAssertTrue(source.plan(parts: [.originalName], text: "").entries.allSatisfy { $0.newName == nil })
            XCTAssertTrue(FileManager.default.fileExists(atPath: original.path), "Preview must not rename files")
        }
    }

    func testRenameReservesExistingNamesAndAssignsSequentialSuffixes() throws {
        try withFolder { folder in
            try FileManager.default.createDirectory(at: folder.appendingPathComponent("TRIP.JPG"),
                                                    withIntermediateDirectories: false)
            let existing = try makeFile("Trip_2.jpg", in: folder)
            let first = try makeFile("a.jpg", in: folder)
            let second = try makeFile("b.jpg", in: folder)
            let photos = try [first, second, existing].map(Photo.init(url:))
            let source = try PhotoRenameFolder(folder: folder, photos: photos)
            let plan = source.plan(parts: [.text], text: "Trip")

            XCTAssertEqual(plan.entries.map(\.newName), ["Trip_3.jpg", "Trip_4.jpg", nil])
            let result = plan.apply()
            XCTAssertTrue(result.failures.isEmpty)
            XCTAssertEqual(result.renamed[first]?.name, "Trip_3.jpg")
            XCTAssertEqual(result.renamed[second]?.name, "Trip_4.jpg")
            XCTAssertTrue(FileManager.default.fileExists(atPath: existing.path))
        }
    }

    func testRenameNeverOverwritesLateCollisionAndPreservesMarksOnSuccess() throws {
        try withFolder { folder in
            let first = try makeFile("a.jpg", in: folder)
            let second = try makeFile("b.jpg", in: folder)
            let third = try makeFile("c.jpg", in: folder)
            var photos = try [first, second, third].map(Photo.init(url:))
            photos[2].keep = true
            photos[2].rating = 5
            let contents = try Data(contentsOf: third)
            let plan = try PhotoRenameFolder(folder: folder, photos: photos).plan(parts: [.text], text: "Trip")
            let occupied = folder.appendingPathComponent("Trip.jpg")
            let external = Data([1, 2, 3, 4])
            try external.write(to: occupied)
            try external.write(to: second)

            let result = plan.apply()
            XCTAssertEqual(result.failures.count, 2)
            XCTAssertEqual(try Data(contentsOf: occupied), external)
            XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
            XCTAssertEqual(try Data(contentsOf: second), external)
            let renamed = try XCTUnwrap(result.renamed[third])
            XCTAssertEqual(renamed.name, "Trip_3.jpg")
            XCTAssertTrue(renamed.keep)
            XCTAssertEqual(renamed.rating, 5)
            XCTAssertEqual(try Data(contentsOf: renamed.url), contents)
            XCTAssertNoThrow(try renamed.verifyUnchanged())
            XCTAssertFalse(FileManager.default.fileExists(atPath: third.path))
        }
    }

    func testRenameFallsBackWhenExclusiveRenameIsUnsupportedWithoutReplacingFiles() throws {
        try withFolder { folder in
            let original = try makeFile("original.jpg", in: folder)
            let occupied = folder.appendingPathComponent("occupied.jpg")
            let existing = Data([9])
            try existing.write(to: occupied)
            let contents = try Data(contentsOf: original)
            var photo = try Photo(url: original)
            photo.rating = 4

            XCTAssertThrowsError(try photo.renamed(to: "occupied.jpg", exclusiveRename: { _, _ in ENOTSUP }))
            XCTAssertEqual(try Data(contentsOf: occupied), existing)
            XCTAssertEqual(try Data(contentsOf: original), contents)

            let result = try photo.renamed(to: "new name.jpg", exclusiveRename: { _, _ in ENOTSUP })
            XCTAssertEqual(result.name, "new name.jpg")
            XCTAssertEqual(result.rating, 4)
            XCTAssertEqual(try Data(contentsOf: result.url), contents)
            XCTAssertNoThrow(try result.verifyUnchanged())
            XCTAssertFalse(FileManager.default.fileExists(atPath: original.path))
        }
    }

    func testHEICConversionKeepsOriginalAndCreatesJPEGWithoutOverwriting() throws {
        try withFolder { folder in
            let timestamp = "2025:01:02 03:04:05"
            let original = try makeImage("photo.HEIC", in: folder, offset: 0, type: .heic, properties: [
                kCGImagePropertyOrientation: CGImagePropertyOrientation.right.rawValue,
                kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: timestamp],
            ])
            let existing = try makeFile("photo.JPG", in: folder)
            let before = try Data(contentsOf: original)
            let occupied = try Data(contentsOf: existing)
            let photos = try [original, existing].map(Photo.init(url:))

            let conversion = HEICConversion(folder: folder, photos: photos)
            XCTAssertEqual(conversion.count, 1)
            let result = try conversion.apply()
            XCTAssertTrue(result.failures.isEmpty, result.failures.joined(separator: "\n"))
            XCTAssertEqual(result.copies.map(\.name), ["photo_2.jpg"])
            let copy = try XCTUnwrap(result.copies.first)
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(copy.url as CFURL, nil))
            XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.jpeg.identifier)
            XCTAssertNotNil(CGImageSourceCreateImageAtIndex(source, 0, nil))
            let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
            XCTAssertEqual(properties[kCGImagePropertyOrientation] as? UInt32, CGImagePropertyOrientation.right.rawValue)
            let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
            XCTAssertEqual(exif?[kCGImagePropertyExifDateTimeOriginal] as? String, timestamp)
            XCTAssertEqual(try Data(contentsOf: original), before)
            XCTAssertEqual(try Data(contentsOf: existing), occupied)
            XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)),
                           ["photo.HEIC", "photo.JPG", "photo_2.jpg"])
        }
    }

    func testHEICConversionReportsInvalidFileWithoutCreatingAJPEG() throws {
        try withFolder { folder in
            let invalid = try makeImage("wrong.heic", in: folder, offset: 0, type: .png)
            let photo = try Photo(url: invalid)
            let result = try HEICConversion(folder: folder, photos: [photo]).apply(keepingOriginals: false) { _ in
                XCTFail("A failed conversion must not move the original to Trash")
                return nil
            }
            XCTAssertEqual(result.failures.count, 1)
            XCTAssertTrue(result.copies.isEmpty)
            XCTAssertTrue(result.replacements.isEmpty)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["wrong.heic"])
        }
    }

    func testBatchHEICReplacementSkipsFavoritesButCopyingAndSingleConversionDoNot() throws {
        try withFolder { folder in
            let favorite = try makeImage("favorite.heic", in: folder, offset: 0, type: .heic)
            let other = try makeImage("other.heic", in: folder, offset: 0, type: .heic)
            let photos = try [favorite, other].map(Photo.init(url:))
            let favorites: Set<String> = [favorite.path]
            let batch = HEICConversion(folder: folder, photos: photos)
            let single = HEICConversion(folder: folder, photos: photos, only: favorite)

            XCTAssertEqual(batch.excludingFavorites(favorites, keepingOriginals: true).count, 2)
            XCTAssertEqual(single.excludingFavorites(favorites, keepingOriginals: false).count, 1)
            let filtered = batch.excludingFavorites(favorites, keepingOriginals: false)
            let result = try filtered.apply(keepingOriginals: false) { photo in
                XCTAssertEqual(photo.id, other)
                try FileManager.default.removeItem(at: photo.url)
                return nil
            }
            XCTAssertTrue(result.failures.isEmpty, result.failures.joined(separator: "\n"))
            XCTAssertEqual(result.copies.map(\.name), ["other.jpg"])
            XCTAssertEqual(Set(result.replacements.keys), [other])
            XCTAssertTrue(FileManager.default.fileExists(atPath: favorite.path))
        }
    }

    func testSingleHEICConversionPublishesJPEGBeforeTrashingOnlySelectedOriginal() throws {
        try withFolder { folder in
            let other = try makeImage("other.heic", in: folder, offset: 0, type: .heic)
            let selected = try makeImage("selected.heic", in: folder, offset: 5, type: .heic)
            var photo = try Photo(url: selected)
            photo.keep = true
            photo.rating = 4
            let snapshot = [try Photo(url: other), photo]
            let conversion = HEICConversion(folder: folder, photos: snapshot, only: selected)
            let target = folder.appendingPathComponent("selected.jpg")
            let trashed = folder.appendingPathComponent(".trashed.heic")

            let result = try conversion.apply(keepingOriginals: false) { original in
                XCTAssertEqual(original.id, selected)
                let jpeg = try XCTUnwrap(CGImageSourceCreateWithURL(target as CFURL, nil))
                XCTAssertNotNil(CGImageSourceCreateImageAtIndex(jpeg, 0, nil))
                try FileManager.default.moveItem(at: original.url, to: trashed)
                return trashed
            }

            XCTAssertTrue(result.failures.isEmpty, result.failures.joined(separator: "\n"))
            XCTAssertEqual(result.replacements, [selected: target])
            let copy = try XCTUnwrap(result.copies.first)
            XCTAssertTrue(copy.keep)
            XCTAssertEqual(copy.rating, 4)
            XCTAssertTrue(FileManager.default.fileExists(atPath: other.path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: selected.path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("other.jpg").path))
            var journal = try XCTUnwrap(PhotoFileJournal(operation: .trash, moves: result.moves))
            XCTAssertEqual(journal.restore().map(\.original), [selected])
            XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))
        }
    }

    func testHEICConversionReportsTrashFailureAndKeepsBothFiles() throws {
        try withFolder { folder in
            let source = try makeImage("photo.heic", in: folder, offset: 0, type: .heic)
            let photo = try Photo(url: source)

            let result = try HEICConversion(folder: folder, photos: [photo]).apply(keepingOriginals: false) { _ in
                throw CocoaError(.fileWriteNoPermission)
            }
            XCTAssertTrue(result.replacements.isEmpty)
            XCTAssertEqual(result.failures.count, 1)
            XCTAssertEqual(result.copies.map(\.name), ["photo.jpg"])
            XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        }
    }

    func testChangedFileIsNotMovedToTrash() throws {
        try withFolder { folder in
            let url = try makeFile("photo.jpg", in: folder)
            let photo = try Photo(url: url)
            let changedData = Data([1, 2, 3])
            try changedData.write(to: url)

            XCTAssertThrowsError(try photo.moveToTrash())
            XCTAssertEqual(try Data(contentsOf: url), changedData)
        }
    }

    func testCleanupMovesToFolderWithoutOverwritingAndSkipsChangedFiles() throws {
        try withFolder { folder in
            let target = folder.appendingPathComponent("Removed", isDirectory: true)
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
            let source = try makeFile("photo.jpg", in: folder)
            let existing = target.appendingPathComponent("photo.jpg")
            let existingData = Data([1, 2])
            try existingData.write(to: existing)
            let changed = try makeFile("changed.jpg", in: folder)
            let batch = TrashBatch(photos: try [Photo(url: source), Photo(url: changed)])
            let changedData = Data([3, 4, 5])
            try changedData.write(to: changed)

            let result = batch.move(to: .folder(target))

            XCTAssertEqual(result.moved, [source])
            XCTAssertEqual(result.failures.count, 1)
            XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
            XCTAssertEqual(try Data(contentsOf: existing), existingData)
            XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent("photo_2.jpg")), Data([0]))
            XCTAssertEqual(try Data(contentsOf: changed), changedData)
        }
    }

    func testCleanupDoesNotMoveIfDestinationIsMissingOrAliasesSourceFolder() throws {
        try withFolder { folder in
            let url = try makeFile("photo.jpg", in: folder)
            let batch = TrashBatch(photos: try [Photo(url: url)])
            let alias = folder.appendingPathComponent("alias")
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: folder)

            for target in [folder.appendingPathComponent("missing"), alias] {
                let result = batch.move(to: .folder(target))
                XCTAssertTrue(result.moved.isEmpty)
                XCTAssertEqual(result.failures.count, 1)
                XCTAssertEqual(try Data(contentsOf: url), Data([0]))
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("photo_2.jpg").path))
        }
    }

    func testFileJournalRestoresRenameAfterReloadAndRecordsCompletion() throws {
        try withFolder { folder in
            let original = try makeFile("original.jpg", in: folder)
            let photo = try Photo(url: original)
            let plan = try PhotoRenameFolder(folder: folder, photos: [photo]).plan(parts: [.text], text: "new")
            let result = plan.apply()
            XCTAssertTrue(result.failures.isEmpty)
            let destination = try XCTUnwrap(result.renamed[photo.id]?.url)
            let store = PhotoFileJournalStore(directory: folder.appendingPathComponent("data"))
            try store.save(XCTUnwrap(PhotoFileJournal(operation: .rename, moves: result.moves)))

            var reloaded = try XCTUnwrap(store.load())
            XCTAssertEqual(reloaded.moves.first?.original, photo.id)
            XCTAssertEqual(reloaded.moves.first?.destination, destination)
            XCTAssertEqual(reloaded.restore().map(\.original), [photo.id])
            XCTAssertEqual(try Data(contentsOf: original), Data([0]))
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))

            try store.save(reloaded)
            var completed = try XCTUnwrap(store.load())
            XCTAssertEqual(completed.moves.first?.restored, true)
            XCTAssertTrue(completed.restore().isEmpty)
            try store.reset()
            XCTAssertNil(try store.load())
            XCTAssertEqual(try Data(contentsOf: original), Data([0]))
        }
    }

    func testFileJournalRestoresOnlyAvailableUnchangedFilesAndCanRetryAConflict() throws {
        try withFolder { folder in
            let manager = FileManager.default
            let target = folder.appendingPathComponent("Removed", isDirectory: true).resolvingSymlinksInPath()
            try manager.createDirectory(at: target, withIntermediateDirectories: false)
            let originals = try ["good.jpg", "occupied.jpg", "changed.jpg", "missing.jpg"].map {
                try makeFile($0, in: folder)
            }
            let occupiedDestination = target.appendingPathComponent("good.jpg")
            try Data([1]).write(to: occupiedDestination)
            let result = TrashBatch(photos: try originals.map(Photo.init(url:))).move(to: .folder(target))
            XCTAssertTrue(result.failures.isEmpty)
            var journal = try XCTUnwrap(PhotoFileJournal(operation: .moveToFolder, moves: result.moves))
            XCTAssertEqual(journal.moves.first?.destination?.lastPathComponent, "good_2.jpg")
            try Data([2]).write(to: originals[1])
            let changedDestination = try XCTUnwrap(journal.moves[2].destination)
            try Data([3]).write(to: changedDestination, options: .atomic)
            try manager.removeItem(at: XCTUnwrap(journal.moves[3].destination))

            XCTAssertEqual(journal.restore().map(\.original), [originals[0]])
            XCTAssertEqual(journal.moves.filter { $0.failure != nil }.count, 3)
            XCTAssertEqual(journal.moves[1].failure, "Исходный путь занят.")
            XCTAssertEqual(try Data(contentsOf: originals[0]), Data([0]))
            XCTAssertEqual(try Data(contentsOf: occupiedDestination), Data([1]))
            XCTAssertEqual(try Data(contentsOf: originals[1]), Data([2]))
            XCTAssertEqual(try Data(contentsOf: changedDestination), Data([3]))
            XCTAssertFalse(manager.fileExists(atPath: originals[3].path))

            try manager.removeItem(at: originals[1])
            XCTAssertEqual(journal.restore().map(\.original), [originals[1]])
            XCTAssertEqual(try Data(contentsOf: originals[1]), Data([0]))
            XCTAssertTrue(journal.moves[0].restored)
            XCTAssertNil(journal.moves[1].failure)
        }
    }

    func testResizeUsesDisplayedOrientationAndDoesNotOverwriteOriginalOrExistingCopy() throws {
        try withFolder { folder in
            let date = "2025:01:02 03:04:05"
            let url = try makeImage("photo.jpg", in: folder, offset: 0, type: .jpeg, width: 256, height: 128,
                                    properties: [
                                        kCGImagePropertyOrientation: CGImagePropertyOrientation.right.rawValue,
                                        kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: date],
                                    ])
            let existing = folder.appendingPathComponent("PHOTO_55X110.JPG")
            let contents = Data("existing".utf8)
            try contents.write(to: existing)
            let originalBytes = try Data(contentsOf: url)
            let resize = try PhotoResize(photo: Photo(url: url))
            XCTAssertEqual(resize.original.width, 128)
            XCTAssertEqual(resize.original.height, 256)
            XCTAssertEqual(resize.targetSize(pixels: 55, along: .width), resize.targetSize(pixels: 110, along: .height))

            let copy = try resize.apply(.custom(pixels: 110, axis: .height)).copy
            XCTAssertEqual(copy.name, "photo_55x110_2.jpg")
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(copy.url as CFURL, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertEqual(image.width, 55)
            XCTAssertEqual(image.height, 110)
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            XCTAssertEqual(properties?[kCGImagePropertyOrientation] as? UInt32 ?? 1, 1)
            let exif = properties?[kCGImagePropertyExifDictionary] as? [CFString: Any]
            XCTAssertEqual(exif?[kCGImagePropertyExifDateTimeOriginal] as? String, date)
            XCTAssertEqual(try Data(contentsOf: url), originalBytes)
            XCTAssertEqual(try Data(contentsOf: existing), contents)
        }
    }

    func testResizeKeepsFormatAndWritesExactPixelDimensions() throws {
        try withFolder { folder in
            for (type, ext) in [(UTType.png, "png"), (.heic, "heic"), (.tiff, "tiff")] {
                let url = try makeImage("original.\(ext)", in: folder, offset: 0, type: type, width: 256, height: 128)
                let resize = try PhotoResize(photo: Photo(url: url))
                let copy = try resize.apply(.custom(pixels: 321, axis: .width)).copy
                let source = try XCTUnwrap(CGImageSourceCreateWithURL(copy.url as CFURL, nil))
                XCTAssertEqual(CGImageSourceGetType(source) as String?, type.identifier)
                let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
                XCTAssertEqual(image.width, 321)
                XCTAssertEqual(image.height, 161)
            }
        }
    }

    func testResizeDoesNotWriteCopiesForInvalidSizesOrChangedFiles() throws {
        try withFolder { folder in
            let url = try makeImage("original.png", in: folder, offset: 0)
            let resize = try PhotoResize(photo: Photo(url: url))
            XCTAssertNil(resize.targetSize(pixels: 0, along: .width))
            XCTAssertNil(resize.targetSize(pixels: 10_000, along: .width))
            XCTAssertThrowsError(try resize.apply(.custom(pixels: 256, axis: .width)))

            let changed = Data("changed".utf8)
            try changed.write(to: url, options: .atomic)
            XCTAssertThrowsError(try resize.apply(.custom(pixels: 128, axis: .width)))
            XCTAssertEqual(try Data(contentsOf: url), changed)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [url.lastPathComponent])
        }
    }

    func testResizePresetPublishesSmallerCopyBeforeTrashingOriginal() throws {
        try withFolder { folder in
            let url = try makeImage("original.jpg", in: folder, offset: 0, type: .jpeg, width: 256, height: 128)
            var photo = try Photo(url: url)
            photo.keep = true
            photo.rating = 4
            let resize = try PhotoResize(photo: photo)
            let options = PhotoResize.Options.preset(.balanced)
            XCTAssertEqual(resize.targetSize(for: options)?.width, 128)
            XCTAssertEqual(resize.targetSize(for: options)?.height, 64)
            let manager = FileManager.default
            let copyURL = folder.appendingPathComponent("original_128x64.jpg")

            let failed = try resize.apply(options, keepingOriginal: false) { original in
                XCTAssertEqual(original.url, url)
                XCTAssertLessThan(try XCTUnwrap(Photo(url: copyURL).byteCount), try XCTUnwrap(photo.byteCount))
                throw CocoaError(.fileWriteNoPermission)
            }
            XCTAssertNotNil(failed.trashFailure)
            XCTAssertFalse(failed.replacedOriginal)
            XCTAssertTrue(manager.fileExists(atPath: url.path))
            XCTAssertTrue(manager.fileExists(atPath: copyURL.path))

            let trashURL = folder.appendingPathComponent(".trash-test")
            let result = try resize.apply(options, keepingOriginal: false) { original in
                try manager.moveItem(at: original.url, to: trashURL)
                return trashURL
            }
            XCTAssertTrue(result.replacedOriginal)
            XCTAssertTrue(result.copy.keep)
            XCTAssertEqual(result.copy.rating, 4)
            XCTAssertTrue(manager.fileExists(atPath: result.copy.url.path))
            XCTAssertFalse(manager.fileExists(atPath: url.path))
            XCTAssertEqual(result.move?.destination, trashURL)
        }
    }

    func testSingleResizePreparesComparisonAndKeepsOriginalUntilReplacement() throws {
        try withFolder { folder in
            let original = try Photo(url: makeImage("photo.jpg", in: folder, offset: 0, type: .jpeg, width: 256, height: 128))
            let resize = try PhotoResize(photo: original)
            let result = try PhotoCopies.resize(resize, using: .custom(pixels: 128, axis: .width), requiresSavings: true)
            let copy = try XCTUnwrap(result.copies.first)
            let replacement = try XCTUnwrap(result.replacementBatches.first)
            XCTAssertEqual(replacement.photos.map(\.id), [original.id])
            XCTAssertEqual(replacement.retained.map(\.id), [copy.id])
            XCTAssertNoThrow(try original.verifyUnchanged())
            let images = try PhotoResize.comparisonImages(original: original, copy: copy)
            XCTAssertEqual(images.before.width, 128)
            XCTAssertEqual(images.after.width, 128)
        }
    }

    func testSingleResizeAllowsLargerCustomCopyOnlyWhenKeepingOriginal() throws {
        try withFolder { folder in
            let url = try makeImage("original.png", in: folder, offset: 0, width: 64, height: 64)
            let resize = try PhotoResize(photo: Photo(url: url))
            let options = PhotoResize.Options.custom(pixels: 512, axis: .width)
            XCTAssertThrowsError(try PhotoCopies.resize(resize, using: options, requiresSavings: true))
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [url.lastPathComponent])

            let result = try PhotoCopies.resize(resize, using: options, requiresSavings: false)
            let copy = try XCTUnwrap(result.copies.first)
            let images = try PhotoResize.comparisonImages(original: resize.photo, copy: copy)
            XCTAssertEqual(images.before.width, 512)
            XCTAssertEqual(images.after.width, 512)
            XCTAssertNoThrow(try resize.photo.verifyUnchanged())
        }
    }

    func testResizeRejectsLargerReplacementWithoutPublishingOrTrashing() throws {
        try withFolder { folder in
            let url = try makeImage("original.png", in: folder, offset: 0, width: 64, height: 64)
            let resize = try PhotoResize(photo: Photo(url: url))
            XCTAssertThrowsError(try resize.apply(.custom(pixels: 512, axis: .width), keepingOriginal: false) { _ in
                XCTFail("Larger copies must not replace the original")
                return nil
            })
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [url.lastPathComponent])
        }
    }

    func testRotationPersistsWithoutChangingPixelsOrReviewMarks() throws {
        try withFolder { folder in
            let date = "2025:01:02 03:04:05"
            let url = try makeImage("photo.jpg", in: folder, offset: 0, type: .jpeg, properties: [
                kCGImagePropertyOrientation: CGImagePropertyOrientation.upMirrored.rawValue,
                kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: date],
            ])
            var photo = try Photo(url: url)
            photo.keep = true
            photo.rating = 4
            photo.isReviewed = true
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            let pixels = try XCTUnwrap(image.dataProvider?.data) as Data

            let rotated = try photo.rotate(.right)
            XCTAssertTrue(rotated.keep)
            XCTAssertEqual(rotated.rating, 4)
            XCTAssertTrue(rotated.isReviewed)
            XCTAssertNoThrow(try rotated.verifyUnchanged())
            XCTAssertThrowsError(try photo.verifyUnchanged())
            let saved = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
            let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(saved, 0, nil) as? [CFString: Any])
            XCTAssertEqual(properties[kCGImagePropertyOrientation] as? UInt32, CGImagePropertyOrientation.rightMirrored.rawValue)
            let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
            XCTAssertEqual(exif?[kCGImagePropertyExifDateTimeOriginal] as? String, date)
            let savedImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(saved, 0, nil))
            XCTAssertEqual(try XCTUnwrap(savedImage.dataProvider?.data) as Data, pixels)

            _ = try Photo(url: url).rotate(.left)
            let restored = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
            let original = CGImageSourceCopyPropertiesAtIndex(restored, 0, nil) as? [CFString: Any]
            XCTAssertEqual(original?[kCGImagePropertyOrientation] as? UInt32, CGImagePropertyOrientation.upMirrored.rawValue)
        }
    }

    func testPreviewRotationDoesNotModifyFileAndSurvivesRefreshOfUnchangedPhoto() throws {
        try withFolder { folder in
            let url = try makeImage("photo.jpg", in: folder, offset: 0, type: .jpeg)
            let before = try Data(contentsOf: url)
            var photo = try XCTUnwrap(PhotoFolder.load(folder).first)
            photo.rotatePreview(.left)
            XCTAssertEqual(photo.previewQuarterTurns, 3)
            XCTAssertNoThrow(try photo.verifyUnchanged())
            XCTAssertEqual(try Data(contentsOf: url), before)

            _ = try makeImage("added.jpg", in: folder, offset: 1, type: .jpeg)
            let refreshed = try XCTUnwrap(PhotoFolder.updates(from: PhotoFolder.load(folder), preserving: [photo]))
            var samePhoto = try XCTUnwrap(refreshed.first { $0.id == photo.id })
            XCTAssertEqual(samePhoto.previewQuarterTurns, 3)
            samePhoto.rotatePreview(.right)
            XCTAssertEqual(samePhoto.previewQuarterTurns, 0)
        }
    }

    func testSavingRotationUsesTheDisplayedOrientationAndClearsPreviewRotation() throws {
        try withFolder { folder in
            let url = try makeImage("photo.jpg", in: folder, offset: 0, type: .jpeg)
            let before = try Data(contentsOf: url)
            var photo = try Photo(url: url)
            photo.rotatePreview(.right)

            let cancelled = try photo.rotate(.left)
            XCTAssertEqual(cancelled.previewQuarterTurns, 0)
            XCTAssertEqual(try Data(contentsOf: url), before)

            let saved = try photo.rotate(.right)
            XCTAssertEqual(saved.previewQuarterTurns, 0)
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
            let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
            XCTAssertEqual(properties[kCGImagePropertyOrientation] as? UInt32, CGImagePropertyOrientation.down.rawValue)
        }
    }

    func testRotationLeavesUnsupportedOrChangedFilesUntouched() throws {
        try withFolder { folder in
            let bmp = try makeImage("photo.bmp", in: folder, offset: 0, type: .bmp)
            let before = try Data(contentsOf: bmp)
            XCTAssertThrowsError(try Photo(url: bmp).rotate(.left))
            XCTAssertEqual(try Data(contentsOf: bmp), before)

            let jpg = try makeImage("photo.jpg", in: folder, offset: 0, type: .jpeg)
            let stalePhoto = try Photo(url: jpg)
            try before.write(to: jpg)
            XCTAssertThrowsError(try stalePhoto.rotate(.right))
            XCTAssertEqual(try Data(contentsOf: jpg), before)
        }
    }

    func testMetadataRemovalStripsCaptureAndAuthorDataAndKeepsDisplayedSizeAndReview() throws {
        try withFolder { folder in
            let xmpPath = "xmp:CreatorTool" as CFString
            let url = try makePhotoWithMetadata(in: folder)
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
            let original = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
            XCTAssertNotNil(original[kCGImagePropertyGPSDictionary])
            XCTAssertNotNil(original[kCGImagePropertyIPTCDictionary])
            let originalXMP = try XCTUnwrap(CGImageSourceCopyMetadataAtIndex(source, 0, nil))
            XCTAssertEqual(CGImageMetadataCopyStringValueWithPath(originalXMP, nil, xmpPath) as String?, "Private tool")
            let originalImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            let originalPixels = try XCTUnwrap(originalImage.dataProvider?.data) as Data

            var photo = try Photo(url: url)
            photo.keep = true
            photo.rating = 4
            photo.isReviewed = true
            photo.rotatePreview(.left)
            let result = PhotoMetadataRemoval.apply([photo])
            XCTAssertTrue(result.failures.isEmpty, result.failures.joined(separator: "\n"))
            let updated = try XCTUnwrap(result.updated[photo.id])
            XCTAssertEqual(updated.url, url)
            XCTAssertTrue(updated.keep)
            XCTAssertEqual(updated.rating, 4)
            XCTAssertTrue(updated.isReviewed)
            XCTAssertEqual(updated.previewQuarterTurns, 3)
            XCTAssertNoThrow(try updated.verifyUnchanged())
            XCTAssertThrowsError(try photo.verifyUnchanged())

            let output = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
            let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(output, 0, nil) as? [CFString: Any])
            XCTAssertEqual(properties[kCGImagePropertyPixelWidth] as? Int, 240)
            XCTAssertEqual(properties[kCGImagePropertyPixelHeight] as? Int, 160)
            XCTAssertEqual(properties[kCGImagePropertyOrientation] as? UInt32,
                           CGImagePropertyOrientation.rightMirrored.rawValue)
            let cleanedImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(output, 0, nil))
            XCTAssertEqual(try XCTUnwrap(cleanedImage.dataProvider?.data) as Data, originalPixels)
            XCTAssertNil(properties[kCGImagePropertyGPSDictionary])
            XCTAssertNil(properties[kCGImagePropertyIPTCDictionary])
            let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
            let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
            XCTAssertNil(tiff?[kCGImagePropertyTIFFMake])
            XCTAssertNil(tiff?[kCGImagePropertyTIFFModel])
            XCTAssertNil(exif?[kCGImagePropertyExifDateTimeOriginal])
            let xmp = CGImageSourceCopyMetadataAtIndex(output, 0, nil)
            XCTAssertNil(xmp.flatMap { CGImageMetadataCopyStringValueWithPath($0, nil, xmpPath) })
        }
    }

    func testMetadataRemovalBatchLeavesStaleAndMultiFrameFilesUntouched() throws {
        try withFolder { folder in
            let png = try makeImage("good.png", in: folder, offset: 0, width: 64, height: 64)
            let heic = try makeImage("good.heic", in: folder, offset: 0, type: .heic, width: 64, height: 64,
                properties: [kCGImagePropertyGPSDictionary: [
                    kCGImagePropertyGPSLatitude: 51.5, kCGImagePropertyGPSLatitudeRef: "N",
                ]])
            let tiff = try makeImage("good.tiff", in: folder, offset: 0, type: .tiff, width: 64, height: 64,
                properties: [kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "Private model"]])
            let urls = [png, heic, tiff]
            func properties(of url: URL) throws -> [CFString: Any] {
                let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
                return try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
            }
            XCTAssertNotNil(try properties(of: heic)[kCGImagePropertyGPSDictionary])
            let originalTIFF = try properties(of: tiff)[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
            XCTAssertEqual(originalTIFF?[kCGImagePropertyTIFFModel] as? String, "Private model")
            let tiffData = try Data(contentsOf: tiff)
            let stale = try Photo(url: makeImage("changed.png", in: folder, offset: 0))
            let changedData = Data([1, 2, 3])
            try changedData.write(to: stale.url)

            let multiURL = folder.appendingPathComponent("pages.tiff")
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(urls[0] as CFURL, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(multiURL as CFURL,
                                                                           UTType.tiff.identifier as CFString, 2, nil))
            CGImageDestinationAddImage(destination, image, nil)
            CGImageDestinationAddImage(destination, image, nil)
            XCTAssertTrue(CGImageDestinationFinalize(destination))
            let multiData = try Data(contentsOf: multiURL)
            let result = PhotoMetadataRemoval.apply(try [stale, Photo(url: multiURL)] + urls.map(Photo.init(url:)))
            let tiffUpdated = result.updated[tiff] != nil
            XCTAssertEqual(Set(result.updated.keys).subtracting([tiff]), [png, heic], result.failures.joined(separator: "\n"))
            XCTAssertEqual(result.failures.count, tiffUpdated ? 2 : 3)
            XCTAssertNil(try properties(of: heic)[kCGImagePropertyGPSDictionary])
            if tiffUpdated {
                let cleanedTIFF = try properties(of: tiff)[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
                XCTAssertNil(cleanedTIFF?[kCGImagePropertyTIFFModel])
            } else {
                XCTAssertTrue(result.failures.contains { $0.hasPrefix("good.tiff:") })
                XCTAssertEqual(try Data(contentsOf: tiff), tiffData)
            }
            XCTAssertEqual(try Data(contentsOf: multiURL), multiData)
            XCTAssertEqual(try Data(contentsOf: stale.url), changedData)
        }
    }

    func testConfiguredExportResizesAndKeepsMetadataOnlyWhenRequested() throws {
        try withFolder { folder in
            let url = try makePhotoWithMetadata(in: folder)
            let photo = try Photo(url: url)
            let originalBytes = try Data(contentsOf: url)
            let destination = folder.appendingPathComponent("export", isDirectory: true)
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)

            let kept = try PhotoCopies.export([photo], to: destination,
                                             options: .init(format: .jpeg(quality: 85), compression: .balanced))
            XCTAssertTrue(kept.failures.isEmpty, kept.failures.joined(separator: "\n"))
            let keptURL = try XCTUnwrap(kept.copies.first?.url)
            let keptSource = try XCTUnwrap(CGImageSourceCreateWithURL(keptURL as CFURL, nil))
            let keptProperties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(keptSource, 0, nil) as? [CFString: Any])
            XCTAssertEqual(keptProperties[kCGImagePropertyPixelWidth] as? Int, 120)
            XCTAssertEqual(keptProperties[kCGImagePropertyPixelHeight] as? Int, 80)
            XCTAssertEqual(keptProperties[kCGImagePropertyOrientation] as? UInt32, CGImagePropertyOrientation.rightMirrored.rawValue)
            XCTAssertNotNil(keptProperties[kCGImagePropertyGPSDictionary])
            XCTAssertNotNil(keptProperties[kCGImagePropertyIPTCDictionary])
            let keptEXIF = keptProperties[kCGImagePropertyExifDictionary] as? [CFString: Any]
            XCTAssertEqual(keptEXIF?[kCGImagePropertyExifDateTimeOriginal] as? String, "2025:01:02 03:04:05")
            let keptXMP = try XCTUnwrap(CGImageSourceCopyMetadataAtIndex(keptSource, 0, nil))
            XCTAssertEqual(CGImageMetadataCopyStringValueWithPath(keptXMP, nil, "xmp:CreatorTool" as CFString)
                               as String?, "Private tool")

            let stripped = try PhotoCopies.export([photo], to: destination,
                                                 options: .init(format: .jpeg(quality: 85), compression: .balanced,
                                                                includesMetadata: false))
            XCTAssertTrue(stripped.failures.isEmpty, stripped.failures.joined(separator: "\n"))
            let privateURL = try XCTUnwrap(stripped.copies.first?.url)
            XCTAssertNotEqual(keptURL, privateURL)
            let privateSource = try XCTUnwrap(CGImageSourceCreateWithURL(privateURL as CFURL, nil))
            let privateProperties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(privateSource, 0, nil) as? [CFString: Any])
            XCTAssertEqual(privateProperties[kCGImagePropertyPixelWidth] as? Int, 80)
            XCTAssertEqual(privateProperties[kCGImagePropertyPixelHeight] as? Int, 120)
            XCTAssertNil(privateProperties[kCGImagePropertyGPSDictionary])
            XCTAssertEqual(try Data(contentsOf: url), originalBytes)
        }
    }

    func testConfiguredExportCanConvertFormatWithoutChangingResolution() throws {
        try withFolder { folder in
            let photo = try Photo(url: makeImage("image.png", in: folder, offset: 0, width: 81, height: 40))
            let destination = folder.appendingPathComponent("export", isDirectory: true)
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
            let result = try PhotoCopies.export([photo], to: destination,
                                               options: .init(format: .jpeg(quality: 70)))
            XCTAssertTrue(result.failures.isEmpty, result.failures.joined(separator: "\n"))
            let copy = try XCTUnwrap(result.copies.first)
            XCTAssertEqual(copy.url.pathExtension, "jpg")
            let output = try XCTUnwrap(CGImageSourceCreateWithURL(copy.url as CFURL, nil))
            XCTAssertEqual(CGImageSourceGetType(output) as String?, UTType.jpeg.identifier)
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(output, 0, nil))
            XCTAssertEqual(image.width, 81)
            XCTAssertEqual(image.height, 40)
            XCTAssertNoThrow(try photo.verifyUnchanged())
        }
    }

    func testExportWithoutMetadataKeepsOriginalPixelsWithoutCompression() throws {
        try withFolder { folder in
            let url = try makePhotoWithMetadata(in: folder)
            let photo = try Photo(url: url)
            let destination = folder.appendingPathComponent("export", isDirectory: true)
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
            let before = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
            let beforeImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(before, 0, nil))
            let pixels = try XCTUnwrap(beforeImage.dataProvider?.data)
            let result = try PhotoCopies.export([photo], to: destination,
                                                options: .init(includesMetadata: false))
            XCTAssertTrue(result.failures.isEmpty, result.failures.joined(separator: "\n"))
            let copy = try XCTUnwrap(result.copies.first)
            let after = try XCTUnwrap(CGImageSourceCreateWithURL(copy.url as CFURL, nil))
            let afterImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(after, 0, nil))
            let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(after, 0, nil) as? [CFString: Any])
            XCTAssertEqual(try XCTUnwrap(afterImage.dataProvider?.data) as Data, pixels as Data)
            XCTAssertNil(properties[kCGImagePropertyGPSDictionary])
            XCTAssertNoThrow(try photo.verifyUnchanged())
        }
    }

    func testExportCompressionScalesEachPhotoByTheSharedPreset() throws {
        try withFolder { folder in
            let photos = try [
                makeImage("wide.png", in: folder, offset: 0, width: 320, height: 160),
                makeImage("tall.png", in: folder, offset: 0, width: 64, height: 128),
            ].map(Photo.init(url:))
            let destination = folder.appendingPathComponent("export", isDirectory: true)
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
            let copies = try PhotoCopies.export(photos, to: destination, options: .init(compression: .compact))
            XCTAssertTrue(copies.failures.isEmpty, copies.failures.joined(separator: "\n"))
            XCTAssertEqual(copies.copies.map(\.name), photos.map(\.name))
            for (copy, expected) in zip(copies.copies, [(80, 40), (16, 32)]) {
                let source = try XCTUnwrap(CGImageSourceCreateWithURL(copy.url as CFURL, nil))
                let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
                XCTAssertEqual(image.width, expected.0)
                XCTAssertEqual(image.height, expected.1)
            }
        }
    }

    func testExactMatchesUseFileContentsNotNamesOrSizes() throws {
        try withFolder { folder in
            let first = try makeFile("original.jpg", in: folder)
            let copy = try makeFile("copy.jpg", in: folder)
            let different = try makeFile("other.jpg", in: folder)
            try Data([1]).write(to: different)
            let photos = try [first, different, copy].map(Photo.init(url:))

            let result = try PhotoMatches.scan(photos, for: .duplicates)
            XCTAssertEqual(result.groups.map { $0.photos.map(\.id) }, [[first, copy]])
            XCTAssertTrue(result.failures.isEmpty)
        }
    }

    func testVisualDuplicatesAcrossFormatsSizesRotationsAndFrames() throws {
        try withFolder { folder in
            let original = try makeImage("scene.jpg", in: folder, offset: 0, type: .jpeg, height: 192)
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(original as CFURL, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            let variants: [(String, UTType, Int, Int, (CGContext) -> Void)] = [
                ("scene.heic", .heic, 256, 192, { $0.draw(image, in: CGRect(x: 0, y: 0, width: 256, height: 192)) }),
                ("small.jpg", .jpeg, 128, 96, { $0.draw(image, in: CGRect(x: 0, y: 0, width: 128, height: 96)) }),
                ("rotated.png", .png, 192, 256, {
                    $0.translateBy(x: 192, y: 0)
                    $0.rotate(by: .pi / 2)
                    $0.draw(image, in: CGRect(x: 0, y: 0, width: 256, height: 192))
                }),
                ("screenshot.png", .png, 322, 270, {
                    $0.setFillColor(gray: 0.12, alpha: 1)
                    $0.fill(CGRect(x: 0, y: 0, width: 322, height: 270))
                    $0.draw(image, in: CGRect(x: 22, y: 50, width: 256, height: 192))
                }),
            ]
            for (name, type, width, height, draw) in variants {
                let context = try XCTUnwrap(CGContext(
                    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                ))
                draw(context)
                let variant = folder.appendingPathComponent(name)
                let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(
                    variant as CFURL, type.identifier as CFString, 1, nil
                ))
                CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
                XCTAssertTrue(CGImageDestinationFinalize(destination))
                let photos = try [variant, original].map(Photo.init(url:))
                let result = try PhotoMatches.scan(photos, for: .visualDuplicates)
                XCTAssertEqual(result.groups.map { Set($0.photos.map(\.id)) }, [Set([original, variant])], name)
                XCTAssertTrue(result.failures.isEmpty, name)
                XCTAssertTrue(try PhotoMatches.scan(photos, for: .duplicates).groups.isEmpty, name)
            }
        }
    }

    func testVisualDuplicatesExcludeExactOnlyGroupsAndDifferentFrames() throws {
        try withFolder { folder in
            let first = try makeImage("scene.png", in: folder, offset: 0)
            let exactCopy = folder.appendingPathComponent("exact.png")
            try FileManager.default.copyItem(at: first, to: exactCopy)
            let shifted = try makeImage("reframed.png", in: folder, offset: 24)
            let unrelated = try makeImage("checker.png", in: folder, offset: nil)
            let broken = try makeFile("broken.jpg", in: folder)
            let photos = try [first, exactCopy, shifted, unrelated, broken].map(Photo.init(url:))
            let result = try PhotoMatches.scan(photos, for: .visualDuplicates)
            XCTAssertTrue(result.groups.isEmpty)
            XCTAssertEqual(result.failures.count, 1)
            XCTAssertTrue(result.failures.first?.hasPrefix("broken.jpg:") == true)

            let reencoded = try makeImage("scene.jpg", in: folder, offset: 0, type: .jpeg)
            let mixed = try PhotoMatches.scan(photos + [Photo(url: reencoded)], for: .visualDuplicates)
            let group = try XCTUnwrap(mixed.groups.first)
            XCTAssertEqual(mixed.groups.count, 1)
            XCTAssertEqual(Set(group.photos.map(\.id)), [first, exactCopy, reencoded])
            XCTAssertTrue(group.initialSelection(for: .visualDuplicates).isEmpty)
            XCTAssertNil(group.cleanup(keeping: [], for: .visualDuplicates))
        }
    }

    func testSimilarMatchesGroupShiftedImagesButNotAnUnrelatedImage() throws {
        try withFolder { folder in
            let first = try makeImage("scene.png", in: folder, offset: 0)
            let shifted = try makeImage("shifted.png", in: folder, offset: 5)
            let different = try makeImage("different.png", in: folder, offset: nil)
            let broken = try makeFile("broken.jpg", in: folder)
            let copy = folder.appendingPathComponent("copy.png")
            try FileManager.default.copyItem(at: first, to: copy)
            let photos = try [first, different, shifted, broken, copy].map(Photo.init(url:))

            let result = try PhotoMatches.scan(photos, for: .similar)
            XCTAssertEqual(result.groups.map { Set($0.photos.map(\.id)) }, [Set([first, copy, shifted])])
            XCTAssertEqual(result.failures.count, 1)
            XCTAssertTrue(result.failures.first?.hasPrefix("broken.jpg:") == true)
        }
    }

    func testSimilarSearchRegroupsWhenStrictnessChanges() async throws {
        try await withAsyncFolder { folder in
            let first = try makeImage("scene.png", in: folder, offset: 0)
            let shifted = try makeImage("shifted.png", in: folder, offset: 12)
            let search = try PhotoMatches.prepareSimilarSearch([first, shifted].map(Photo.init(url:)))

            let strict = try await search.matches(for: .init(strictness: .strict))
            let loose = try await search.matches(for: .init(strictness: .loose))
            XCTAssertTrue(strict.groups.isEmpty)
            XCTAssertEqual(loose.groups.map { $0.photos.map(\.id) }, [[first, shifted]])
        }
    }

    func testSimilarSearchLimitsWholeGroupCaptureSpanAndExcludesUndatedPhotos() async throws {
        try await withAsyncFolder { folder in
            func datedPhoto(_ name: String, _ time: String) throws -> URL {
                try makeImage(name, in: folder, offset: 0, type: .jpeg, properties: [
                    kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:12:29 \(time)"],
                ])
            }
            let middle = try datedPhoto("middle.jpg", "10:01:00")
            let early = try datedPhoto("early.jpg", "10:00:00")
            let late = try datedPhoto("late.jpg", "10:01:01")
            let undated = try makeImage("undated.jpg", in: folder, offset: 0, type: .jpeg)
            let search = try PhotoMatches.prepareSimilarSearch([middle, early, late, undated].map(Photo.init(url:)))

            let narrow = try await search.matches(for: .init(captureWindow: .oneMinute))
            XCTAssertEqual(narrow.groups.map { $0.photos.map(\.id) }, [[middle, early]])
            XCTAssertTrue(narrow.failures.isEmpty)
            let wider = try await search.matches(for: .init(captureWindow: .tenMinutes))
            XCTAssertEqual(wider.groups.map { $0.photos.map(\.id) }, [[middle, early, late]])
            let unlimited = try await search.matches(for: .init())
            XCTAssertEqual(unlimited.groups.map { $0.photos.map(\.id) }, [[middle, early, late, undated]])
        }
    }

    func testDuplicatePolicyPrefersUniqueRatingButRespectsKeepMarks() throws {
        try withFolder { folder in
            var first = try Photo(url: makeFile("first.jpg", in: folder))
            var second = try Photo(url: makeFile("second.jpg", in: folder))
            let policy = DuplicateKeepPolicy.rating
            XCTAssertEqual(policy.recommend(in: PhotoGroup(photos: [first, second])), .noMatch)
            second.rating = 4
            XCTAssertEqual(policy.recommend(in: PhotoGroup(photos: [first, second])), .preferred(second.id))
            first.rating = 4
            XCTAssertEqual(policy.recommend(in: PhotoGroup(photos: [first, second])), .tied)
            first.keep = true
            second.rating = 5
            XCTAssertEqual(policy.recommend(in: PhotoGroup(photos: [first, second])), .protected)
        }
    }

    func testDuplicatePolicyUsesPixelAreaAndDetectsRAWByContent() throws {
        try withFolder { folder in
            let wide = try Photo(url: makeImage("wide.png", in: folder, offset: 0, width: 256, height: 80))
            let large = try Photo(url: makeImage("large.dng", in: folder, offset: 0, width: 160, height: 160))
            let group = PhotoGroup(photos: [wide, large])
            let metadata = Dictionary(uniqueKeysWithValues: group.photos.map {
                (PhotoSortMetadata.Key($0), PhotoSortMetadata(photo: $0))
            })
            XCTAssertEqual(DuplicateKeepPolicy.resolution.recommend(in: group, metadata: metadata), .preferred(large.id))
            XCTAssertEqual(DuplicateKeepPolicy.resolution.recommend(in: group), .noMatch)
            XCTAssertEqual(DuplicateKeepPolicy.raw.recommend(in: group, metadata: metadata), .noMatch)
        }
    }

    func testDuplicatePolicyPrefersFolderDescendantsWithoutMatchingSiblingPrefixes() throws {
        try withFolder { folder in
            let archive = folder.appendingPathComponent("Archive", isDirectory: true)
            let nested = archive.appendingPathComponent("2026", isDirectory: true)
            let sibling = folder.appendingPathComponent("Archive old", isDirectory: true)
            for directory in [nested, sibling] {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            let accepted = try Photo(url: makeFile("photo.jpg", in: nested))
            let outside = try Photo(url: makeFile("photo.jpg", in: sibling))
            let group = PhotoGroup(photos: [outside, accepted])
            XCTAssertEqual(DuplicateKeepPolicy.folder.recommend(in: group, preferredFolder: archive), .preferred(accepted.id))
            XCTAssertEqual(DuplicateKeepPolicy.folder.recommend(in: group, preferredFolder: folder), .tied)
            XCTAssertEqual(DuplicateKeepPolicy.folder.recommend(in: group), .noMatch)
        }
    }

    func testGroupCleanupRequiresSurvivorsAndRespectsExistingKeepMarks() throws {
        try withFolder { folder in
            let urls = try (1...4).map { try makeFile("photo\($0).jpg", in: folder) }
            var photos = try urls.map(Photo.init(url:))
            photos[1].rating = 5
            XCTAssertEqual(PhotoGroup(photos: photos).initialSelection(for: .duplicates), [urls[1]])
            photos[0].keep = true
            photos[2].keep = true
            let group = PhotoGroup(photos: photos)

            XCTAssertNil(PhotoGroup(photos: [photos[1], photos[3]]).cleanup(keeping: [], for: .duplicates))
            XCTAssertNil(PhotoGroup(photos: [photos[1], photos[3]]).cleanup(keeping: [], for: .similar))
            XCTAssertNil(group.cleanup(keeping: [urls[1]], for: .duplicates))
            XCTAssertEqual(group.cleanup(keeping: [], for: .duplicates)?.retained.map(\.id), [urls[0], urls[2]])
            XCTAssertEqual(group.cleanup(keeping: [urls[1]], for: .similar)?.photos.map(\.id), [urls[3]])
        }
    }

    func testMatchGroupRetryExcludesAlreadyMovedPhotos() throws {
        try withFolder { folder in
            let moved = try makeFile("moved.jpg", in: folder)
            let kept = try makeFile("kept.jpg", in: folder)
            let failed = try makeFile("failed.jpg", in: folder)
            let group = PhotoGroup(photos: try [moved, kept, failed].map(Photo.init(url:)))

            let remaining = try XCTUnwrap(group.removingMovedPhotos([moved]))
            for kind in [MatchKind.duplicates, .similar] {
                let retry = try XCTUnwrap(remaining.cleanup(keeping: [kept], for: kind))
                XCTAssertEqual(retry.photos.map(\.id), [failed])
                XCTAssertEqual(retry.retained.map(\.id), [kept])
            }
        }
    }

    func testCleanupLeavesGroupAloneIfRetainedPhotoDisappears() throws {
        try withFolder { folder in
            let kept = try makeFile("kept.jpg", in: folder)
            let extra = try makeFile("extra.jpg", in: folder)
            let group = PhotoGroup(photos: try [kept, extra].map(Photo.init(url:)))
            let batch = try XCTUnwrap(group.cleanup(keeping: [kept], for: .duplicates))
            try FileManager.default.removeItem(at: kept)

            let result = batch.moveToTrash()
            XCTAssertTrue(result.moved.isEmpty)
            XCTAssertEqual(result.failures.count, 1)
            XCTAssertTrue(FileManager.default.fileExists(atPath: extra.path))
        }
    }

    func testIntegrityScanFindsEmptyMalformedAndTruncatedPhotos() throws {
        try withFolder { folder in
            let png = try makeImage("valid.png", in: folder, offset: 0)
            let jpeg = try makeImage("valid.jpg", in: folder, offset: 0, type: .jpeg)
            let tiff = try makeImage("valid.tiff", in: folder, offset: 0, type: .tiff)
            let truncatedPNG = folder.appendingPathComponent("truncated.png")
            let truncatedJPEG = folder.appendingPathComponent("truncated.jpg")
            let corruptedPNG = folder.appendingPathComponent("corrupted.png")
            let jpegWithTrailer = folder.appendingPathComponent("with-trailer.jpg")
            let pngData = try Data(contentsOf: png)
            let jpegData = try Data(contentsOf: jpeg)
            try pngData.prefix(pngData.count / 2).write(to: truncatedPNG)
            try jpegData.dropLast(2).write(to: truncatedJPEG)
            try (jpegData + Data(repeating: 0, count: 128 * 1024)).write(to: jpegWithTrailer)
            let imageData = try XCTUnwrap(pngData.range(of: Data("IDAT".utf8))).upperBound
            var damagedData = pngData
            damagedData[imageData + 6] ^= 0xff
            try damagedData.write(to: corruptedPNG)
            let empty = folder.appendingPathComponent("empty.jpg")
            try Data().write(to: empty)
            let malformed = try makeFile("malformed.png", in: folder)
            let unsupported = try makeFile("unknown.unrecognized-photo-format", in: folder)
            let photos = try [png, jpeg, tiff, jpegWithTrailer, truncatedPNG, truncatedJPEG,
                              corruptedPNG, empty, malformed, unsupported]
                .map(Photo.init(url:))

            let result = try PhotoIntegrity.scan(photos)

            XCTAssertEqual(result.suspects.map(\.id), [truncatedPNG, truncatedJPEG, corruptedPNG, empty, malformed])
            XCTAssertEqual(result.skipped.count, 1)
            XCTAssertTrue(result.skipped.first?.hasPrefix(unsupported.lastPathComponent) == true)
        }
    }

    func testIntegrityTrashSelectionIsExplicitAndExcludesProtectedAndChangedPhotos() throws {
        try withFolder { folder in
            let chosen = try makeFile("chosen.jpg", in: folder)
            let ignored = try makeFile("ignored.jpg", in: folder)
            let protected = try makeFile("protected.jpg", in: folder)
            let changed = try makeFile("changed.jpg", in: folder)
            var photos = try [chosen, ignored, protected, changed].map(Photo.init(url:))
            photos[2].keep = true
            try Data([1, 2]).write(to: changed)

            let result = try PhotoIntegrity.scan(photos)

            XCTAssertEqual(result.suspects.map(\.id), [chosen, ignored, protected])
            XCTAssertEqual(result.skipped.count, 1)
            XCTAssertTrue(result.skipped.first?.hasPrefix("changed.jpg:") == true)
            XCTAssertTrue(result.selectedForTrash([]).isEmpty)
            XCTAssertEqual(result.selectedForTrash([chosen, protected, changed]).map(\.id), [chosen])
            XCTAssertTrue(FileManager.default.fileExists(atPath: chosen.path))
        }
    }

    private func makeImage(
        _ name: String, in folder: URL, offset: CGFloat?, type: UTType = .png,
        width: Int = 256, height: Int = 256, properties: [CFString: Any]? = nil
    ) throws -> URL {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        if let offset {
            context.setFillColor(red: 0.2, green: 0.65, blue: 0.9, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.translateBy(x: offset, y: 0)
            context.setFillColor(red: 0.95, green: 0.75, blue: 0.15, alpha: 1)
            context.fillEllipse(in: CGRect(x: 160, y: 170, width: 55, height: 55))
            context.setFillColor(red: 0.1, green: 0.35, blue: 0.12, alpha: 1)
            context.move(to: CGPoint(x: -10, y: 0))
            context.addLines(between: [CGPoint(x: 85, y: 194), CGPoint(x: 155, y: 83),
                                       CGPoint(x: 195, y: 129), CGPoint(x: 266, y: 0)])
            context.closePath()
            context.fillPath()
        } else {
            for row in 0..<16 {
                for column in 0..<16 {
                    let shade: CGFloat = (row + column).isMultiple(of: 2) ? 0 : 1
                    context.setFillColor(red: shade, green: shade, blue: shade, alpha: 1)
                    context.fill(CGRect(x: column * 16, y: row * 16, width: 16, height: 16))
                }
            }
        }
        let url = folder.appendingPathComponent(name)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), properties as CFDictionary?)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    private func makePhotoWithMetadata(in folder: URL) throws -> URL {
        let url = try makeImage("photo.jpg", in: folder, offset: 0, type: .jpeg, width: 240, height: 160,
            properties: [
                kCGImagePropertyOrientation: CGImagePropertyOrientation.rightMirrored.rawValue,
                kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2025:01:02 03:04:05"],
                kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 51.5, kCGImagePropertyGPSLatitudeRef: "N"],
                kCGImagePropertyTIFFDictionary: [
                    kCGImagePropertyTIFFMake: "Private camera",
                    kCGImagePropertyTIFFModel: "Private model",
                ],
                kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCByline: ["Private author"]],
            ])
        // An independent JPEG APP1 packet gives the fixture XMP alongside EXIF and IPTC.
        let packet = Data("""
            http://ns.adobe.com/xap/1.0/\0<x:xmpmeta xmlns:x="adobe:ns:meta/">
            <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
            <rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmp:CreatorTool="Private tool"/>
            </rdf:RDF></x:xmpmeta>
            """.utf8)
        let length = packet.count + 2
        let marker = Data([0xFF, 0xE1, UInt8(length >> 8), UInt8(truncatingIfNeeded: length)]) + packet
        var bytes = try Data(contentsOf: url)
        bytes.insert(contentsOf: marker, at: 2)
        try bytes.write(to: url)
        return url
    }

    private func withFolder(_ body: (URL) throws -> Void) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        defer {
            do { try FileManager.default.removeItem(at: url) }
            catch { XCTFail("Unable to remove temporary folder: \(error)") }
        }
        try body(url)
    }

    private func withAsyncFolder(_ body: (URL) async throws -> Void) async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        defer {
            do { try FileManager.default.removeItem(at: url) }
            catch { XCTFail("Unable to remove temporary folder: \(error)") }
        }
        try await body(url)
    }

    private func makeFile(_ name: String, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data([0]).write(to: url)
        return url
    }
}
