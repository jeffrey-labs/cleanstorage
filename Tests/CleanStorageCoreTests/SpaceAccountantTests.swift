import XCTest
@testable import CleanStorageCore

final class SpaceAccountantTests: XCTestCase {
    func testIndependentCopiesCountExtraAllocatedBytes() {
        let records = [
            record(path: "/b", fileID: "2", contentID: 20, allocated: 4096),
            record(path: "/a", fileID: "1", contentID: 10, allocated: 4096)
        ]
        let group = DuplicateGroup(
            sha256: "hash",
            logicalSize: 4,
            reclaimableBytes: 0,
            files: [
                DuplicateFile(path: "/a", logicalSize: 4, allocatedSize: 4096),
                DuplicateFile(path: "/b", logicalSize: 4, allocatedSize: 4096)
            ],
            cloneDetectionUnavailable: false
        )

        let accounted = SpaceAccountant.apply(groups: [group], records: records)
        XCTAssertEqual(accounted[0].reclaimableBytes, 4096)
        XCTAssertEqual(accounted[0].files.map(\.path), ["/a", "/b"])
    }

    func testHardLinksReclaimZero() {
        let records = [
            record(path: "/a", fileID: "1", contentID: 10, allocated: 4096),
            record(path: "/b", fileID: "1", contentID: 10, allocated: 4096)
        ]
        let group = DuplicateGroup(
            sha256: "hash",
            logicalSize: 4,
            reclaimableBytes: 0,
            files: [
                DuplicateFile(path: "/a", logicalSize: 4, allocatedSize: 4096),
                DuplicateFile(path: "/b", logicalSize: 4, allocatedSize: 4096)
            ],
            cloneDetectionUnavailable: false
        )

        let accounted = SpaceAccountant.apply(groups: [group], records: records)
        XCTAssertEqual(accounted[0].reclaimableBytes, 0)
    }

    func testClonesReclaimZero() {
        let records = [
            record(path: "/a", fileID: "1", contentID: 99, allocated: 8192),
            record(path: "/b", fileID: "2", contentID: 99, allocated: 8192)
        ]
        let group = DuplicateGroup(
            sha256: "hash",
            logicalSize: 8,
            reclaimableBytes: 0,
            files: [
                DuplicateFile(path: "/a", logicalSize: 8, allocatedSize: 8192),
                DuplicateFile(path: "/b", logicalSize: 8, allocatedSize: 8192)
            ],
            cloneDetectionUnavailable: false
        )

        let accounted = SpaceAccountant.apply(groups: [group], records: records)
        XCTAssertEqual(accounted[0].reclaimableBytes, 0)
    }

    func testMissingCloneIDTreatsFilesAsIndependentAndFlagsGroup() {
        let records = [
            record(path: "/a", fileID: "1", contentID: nil, allocated: 4096),
            record(path: "/b", fileID: "2", contentID: nil, allocated: 4096)
        ]
        let group = DuplicateGroup(
            sha256: "hash",
            logicalSize: 4,
            reclaimableBytes: 0,
            files: [
                DuplicateFile(path: "/a", logicalSize: 4, allocatedSize: 4096),
                DuplicateFile(path: "/b", logicalSize: 4, allocatedSize: 4096)
            ],
            cloneDetectionUnavailable: true
        )

        let accounted = SpaceAccountant.apply(groups: [group], records: records)
        XCTAssertEqual(accounted[0].reclaimableBytes, 4096)
        XCTAssertTrue(accounted[0].cloneDetectionUnavailable)
    }

    func testProtectedCopiesAreNotCountedAsReclaimable() {
        let records = [
            record(path: "/tmp/a.txt", fileID: "1", contentID: 10, allocated: 4096),
            record(path: "/usr/bin/cleanstorage-dup.txt", fileID: "2", contentID: 20, allocated: 4096)
        ]
        let group = DuplicateGroup(
            sha256: "hash",
            logicalSize: 4,
            reclaimableBytes: 0,
            files: [
                DuplicateFile(path: "/tmp/a.txt", logicalSize: 4, allocatedSize: 4096),
                DuplicateFile(path: "/usr/bin/cleanstorage-dup.txt", logicalSize: 4, allocatedSize: 4096)
            ],
            cloneDetectionUnavailable: false
        )

        let accounted = SpaceAccountant.apply(groups: [group], records: records)
        XCTAssertEqual(accounted[0].reclaimableBytes, 0)
    }

    func testHardLinkWithUnscannedSiblingReclaimsZero() {
        let records = [
            FileRecord(
                path: "/scan/a.txt",
                logicalSize: 4,
                allocatedSize: 4096,
                volumeIdentifier: "vol",
                fileResourceIdentifier: "1",
                linkCount: 1,
                fileContentIdentifier: 10
            ),
            FileRecord(
                path: "/scan/b.txt",
                logicalSize: 4,
                allocatedSize: 4096,
                volumeIdentifier: "vol",
                fileResourceIdentifier: "2",
                linkCount: 2,
                fileContentIdentifier: 20
            )
        ]
        let group = DuplicateGroup(
            sha256: "hash",
            logicalSize: 4,
            reclaimableBytes: 0,
            files: [
                DuplicateFile(path: "/scan/a.txt", logicalSize: 4, allocatedSize: 4096),
                DuplicateFile(path: "/scan/b.txt", logicalSize: 4, allocatedSize: 4096)
            ],
            cloneDetectionUnavailable: false
        )

        let accounted = SpaceAccountant.apply(groups: [group], records: records)
        XCTAssertEqual(accounted[0].reclaimableBytes, 0)
    }

    private func record(path: String, fileID: String, contentID: Int64?, allocated: Int64) -> FileRecord {
        FileRecord(
            path: path,
            logicalSize: 4,
            allocatedSize: allocated,
            volumeIdentifier: "vol",
            fileResourceIdentifier: fileID,
            linkCount: 1,
            fileContentIdentifier: contentID
        )
    }
}
