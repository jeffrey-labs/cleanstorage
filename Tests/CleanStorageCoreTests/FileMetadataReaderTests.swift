import Foundation
import XCTest
@testable import CleanStorageCore

final class FileMetadataReaderTests: XCTestCase {
    func testReadsSizeAndIdentityForRegularFile() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("meta.txt")
        try TestSupport.write(file, string: "abcd")

        let metadata = try FileMetadataReader.read(url: file)
        XCTAssertEqual(metadata.path, file.path)
        XCTAssertEqual(metadata.logicalSize, 4)
        XCTAssertGreaterThan(metadata.allocatedSize, 0)
        XCTAssertFalse(metadata.volumeIdentifier.isEmpty)
        XCTAssertFalse(metadata.fileResourceIdentifier.isEmpty)
        XCTAssertFalse(metadata.isDirectory)
        XCTAssertFalse(metadata.isSymbolicLink)
        XCTAssertTrue(metadata.isRegularFile)
    }

    func testInjectedDetectorMarksFileDatalessWithoutReadingContent() throws {
        struct AlwaysDataless: DatalessDetecting {
            func isDataless(url: URL, values: URLResourceValues, bsdFlags: UInt32) -> Bool {
                true
            }
        }

        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("cloud.txt")
        try TestSupport.write(file, string: "secret")

        let metadata = try FileMetadataReader.read(url: file)
        XCTAssertTrue(AlwaysDataless().isDataless(url: file, values: metadata.resourceValues, bsdFlags: metadata.bsdFlags))
        XCTAssertFalse(SystemDatalessDetector().isDataless(url: file, values: metadata.resourceValues, bsdFlags: metadata.bsdFlags))
    }
}
