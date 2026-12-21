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

    func testUserDocumentsAreNotProtected() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("photo.jpg")
        try TestSupport.write(file, string: "image")
        XCTAssertFalse(PathGuard.isProtected(file.path))
    }
}
