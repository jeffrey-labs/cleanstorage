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

    func testRemoveFolderUpdatesCacheAndRespectsProtectedPaths() async {
        let tempFolder = FolderStorageItem(
            path: "/tmp/storage-demo/cache",
            name: "cache",
            allocatedBytes: 3_000_000_000,
            logicalBytes: 3_000_000_000,
            fileCount: 5,
            subfolderCount: 1
        )
        let keepFolder = FolderStorageItem(
            path: "/tmp/storage-demo/keep",
            name: "keep",
            allocatedBytes: 2_000_000_000,
            logicalBytes: 2_000_000_000,
            fileCount: 2,
            subfolderCount: 0
        )
        let virtualFiles = FolderStorageItem(
            path: "/tmp/storage-demo/.direct-files",
            name: "直接文件",
            allocatedBytes: 1_000_000_000,
            logicalBytes: 1_000_000_000,
            fileCount: 1,
            subfolderCount: 0,
            isDirectory: false
        )
        let protectedFolder = FolderStorageItem(
            path: "/System",
            name: "System",
            allocatedBytes: 10_000_000_000,
            logicalBytes: 10_000_000_000,
            fileCount: 100,
            subfolderCount: 10
        )
        let snapshot = FolderStorageSnapshot(
            rootPath: "/tmp/storage-demo",
            totalAllocatedBytes: 6_000_000_000,
            totalLogicalBytes: 6_000_000_000,
            totalFileCount: 8,
            unreadableDirectoryCount: 0,
            volumeInfo: nil,
            retainedDepth: 2,
            childrenByParent: [
                "/tmp/storage-demo": [tempFolder, keepFolder, virtualFiles]
            ]
        )

        let remover = RecordingItemRemover()
        let session = FolderStorageSession(
            scanner: RecordingFolderScanner(snapshots: ["/tmp/storage-demo": snapshot]),
            remover: remover
        )
        await session.scan(path: "/tmp/storage-demo")

        XCTAssertTrue(session.canRemove(tempFolder))
        XCTAssertFalse(session.canRemove(virtualFiles))
        XCTAssertFalse(session.canRemove(protectedFolder))

        await session.removeItem(tempFolder, mode: .trash)
        XCTAssertEqual(remover.recorded.count, 1)
        XCTAssertEqual(remover.recorded[0].path, tempFolder.path)
        XCTAssertEqual(remover.recorded[0].mode, .trash)
        XCTAssertEqual(session.currentItems.map(\.path), [keepFolder.path, virtualFiles.path])
        XCTAssertEqual(session.currentDirectoryTotalBytes, 3_000_000_000)
        XCTAssertEqual(session.lastRemovalMessage, "已移到回收站 ♻️：cache")

        await session.removeItem(keepFolder, mode: .permanentDelete)
        XCTAssertEqual(remover.recorded.count, 2)
        XCTAssertEqual(remover.recorded[1].mode, .permanentDelete)
        XCTAssertEqual(session.currentItems.map(\.path), [virtualFiles.path])
        XCTAssertEqual(session.lastRemovalMessage, "已直接删除：keep")
    }

    func testMultiSelectionAndBatchRemovalCollapseNestedSelections() async {
        let parent = FolderStorageItem(
            path: "/tmp/storage-batch/parent",
            name: "parent",
            allocatedBytes: 5_000_000_000,
            logicalBytes: 5_000_000_000,
            fileCount: 10,
            subfolderCount: 1
        )
        let nestedChild = FolderStorageItem(
            path: "/tmp/storage-batch/parent/child",
            name: "child",
            allocatedBytes: 2_000_000_000,
            logicalBytes: 2_000_000_000,
            fileCount: 4,
            subfolderCount: 0
        )
        let sibling = FolderStorageItem(
            path: "/tmp/storage-batch/sibling",
            name: "sibling",
            allocatedBytes: 3_000_000_000,
            logicalBytes: 3_000_000_000,
            fileCount: 6,
            subfolderCount: 0
        )
        let virtualFiles = FolderStorageItem(
            path: "/tmp/storage-batch/.__direct_files__",
            name: "当前目录直接文件（1 个）",
            allocatedBytes: 1_000_000_000,
            logicalBytes: 1_000_000_000,
            fileCount: 1,
            subfolderCount: 0,
            isDirectory: false
        )
        let snapshot = FolderStorageSnapshot(
            rootPath: "/tmp/storage-batch",
            totalAllocatedBytes: 9_000_000_000,
            totalLogicalBytes: 9_000_000_000,
            totalFileCount: 17,
            unreadableDirectoryCount: 0,
            volumeInfo: nil,
            retainedDepth: 2,
            childrenByParent: [
                "/tmp/storage-batch": [parent, sibling, virtualFiles],
                "/tmp/storage-batch/parent": [nestedChild]
            ]
        )

        let remover = RecordingItemRemover()
        let session = FolderStorageSession(
            scanner: RecordingFolderScanner(snapshots: ["/tmp/storage-batch": snapshot]),
            remover: remover
        )
        await session.scan(path: "/tmp/storage-batch")

        // Non-removable virtual item cannot be selected.
        session.setSelected(true, for: virtualFiles)
        XCTAssertFalse(session.isSelected(virtualFiles))
        XCTAssertFalse(session.canRemoveSelected)

        // Select parent, nested child, and sibling.
        session.setSelected(true, for: parent)
        session.setSelected(true, for: nestedChild)
        session.setSelected(true, for: sibling)
        XCTAssertTrue(session.canRemoveSelected)
        XCTAssertTrue(session.isAllCurrentSelectableChecked)
        // Effective selection collapses nestedChild into parent so bytes are not double-counted.
        XCTAssertEqual(session.effectiveSelectedItems.map(\.path), [parent.path, sibling.path])
        XCTAssertEqual(session.selectedTotalBytes, 8_000_000_000)

        session.requestSelectedRemoval(mode: .trash)
        XCTAssertEqual(session.pendingRemoval?.items.map(\.path), [parent.path, sibling.path])
        XCTAssertEqual(session.pendingRemoval?.mode, .trash)

        if let pending = session.pendingRemoval {
            session.cancelPendingRemoval()
            await session.removeItems(pending.items, mode: pending.mode)
        }

        XCTAssertEqual(remover.recorded.map(\.path), [parent.path, sibling.path])
        XCTAssertEqual(remover.recorded.map(\.mode), [.trash, .trash])
        XCTAssertTrue(session.selectedPaths.isEmpty)
        XCTAssertFalse(session.canRemoveSelected)
        XCTAssertEqual(session.currentItems.map(\.path), [virtualFiles.path])
        XCTAssertEqual(session.lastRemovalMessage, "已移到回收站 ♻️ 2 个文件夹")
    }
}

private final class RecordingItemRemover: ItemRemoving, @unchecked Sendable {
    struct Entry {
        let path: String
        let mode: RemovalMode
    }

    private let lock = NSLock()
    private var entries: [Entry] = []

    var recorded: [Entry] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }

    func remove(path: String, mode: RemovalMode) throws {
        lock.lock()
        entries.append(Entry(path: path, mode: mode))
        lock.unlock()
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
