import CleanStorageCore
import Foundation
import XCTest

final class FolderSizeScannerTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cleanstorage-folder-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testAggregatesNestedFolderSizesAndSortsDescending() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let largeDir = root.appendingPathComponent("large")
        let smallDir = root.appendingPathComponent("small")
        let deepDir = largeDir.appendingPathComponent("a/b/c/d")
        try FileManager.default.createDirectory(at: deepDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: smallDir, withIntermediateDirectories: true)

        try Data(repeating: 0xAA, count: 100_000).write(to: deepDir.appendingPathComponent("big.bin"))
        try Data(repeating: 0xBB, count: 4_096).write(to: smallDir.appendingPathComponent("tiny.bin"))

        let snapshot = try FolderSizeScanner(maxRetainedDepth: 2).scan(rootPath: root.path)

        XCTAssertEqual(snapshot.totalFileCount, 2)
        XCTAssertGreaterThanOrEqual(snapshot.totalLogicalBytes, 104_096)

        let topItems = try XCTUnwrap(snapshot.children(of: snapshot.rootPath))
        let folderItems = topItems.filter(\.isDirectory)
        XCTAssertEqual(folderItems.map(\.name), ["large", "small"])
        XCTAssertGreaterThan(folderItems[0].allocatedBytes, folderItems[1].allocatedBytes)
        XCTAssertEqual(folderItems[0].fileCount, 1)
        XCTAssertEqual(folderItems[1].fileCount, 1)
    }

    func testDeduplicatesHardLinksWithinScannedTree() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let dirA = root.appendingPathComponent("a")
        let dirB = root.appendingPathComponent("b")
        try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)

        let original = dirA.appendingPathComponent("file.bin")
        let hardLink = dirB.appendingPathComponent("link.bin")
        try Data(repeating: 0x11, count: 65_536).write(to: original)
        try FileManager.default.linkItem(at: original, to: hardLink)

        let snapshot = try FolderSizeScanner().scan(rootPath: root.path)
        XCTAssertEqual(snapshot.totalFileCount, 1)
        XCTAssertEqual(snapshot.totalLogicalBytes, 65_536)
    }
}
