import Darwin
import XCTest
@testable import CleanStorageCore

final class FileEnumeratorTests: XCTestCase {
    func testMissingPathThrows() {
        let enumerator = FileEnumerator()
        XCTAssertThrowsError(try enumerator.enumerate(path: "/tmp/cleanstorage-missing-\(UUID().uuidString)")) { error in
            guard case ScanFailure.pathNotFound = error else {
                return XCTFail("expected pathNotFound, got \(error)")
            }
        }
    }

    func testCollectsRegularAndHiddenFilesAndSkipsEmptyFiles() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try TestSupport.write(dir.appendingPathComponent("visible.txt"), string: "abc")
        try TestSupport.write(dir.appendingPathComponent(".hidden.txt"), string: "xyz")
        try TestSupport.write(dir.appendingPathComponent("empty.txt"), string: "")

        let result = try FileEnumerator().enumerate(path: dir.path)
        let names = Set(result.files.map { URL(fileURLWithPath: $0.path).lastPathComponent })
        XCTAssertEqual(names, ["visible.txt", ".hidden.txt"])
        XCTAssertTrue(result.skipped.isEmpty)
        XCTAssertTrue(result.dataless.isEmpty)
    }

    func testRecordsBothHardLinkPaths() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let original = dir.appendingPathComponent("original.txt")
        let linked = dir.appendingPathComponent("linked.txt")
        try TestSupport.write(original, string: "same-bytes")
        try FileManager.default.linkItem(at: original, to: linked)

        let result = try FileEnumerator().enumerate(path: dir.path)
        XCTAssertEqual(result.files.count, 2)
        XCTAssertEqual(Set(result.files.map(\.fileResourceIdentifier)).count, 1)
    }

    func testSkipsExternalFileAndDirectoryLinksIncludingExplicitRoots() throws {
        let root = try TestSupport.makeTempDirectory()
        let outside = try TestSupport.makeTempDirectory()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: outside)
        }

        let target = outside.appendingPathComponent("target.txt")
        try TestSupport.write(target, string: "outside")
        let link = root.appendingPathComponent("alias.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        let directoryLink = root.appendingPathComponent("external")
        try FileManager.default.createSymbolicLink(at: directoryLink, withDestinationURL: outside)

        let result = try FileEnumerator().enumerate(path: root.path)
        XCTAssertTrue(result.files.isEmpty)
        XCTAssertEqual(Set(result.skipped.map(\.path)), [link.path, directoryLink.path])
        for entry in [link, directoryLink, directoryLink.appendingPathComponent("target.txt")] {
            let direct = try FileEnumerator().enumerate(path: entry.path)
            XCTAssertTrue(direct.files.isEmpty)
            XCTAssertEqual(direct.skipped.map(\.path), [entry.path])
        }
    }

    func testPrunesPackagesAndGitEvenWhenStartingInsideThem() throws {
        let root = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let names = ["Example.APP", "Kit.framework", "Tools.bundle", "Photos.photoslibrary", ".git", "Tool.plugin"]
        for name in names {
            let folder = root.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("data")
            try TestSupport.write(file, string: "private")
            XCTAssertTrue(try FileEnumerator().enumerate(path: file.path).files.isEmpty, name)
        }
        let ordinary = root.appendingPathComponent(".gitignore")
        try TestSupport.write(ordinary, string: "ordinary")
        let result = try FileEnumerator().enumerate(path: root.path)
        XCTAssertEqual(result.files.map(\.path), [ordinary.path])
        XCTAssertEqual(Set(result.skipped.map { URL(fileURLWithPath: $0.path).lastPathComponent }), Set(names))
    }

    func testSymlinkCycleDoesNotHang() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let nested = dir.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try TestSupport.write(nested.appendingPathComponent("file.txt"), string: "cycle")
        try FileManager.default.createSymbolicLink(
            at: nested.appendingPathComponent("loop"),
            withDestinationURL: dir
        )

        let result = try FileEnumerator().enumerate(path: dir.path)
        XCTAssertEqual(result.files.count, 1)
        XCTAssertEqual(result.skipped.map(\.path), [nested.appendingPathComponent("loop").path])
        XCTAssertEqual(URL(fileURLWithPath: result.files[0].path).lastPathComponent, "file.txt")
    }

    func testBrokenSymlinkIsSkipped() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let link = dir.appendingPathComponent("broken.txt")
        try FileManager.default.createSymbolicLink(
            at: link,
            withDestinationURL: dir.appendingPathComponent("missing.txt")
        )

        let result = try FileEnumerator().enumerate(path: dir.path)
        XCTAssertTrue(result.files.isEmpty)
        XCTAssertEqual(result.skipped.count, 1)
        XCTAssertEqual(result.skipped[0].path, link.path)
    }

    func testInjectedDatalessFileIsListedAndNotHashedLater() throws {
        struct NameDataless: DatalessDetecting {
            func isDataless(url: URL, values: URLResourceValues, bsdFlags: UInt32) -> Bool {
                url.lastPathComponent == "cloud.txt"
            }
        }

        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try TestSupport.write(dir.appendingPathComponent("cloud.txt"), string: "cloud-bytes")
        try TestSupport.write(dir.appendingPathComponent("local.txt"), string: "local-bytes")

        let result = try FileEnumerator(datalessDetector: NameDataless()).enumerate(path: dir.path)
        XCTAssertEqual(result.files.map { URL(fileURLWithPath: $0.path).lastPathComponent }, ["local.txt"])
        XCTAssertEqual(result.dataless.map { URL(fileURLWithPath: $0.path).lastPathComponent }, ["cloud.txt"])
        XCTAssertEqual(result.dataless[0].logicalSize, 11)
    }

    func testUnreadableFileIsSkipped() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let readable = dir.appendingPathComponent("ok.txt")
        let denied = dir.appendingPathComponent("denied.txt")
        try TestSupport.write(readable, string: "ok")
        try TestSupport.write(denied, string: "nope")
        XCTAssertEqual(chmod(denied.path, 0), 0)
        defer { chmod(denied.path, 0o644) }

        let result = try FileEnumerator().enumerate(path: dir.path)
        XCTAssertEqual(result.files.map { URL(fileURLWithPath: $0.path).lastPathComponent }, ["ok.txt"])
        XCTAssertEqual(result.skipped.map(\.path), [denied.path])
    }
}
