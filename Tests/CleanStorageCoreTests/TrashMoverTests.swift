import XCTest
@testable import CleanStorageCore

final class TrashMoverTests: XCTestCase {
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
}
