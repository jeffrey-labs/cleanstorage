import CleanStorageCore
import CleanStorageUI
import XCTest

@MainActor
final class FolderStorageSessionTests: XCTestCase {
    func testNavigatingUpAfterDeepDrillDownReusesCacheWithoutRescanning() async {
        let rootSnapshot = FolderStorageSnapshot(
            rootPath: "/",
            totalAllocatedBytes: 100_000_000_000,
            totalLogicalBytes: 100_000_000_000,
            totalFileCount: 10,
            unreadableDirectoryCount: 0,
            volumeInfo: nil,
            retainedDepth: 2,
            childrenByParent: [
                "/": [
                    FolderStorageItem(
                        path: "/Users",
                        name: "Users",
                        allocatedBytes: 80_000_000_000,
                        logicalBytes: 80_000_000_000,
                        fileCount: 8,
                        subfolderCount: 1
                    )
                ],
                "/Users": [
                    FolderStorageItem(
                        path: "/Users/demo",
                        name: "demo",
                        allocatedBytes: 80_000_000_000,
                        logicalBytes: 80_000_000_000,
                        fileCount: 8,
                        subfolderCount: 1
                    )
                ]
            ]
        )

        let deepSnapshot = FolderStorageSnapshot(
            rootPath: "/Users/demo/deep",
            totalAllocatedBytes: 20_000_000_000,
            totalLogicalBytes: 20_000_000_000,
            totalFileCount: 2,
            unreadableDirectoryCount: 0,
            volumeInfo: nil,
            retainedDepth: 2,
            childrenByParent: [
                "/Users/demo/deep": [
                    FolderStorageItem(
                        path: "/Users/demo/deep/leaf",
                        name: "leaf",
                        allocatedBytes: 20_000_000_000,
                        logicalBytes: 20_000_000_000,
                        fileCount: 2,
                        subfolderCount: 0
                    )
                ]
            ]
        )

        let scanner = RecordingFolderScanner(snapshots: [
            "/": rootSnapshot,
            "/Users/demo/deep": deepSnapshot
        ])
        let session = FolderStorageSession(scanner: scanner)

        await session.scan(path: "/")
        XCTAssertEqual(scanner.scannedPaths, ["/"])

        await session.openFolder("/Users")
        XCTAssertEqual(scanner.scannedPaths, ["/"])
        XCTAssertEqual(session.currentPath, "/Users")

        await session.openFolder("/Users/demo/deep")
        XCTAssertEqual(scanner.scannedPaths, ["/", "/Users/demo/deep"])
        XCTAssertEqual(session.currentPath, "/Users/demo/deep")

        // Navigating back up to previously scanned parents must NOT trigger a rescan.
        await session.navigateUp()
        XCTAssertEqual(session.currentPath, "/Users/demo")
        XCTAssertEqual(scanner.scannedPaths, ["/", "/Users/demo/deep"])

        await session.navigateUp()
        XCTAssertEqual(session.currentPath, "/Users")
        XCTAssertEqual(session.currentItems.map(\.path), ["/Users/demo"])
        XCTAssertEqual(scanner.scannedPaths, ["/", "/Users/demo/deep"])

        await session.openFolder("/")
        XCTAssertEqual(session.currentPath, "/")
        XCTAssertEqual(session.currentItems.map(\.path), ["/Users"])
        XCTAssertEqual(scanner.scannedPaths, ["/", "/Users/demo/deep"])
    }
}

private final class RecordingFolderScanner: FolderStorageScanning, @unchecked Sendable {
    private let lock = NSLock()
    private let snapshots: [String: FolderStorageSnapshot]
    private var paths: [String] = []

    init(snapshots: [String: FolderStorageSnapshot]) {
        self.snapshots = snapshots
    }

    var scannedPaths: [String] {
        lock.lock()
        defer { lock.unlock() }
        return paths
    }

    func scan(
        rootPath: String,
        cancellation: ScanCancellation,
        progress: FolderScanProgressHandler?
    ) throws -> FolderStorageSnapshot {
        lock.lock()
        paths.append(rootPath)
        lock.unlock()
        guard let snapshot = snapshots[rootPath] else {
            throw ScanFailure.pathNotFound(rootPath)
        }
        return snapshot
    }
}
