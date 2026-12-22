import XCTest
@testable import CleanStorageCore

final class TrashMoverTests: XCTestCase {
    private struct UnexpectedTrasher: FileTrashing {
        func trashItem(at path: String) throws {
            XCTFail("Unexpected trash request for \(path)")
        }
    }

    private func assertBlockedAfterScan(
        _ change: (URL, URL, inout TrashPlan) throws -> Void
    ) throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let keep = dir.appendingPathComponent("a")
        let extra = dir.appendingPathComponent("b")
        let bytes = Data(repeating: 1, count: FileHasher.chunkSize * 3)
        try TestSupport.write(keep, data: bytes)
        try TestSupport.write(extra, data: bytes)
        let scan = try ScanEngine().scanWithRecords(path: dir.path)
        var plan = TrashPlanner.plan(groups: scan.result.groups, records: scan.records)
        try XCTUnwrap(plan.kept.first)
        try XCTUnwrap(plan.pending.first)
        try change(keep, extra, &plan)

        let result = TrashMover(trasher: UnexpectedTrasher()).apply(plan)
        XCTAssertTrue(result.moved.isEmpty)
        XCTAssertEqual(result.failed.map(\.path), [extra.path])
        XCTAssertTrue(FileManager.default.fileExists(atPath: extra.path))
    }

    private func changeMiddle(_ url: URL, item: inout TrashItem) throws {
        let handle = try FileHandle(forWritingTo: url)
        try handle.seek(toOffset: UInt64(FileHasher.chunkSize))
        try handle.write(contentsOf: Data([2]))
        try handle.close()
        // Simulate a filesystem whose metadata cannot distinguish the edit.
        item.fileContentIdentifier = try FileMetadataReader.read(url: url).fileContentIdentifier
    }

    func testMissingKeeperBlocksMove() throws {
        try assertBlockedAfterScan { keep, _, _ in
            try FileManager.default.removeItem(at: keep)
        }
    }

    func testChangedKeeperMiddleBlocksMove() throws {
        try assertBlockedAfterScan { keep, _, plan in
            try changeMiddle(keep, item: &plan.kept[0])
        }
    }

    func testChangedPendingMiddleBlocksMove() throws {
        try assertBlockedAfterScan { _, extra, plan in
            try changeMiddle(extra, item: &plan.pending[0])
        }
    }

    func testPendingCannotBeItsOwnKeeper() throws {
        try assertBlockedAfterScan { _, _, plan in
            plan.kept = plan.pending
        }
    }

    func testSymlinkToPendingCannotServeAsKeeper() throws {
        try assertBlockedAfterScan { keep, extra, _ in
            try FileManager.default.removeItem(at: keep)
            try FileManager.default.createSymbolicLink(at: keep, withDestinationURL: extra)
        }
    }

    func testMovesIndependentDuplicateAndKeepsFirstPath() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let keep = dir.appendingPathComponent("a.txt")
        let extra = dir.appendingPathComponent("b.txt")
        try TestSupport.write(keep, string: "same-bytes")
        try TestSupport.write(extra, string: "same-bytes")

        let snapshot = try ScanEngine().scanWithRecords(path: dir.path)
        let plan = TrashPlanner.plan(groups: snapshot.result.groups, records: snapshot.records)
        XCTAssertEqual(plan.kept.map(\.path), [keep.path])
        XCTAssertEqual(plan.pending.map(\.path), [extra.path])

        let result = TrashMover().apply(plan)
        XCTAssertEqual(result.moved.map(\.path), [extra.path])
        XCTAssertTrue(result.failed.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: keep.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: extra.path))
    }

    func testChangedFileIsSkippedAndLeftInPlace() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let keep = dir.appendingPathComponent("a.txt")
        let extra = dir.appendingPathComponent("b.txt")
        try TestSupport.write(keep, string: "same-bytes")
        try TestSupport.write(extra, string: "same-bytes")

        let snapshot = try ScanEngine().scanWithRecords(path: dir.path)
        let plan = TrashPlanner.plan(groups: snapshot.result.groups, records: snapshot.records)
        try TestSupport.write(extra, string: "changed-now")

        let result = TrashMover().apply(plan)
        XCTAssertTrue(result.moved.isEmpty)
        XCTAssertEqual(result.failed.map(\.path), [extra.path])
        XCTAssertEqual(result.failed[0].reason, "changed")
        XCTAssertTrue(FileManager.default.fileExists(atPath: extra.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: keep.path))
    }

    func testTrashFailureDoesNotDeleteFile() throws {
        struct FailingTrasher: FileTrashing {
            func trashItem(at path: String) throws {
                throw ScanFailure.invalidInput("trashUnavailable")
            }
        }

        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let keep = dir.appendingPathComponent("a.txt")
        let extra = dir.appendingPathComponent("b.txt")
        try TestSupport.write(keep, string: "same-bytes")
        try TestSupport.write(extra, string: "same-bytes")

        let snapshot = try ScanEngine().scanWithRecords(path: dir.path)
        let plan = TrashPlanner.plan(groups: snapshot.result.groups, records: snapshot.records)
        let result = TrashMover(trasher: FailingTrasher()).apply(plan)

        XCTAssertTrue(result.moved.isEmpty)
        XCTAssertEqual(result.failed.map(\.path), [extra.path])
        XCTAssertTrue(FileManager.default.fileExists(atPath: extra.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: keep.path))
    }

    func testScanDoesNotMoveFiles() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = dir.appendingPathComponent("a.txt")
        let b = dir.appendingPathComponent("b.txt")
        try TestSupport.write(a, string: "same-bytes")
        try TestSupport.write(b, string: "same-bytes")

        _ = try ScanEngine().scan(path: dir.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: b.path))
    }

    func testPermanentDeleteRemovesDuplicateAndKeepsFirstPath() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let keep = dir.appendingPathComponent("a.txt")
        let extra = dir.appendingPathComponent("b.txt")
        try TestSupport.write(keep, string: "same-bytes")
        try TestSupport.write(extra, string: "same-bytes")

        let snapshot = try ScanEngine().scanWithRecords(path: dir.path)
        let plan = TrashPlanner.plan(groups: snapshot.result.groups, records: snapshot.records)
        let result = TrashMover(mode: .permanentDelete).apply(plan)

        XCTAssertEqual(result.mode, .permanentDelete)
        XCTAssertEqual(result.moved.map(\.path), [extra.path])
        XCTAssertTrue(result.failed.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: keep.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: extra.path))
    }

    func testLiveItemRemoverBlocksProtectedPathsAndDeletesRegularFile() throws {
        let remover = LiveItemRemover()
        XCTAssertThrowsError(try remover.remove(path: "/", mode: .permanentDelete))
        XCTAssertThrowsError(try remover.remove(path: NSHomeDirectory(), mode: .trash))
        XCTAssertThrowsError(try remover.remove(path: "/System", mode: .permanentDelete))

        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("delete-me.txt")
        try TestSupport.write(file, string: "bye")

        try remover.remove(path: file.path, mode: .permanentDelete)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
}
