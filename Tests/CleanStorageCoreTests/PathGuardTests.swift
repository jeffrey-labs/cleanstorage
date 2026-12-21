import XCTest
@testable import CleanStorageCore

final class PathGuardTests: XCTestCase {
    func testSystemPathsAreProtected() {
        XCTAssertTrue(PathGuard.isProtected("/System/Library/CoreServices/Finder.app"))
        XCTAssertTrue(PathGuard.isProtected("/usr/bin/swift"))
        XCTAssertTrue(PathGuard.isProtected("/bin/ls"))
        XCTAssertTrue(PathGuard.isProtected("/sbin/ping"))
        XCTAssertTrue(PathGuard.isProtected("/private/var/db/dslocal"))
        XCTAssertTrue(PathGuard.isProtected("/Library/Apple/System/Library"))
        XCTAssertTrue(PathGuard.isProtected((NSHomeDirectory() as NSString).appendingPathComponent("Library/Preferences")))
    }

    func testProtectsPackagesAndGitButNotSimilarNames() throws {
        let root = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["Example.app", "Kit.framework", "Tools.bundle", "Photos.PHOTOSLIBRARY", ".git", "Tool.plugin"] {
            let directory = root.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            XCTAssertTrue(PathGuard.isProtected(directory.path), name)
            XCTAssertTrue(PathGuard.isProtected(directory.appendingPathComponent("Contents/file").path), name)
        }
        XCTAssertFalse(PathGuard.isProtected(root.appendingPathComponent(".gitignore").path))
        XCTAssertFalse(PathGuard.isProtected(root.appendingPathComponent("Example.app.txt").path))
    }

    func testProtectsSymlinksAndPathsThroughLinkedDirectories() throws {
        let root = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appendingPathComponent("ordinary.txt")
        try TestSupport.write(target, string: "ordinary")
        let link = root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)
        XCTAssertTrue(PathGuard.isProtected(link.path))
        XCTAssertTrue(PathGuard.isProtected(link.appendingPathComponent("ordinary.txt").path))
        XCTAssertFalse(PathGuard.isProtected(target.path))
    }

    func testUserDocumentsAreNotProtected() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("photo.jpg")
        try TestSupport.write(file, string: "image")
        XCTAssertFalse(PathGuard.isProtected(file.path))
    }
}
