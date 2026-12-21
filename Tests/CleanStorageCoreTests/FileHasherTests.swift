import XCTest
@testable import CleanStorageCore

final class FileHasherTests: XCTestCase {
    func testSmallFilePartialDigestEqualsFullDigest() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("small.txt")
        try TestSupport.write(file, string: "hello-duplicate")

        let partial = try FileHasher.partialDigest(path: file.path, logicalSize: 15)
        let full = try FileHasher.fullDigest(path: file.path)
        XCTAssertEqual(partial, full)
        XCTAssertEqual(full.count, 64)
    }

    func testSameSizeDifferentTailProducesDifferentPartialDigest() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let prefix = Data(repeating: 0x11, count: 70_000)
        var left = prefix
        left.append(Data(repeating: 0x22, count: 70_000))
        var right = prefix
        right.append(Data(repeating: 0x33, count: 70_000))

        let leftURL = dir.appendingPathComponent("left.bin")
        let rightURL = dir.appendingPathComponent("right.bin")
        try TestSupport.write(leftURL, data: left)
        try TestSupport.write(rightURL, data: right)

        let leftPartial = try FileHasher.partialDigest(path: leftURL.path, logicalSize: Int64(left.count))
        let rightPartial = try FileHasher.partialDigest(path: rightURL.path, logicalSize: Int64(right.count))
        XCTAssertNotEqual(leftPartial, rightPartial)
    }

    func testSameHeadAndTailDifferentMiddleKeepsPartialAndChangesFull() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let head = Data(repeating: 0xAA, count: 65_536)
        let tail = Data(repeating: 0xBB, count: 65_536)
        var left = head
        left.append(Data(repeating: 0x01, count: 10_000))
        left.append(tail)
        var right = head
        right.append(Data(repeating: 0x02, count: 10_000))
        right.append(tail)

        let leftURL = dir.appendingPathComponent("left-mid.bin")
        let rightURL = dir.appendingPathComponent("right-mid.bin")
        try TestSupport.write(leftURL, data: left)
        try TestSupport.write(rightURL, data: right)

        let leftPartial = try FileHasher.partialDigest(path: leftURL.path, logicalSize: Int64(left.count))
        let rightPartial = try FileHasher.partialDigest(path: rightURL.path, logicalSize: Int64(right.count))
        XCTAssertEqual(leftPartial, rightPartial)

        let leftFull = try FileHasher.fullDigest(path: leftURL.path)
        let rightFull = try FileHasher.fullDigest(path: rightURL.path)
        XCTAssertNotEqual(leftFull, rightFull)
    }
}
