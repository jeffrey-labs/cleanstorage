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
}
