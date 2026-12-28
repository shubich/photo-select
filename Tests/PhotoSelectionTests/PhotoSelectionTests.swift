import Foundation
import XCTest
@testable import PhotoSelection

final class PhotoSelectionTests: XCTestCase {
    func testCleanupRulesProtectKeptPhotosAndExcludeUnratedPhotosFromRatingMode() throws {
        try withFolder { folder in
            let paths = try (1...4).map { try makeFile("photo\($0).jpg", in: folder) }
            var photos = try paths.map(Photo.init(url:))
            photos[0].keep = true
            photos[0].rating = 1
            photos[1].rating = 2
            photos[2].rating = 3

            XCTAssertEqual(CleanupRule.unmarked.candidates(in: photos).map(\.id), Array(paths.dropFirst()))
            XCTAssertEqual(CleanupRule.ratedAtMost(2).candidates(in: photos).map(\.id), [paths[1]])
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

    private func withFolder(_ body: (URL) throws -> Void) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        defer {
            do { try FileManager.default.removeItem(at: url) }
            catch { XCTFail("Unable to remove temporary folder: \(error)") }
        }
        try body(url)
    }

    private func makeFile(_ name: String, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data([0]).write(to: url)
        return url
    }
}
