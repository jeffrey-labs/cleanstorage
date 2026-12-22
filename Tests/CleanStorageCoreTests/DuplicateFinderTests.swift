import XCTest
@testable import CleanStorageCore

final class DuplicateFinderTests: XCTestCase {
    func testUniqueSizesAreNotHashedIntoGroups() throws {
        let files = [
            record(path: "/tmp/a", size: 3),
            record(path: "/tmp/b", size: 4)
        ]
        let finder = DuplicateFinder(hasher: FakeHasher(partial: [:], full: [:]))
        let result = try finder.findDuplicates(in: files)
        XCTAssertTrue(result.groups.isEmpty)
        XCTAssertTrue(result.skipped.isEmpty)
    }

    func testSameContentFormsOneGroup() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = dir.appendingPathComponent("a.txt")
        let b = dir.appendingPathComponent("b.txt")
        try TestSupport.write(a, string: "repeat-me")
        try TestSupport.write(b, string: "repeat-me")

        let files = try FileEnumerator().enumerate(path: dir.path).files
        let result = try DuplicateFinder().findDuplicates(in: files)
        XCTAssertEqual(result.groups.count, 1)
        XCTAssertEqual(Set(result.groups[0].files.map(\.path)), [a.path, b.path])
        XCTAssertEqual(result.groups[0].logicalSize, 9)
    }

    func testSameSizeDifferentContentDoesNotGroup() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try TestSupport.write(dir.appendingPathComponent("a.txt"), string: "abcd")
        try TestSupport.write(dir.appendingPathComponent("b.txt"), string: "abce")

        let files = try FileEnumerator().enumerate(path: dir.path).files
        let result = try DuplicateFinder().findDuplicates(in: files)
        XCTAssertTrue(result.groups.isEmpty)
    }

    func testUnreadableCandidateIsSkipped() throws {
        let files = [
            record(path: "/tmp/missing-a", size: 10),
            record(path: "/tmp/missing-b", size: 10)
        ]
        let result = try DuplicateFinder().findDuplicates(in: files)
        XCTAssertTrue(result.groups.isEmpty)
        XCTAssertEqual(Set(result.skipped.map(\.path)), ["/tmp/missing-a", "/tmp/missing-b"])
    }

    func testHardLinksShareSingleHashCalculation() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = dir.appendingPathComponent("a.bin")
        let b = dir.appendingPathComponent("b.bin")
        try TestSupport.write(a, data: Data(repeating: 0x42, count: 200_000))
        try FileManager.default.linkItem(at: a, to: b)

        let files = try FileEnumerator().enumerate(path: dir.path).files
        let counting = CountingHasher()
        let result = try DuplicateFinder(hasher: counting).findDuplicates(in: files)

        XCTAssertEqual(result.groups.count, 1)
        XCTAssertEqual(result.groups[0].files.count, 2)
        XCTAssertEqual(counting.partialCount, 1)
        XCTAssertEqual(counting.fullCount, 1)
    }

    private func record(path: String, size: Int64) -> FileRecord {
        FileRecord(
            path: path,
            logicalSize: size,
            allocatedSize: size,
            volumeIdentifier: "vol",
            fileResourceIdentifier: path,
            linkCount: 1,
            fileContentIdentifier: 1
        )
    }
}

private struct FakeHasher: FileHashing {
    var partial: [String: String]
    var full: [String: String]

    func partialDigest(path: String, logicalSize: Int64) throws -> String {
        if let value = partial[path] { return value }
        throw ScanFailure.invalidInput(path)
    }

    func fullDigest(path: String) throws -> String {
        if let value = full[path] { return value }
        throw ScanFailure.invalidInput(path)
    }
}

private final class CountingHasher: FileHashing, @unchecked Sendable {
    private let lock = NSLock()
    private var _partialCount = 0
    private var _fullCount = 0

    var partialCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _partialCount
    }

    var fullCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _fullCount
    }

    func partialDigest(path: String, logicalSize: Int64) throws -> String {
        lock.lock()
        _partialCount += 1
        lock.unlock()
        return try FileHasher.partialDigest(path: path, logicalSize: logicalSize)
    }

    func fullDigest(path: String) throws -> String {
        try fullDigest(path: path, cancellation: nil)
    }

    func fullDigest(path: String, cancellation: ScanCancellation?) throws -> String {
        lock.lock()
        _fullCount += 1
        lock.unlock()
        return try FileHasher.fullDigest(path: path, cancellation: cancellation)
    }
}
