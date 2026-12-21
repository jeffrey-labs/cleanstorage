import XCTest
@testable import CleanStorageCore

final class TrashPlannerTests: XCTestCase {
    func testIndependentCopiesKeepFirstPathAndTrashTheRest() {
        let records = [
            record(path: "/tmp/b.txt", fileID: "2", contentID: 20),
            record(path: "/tmp/a.txt", fileID: "1", contentID: 10)
        ]
        let group = DuplicateGroup(
            sha256: "hash",
            logicalSize: 4,
            reclaimableBytes: 4096,
            files: [
                DuplicateFile(path: "/tmp/a.txt", logicalSize: 4, allocatedSize: 4096),
                DuplicateFile(path: "/tmp/b.txt", logicalSize: 4, allocatedSize: 4096)
            ],
            cloneDetectionUnavailable: false
        )

        let plan = TrashPlanner.plan(groups: [group], records: records)
        XCTAssertEqual(plan.kept.map(\.path), ["/tmp/a.txt"])
        XCTAssertEqual(plan.pending.map(\.path), ["/tmp/b.txt"])
        XCTAssertEqual(plan.kept.first?.sha256, group.sha256)
        XCTAssertEqual(plan.pending.first?.sha256, group.sha256)
        XCTAssertTrue(plan.skipped.isEmpty)
        XCTAssertEqual(plan.reclaimableBytes, 4096)
    }

    func testHardLinkGroupMovesNothing() {
        let records = [
            record(path: "/tmp/a.txt", fileID: "1", contentID: 10),
            record(path: "/tmp/b.txt", fileID: "1", contentID: 10)
        ]
        let group = DuplicateGroup(
            sha256: "hash",
            logicalSize: 4,
            reclaimableBytes: 0,
            files: [
                DuplicateFile(path: "/tmp/a.txt", logicalSize: 4, allocatedSize: 4096),
                DuplicateFile(path: "/tmp/b.txt", logicalSize: 4, allocatedSize: 4096)
            ],
            cloneDetectionUnavailable: false
        )

        let plan = TrashPlanner.plan(groups: [group], records: records)
        XCTAssertEqual(Set(plan.kept.map(\.path)), ["/tmp/a.txt", "/tmp/b.txt"])
        XCTAssertTrue(plan.pending.isEmpty)
        XCTAssertEqual(plan.reclaimableBytes, 0)
    }

    func testProtectedDuplicateIsSkipped() {
        let records = [
            record(path: "/tmp/a.txt", fileID: "1", contentID: 10),
            record(path: "/usr/bin/cleanstorage-dup.txt", fileID: "2", contentID: 20)
        ]
        let group = DuplicateGroup(
            sha256: "hash",
            logicalSize: 4,
            reclaimableBytes: 4096,
            files: [
                DuplicateFile(path: "/tmp/a.txt", logicalSize: 4, allocatedSize: 4096),
                DuplicateFile(path: "/usr/bin/cleanstorage-dup.txt", logicalSize: 4, allocatedSize: 4096)
            ],
            cloneDetectionUnavailable: false
        )

        let plan = TrashPlanner.plan(groups: [group], records: records)
        XCTAssertEqual(plan.kept.map(\.path), ["/tmp/a.txt"])
        XCTAssertTrue(plan.pending.isEmpty)
        XCTAssertEqual(plan.skipped.map(\.path), ["/usr/bin/cleanstorage-dup.txt"])
        XCTAssertEqual(plan.skipped[0].reason, "protectedPath")
    }

    private func record(path: String, fileID: String, contentID: Int64?) -> FileRecord {
        FileRecord(
            path: path,
            logicalSize: 4,
            allocatedSize: 4096,
            volumeIdentifier: "vol",
            fileResourceIdentifier: fileID,
            linkCount: 1,
            fileContentIdentifier: contentID
        )
    }
}
