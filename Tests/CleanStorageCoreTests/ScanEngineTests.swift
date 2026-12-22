import XCTest
@testable import CleanStorageCore

final class ScanEngineTests: XCTestCase {
    func testFindsIndependentDuplicatesAndReclaimableSpace() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try TestSupport.write(dir.appendingPathComponent("a.txt"), string: "duplicate-body")
        try TestSupport.write(dir.appendingPathComponent("b.txt"), string: "duplicate-body")
        try TestSupport.write(dir.appendingPathComponent("c.txt"), string: "unique")

        let result = try ScanEngine().scan(path: dir.path)
        XCTAssertEqual(result.groups.count, 1)
        XCTAssertEqual(result.scannedFileCount, 3)
        XCTAssertGreaterThan(result.reclaimableBytes, 0)
        XCTAssertEqual(result.groups[0].files.count, 2)
    }

    func testHardLinksStayGroupedWithZeroReclaimableBytes() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let original = dir.appendingPathComponent("original.txt")
        let linked = dir.appendingPathComponent("linked.txt")
        try TestSupport.write(original, string: "linked-body")
        try FileManager.default.linkItem(at: original, to: linked)

        let result = try ScanEngine().scan(path: dir.path)
        XCTAssertEqual(result.groups.count, 1)
        XCTAssertEqual(result.groups[0].files.count, 2)
        XCTAssertEqual(result.reclaimableBytes, 0)
    }

    func testHardLinkOutsideScanRootDoesNotCountAsReclaimable() throws {
        let scanRoot = try TestSupport.makeTempDirectory()
        let outside = try TestSupport.makeTempDirectory()
        defer {
            try? FileManager.default.removeItem(at: scanRoot)
            try? FileManager.default.removeItem(at: outside)
        }

        let inside = scanRoot.appendingPathComponent("inside.txt")
        let copy = scanRoot.appendingPathComponent("copy.txt")
        let outsideLink = outside.appendingPathComponent("outside.txt")
        try TestSupport.write(inside, string: "linked-body")
        try FileManager.default.linkItem(at: inside, to: outsideLink)
        try TestSupport.write(copy, string: "linked-body")

        let result = try ScanEngine().scan(path: scanRoot.path)
        XCTAssertEqual(result.groups.count, 1)
        XCTAssertEqual(result.reclaimableBytes, 0)
    }

    func testCloneCopyDoesNotDoubleCountWhenIdentifiersMatch() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let original = dir.appendingPathComponent("original.bin")
        let copy = dir.appendingPathComponent("copy.bin")
        try TestSupport.write(original, data: Data(repeating: 0x5A, count: 128_000))
        try FileManager.default.copyItem(at: original, to: copy)

        let records = try FileEnumerator().enumerate(path: dir.path).files
        let result = try ScanEngine().scan(path: dir.path)
        XCTAssertEqual(result.groups.count, 1)

        let ids = Set(records.compactMap(\.fileContentIdentifier))
        if ids.count == 1 {
            XCTAssertEqual(result.reclaimableBytes, 0)
        } else {
            XCTAssertGreaterThan(result.reclaimableBytes, 0)
        }
    }

    func testDatalessFilesAreReportedAndNotGrouped() throws {
        struct CloudDetector: DatalessDetecting {
            func isDataless(url: URL, values: URLResourceValues, bsdFlags: UInt32) -> Bool {
                url.lastPathComponent.hasPrefix("cloud-")
            }
        }

        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try TestSupport.write(dir.appendingPathComponent("cloud-a.txt"), string: "same")
        try TestSupport.write(dir.appendingPathComponent("cloud-b.txt"), string: "same")

        let result = try ScanEngine(datalessDetector: CloudDetector()).scan(path: dir.path)
        XCTAssertTrue(result.groups.isEmpty)
        XCTAssertEqual(result.dataless.count, 2)
        XCTAssertEqual(result.scannedFileCount, 0)
    }

    func testCancellationThrowsInterrupted() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try TestSupport.write(dir.appendingPathComponent("a.txt"), string: "abc")

        let cancellation = ScanCancellation()
        cancellation.cancel()
        XCTAssertThrowsError(try ScanEngine(cancellation: cancellation).scan(path: dir.path)) { error in
            XCTAssertEqual(error as? ScanFailure, .interrupted)
        }
    }

    func testScansOnlyRequestedFileKindsAndReportsKindSummary() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try TestSupport.write(dir.appendingPathComponent("photo1.jpg"), string: "img-bytes")
        try TestSupport.write(dir.appendingPathComponent("photo2.jpg"), string: "img-bytes")
        try TestSupport.write(dir.appendingPathComponent("song1.mp3"), string: "aud-bytes")
        try TestSupport.write(dir.appendingPathComponent("song2.mp3"), string: "aud-bytes")
        try TestSupport.write(dir.appendingPathComponent("clip1.mp4"), string: "vid-bytes")
        try TestSupport.write(dir.appendingPathComponent("clip2.mp4"), string: "vid-bytes")
        try TestSupport.write(dir.appendingPathComponent("note1.txt"), string: "doc-bytes")
        try TestSupport.write(dir.appendingPathComponent("note2.txt"), string: "doc-bytes")

        let result = try ScanEngine().scan(path: dir.path, includedKinds: [.image, .audio])
        XCTAssertEqual(result.scannedFileCount, 4)
        XCTAssertEqual(result.groups.count, 2)
        XCTAssertEqual(Set(result.kindSummary.map(\.kind)), [.image, .audio])
        let groupedPaths = result.groups.flatMap { $0.files.map(\.path) }
        XCTAssertFalse(groupedPaths.contains { $0.hasSuffix(".mp4") })
        XCTAssertFalse(groupedPaths.contains { $0.hasSuffix(".txt") })
    }

    func testEmptyIncludedKindsThrowsInvalidInput() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertThrowsError(try ScanEngine().scan(path: dir.path, includedKinds: [])) { error in
            guard case ScanFailure.invalidInput = error else {
                return XCTFail("expected invalidInput, got \(error)")
            }
        }
    }
}
