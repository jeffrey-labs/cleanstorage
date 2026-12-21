import XCTest
@testable import CleanStorageCore

final class ScanReportTests: XCTestCase {
    func testTextAndJSONDescribeTheSameResult() throws {
        let result = ScanResult(
            groups: [
                DuplicateGroup(
                    sha256: "abc123",
                    logicalSize: 4,
                    reclaimableBytes: 4096,
                    files: [
                        DuplicateFile(path: "/tmp/a.txt", logicalSize: 4, allocatedSize: 4096),
                        DuplicateFile(path: "/tmp/b.txt", logicalSize: 4, allocatedSize: 4096)
                    ],
                    cloneDetectionUnavailable: false
                )
            ],
            skipped: [SkippedItem(path: "/tmp/denied", reason: "permissionDenied")],
            dataless: [DatalessItem(path: "/tmp/cloud.txt", logicalSize: 20)],
            reclaimableBytes: 4096,
            scannedFileCount: 2
        )

        let text = ScanReport.text(result)
        let json = try ScanReport.json(result)
        let decoded = try JSONDecoder().decode(ScanResult.self, from: Data(json.utf8))

        XCTAssertEqual(decoded, result)
        XCTAssertTrue(text.contains("scannedFileCount: 2"))
        XCTAssertTrue(text.contains("reclaimableBytes: 4096"))
        XCTAssertTrue(text.contains("sha256: abc123"))
        XCTAssertTrue(text.contains("/tmp/a.txt"))
        XCTAssertTrue(text.contains("/tmp/b.txt"))
        XCTAssertTrue(text.contains("/tmp/denied"))
        XCTAssertTrue(text.contains("permissionDenied"))
        XCTAssertTrue(text.contains("/tmp/cloud.txt"))
        XCTAssertFalse(text.contains("cloneDetectionUnavailable: true"))
    }

    func testJSONIncludesCloneDetectionFlagWhenNeeded() throws {
        let result = ScanResult(
            groups: [
                DuplicateGroup(
                    sha256: "def456",
                    logicalSize: 8,
                    reclaimableBytes: 0,
                    files: [
                        DuplicateFile(path: "/tmp/c.txt", logicalSize: 8, allocatedSize: 4096),
                        DuplicateFile(path: "/tmp/d.txt", logicalSize: 8, allocatedSize: 4096)
                    ],
                    cloneDetectionUnavailable: true
                )
            ],
            skipped: [],
            dataless: [],
            reclaimableBytes: 0,
            scannedFileCount: 2
        )

        let json = try ScanReport.json(result)
        XCTAssertTrue(json.contains("\"cloneDetectionUnavailable\" : true") || json.contains("\"cloneDetectionUnavailable\": true"))
        XCTAssertTrue(ScanReport.text(result).contains("cloneDetectionUnavailable: true"))
    }
}
