import CleanStorageCore
import XCTest
@testable import CleanStorageUI

@MainActor
final class CleanStorageSessionTests: XCTestCase {
    func testStartsIdleWithoutSelection() {
        let session = CleanStorageSession(
            scanner: FakeScanner(snapshot: .empty),
            trasher: FakeTrasher()
        )

        XCTAssertNil(session.selectedPath)
        XCTAssertEqual(session.phase, .idle)
        XCTAssertFalse(session.canScan)
        XCTAssertFalse(session.canTrash)
        XCTAssertNil(session.snapshot)
    }

    func testSelectingPathEnablesScan() {
        let session = CleanStorageSession(
            scanner: FakeScanner(snapshot: .empty),
            trasher: FakeTrasher()
        )

        session.selectPath("/tmp/docs")

        XCTAssertEqual(session.selectedPath, "/tmp/docs")
        XCTAssertTrue(session.canScan)
        XCTAssertEqual(session.phase, .idle)
    }

    func testScanPublishesGroupsAndTrashPlan() async {
        let snapshot = ScanSnapshot.duplicates
        let session = CleanStorageSession(
            scanner: FakeScanner(snapshot: snapshot),
            trasher: FakeTrasher()
        )
        session.selectPath("/tmp/docs")

        await session.scan()

        XCTAssertEqual(session.phase, .results)
        XCTAssertEqual(session.snapshot, snapshot)
        XCTAssertEqual(session.plan?.pending.map(\.path), ["/tmp/docs/b.txt"])
        XCTAssertEqual(session.plan?.kept.map(\.path), ["/tmp/docs/a.txt"])
        XCTAssertTrue(session.canTrash)
        XCTAssertEqual(session.role(for: "/tmp/docs/a.txt"), .keep)
        XCTAssertEqual(session.role(for: "/tmp/docs/b.txt"), .trash)
        XCTAssertNil(session.errorMessage)
    }

    func testScanFailureShowsErrorAndKeepsIdleResultsEmpty() async {
        let session = CleanStorageSession(
            scanner: FakeScanner(error: ScanFailure.pathNotFound("/missing")),
            trasher: FakeTrasher()
        )
        session.selectPath("/missing")

        await session.scan()

        XCTAssertEqual(session.phase, .idle)
        XCTAssertNil(session.snapshot)
        XCTAssertEqual(session.errorMessage, "路径不存在：/missing")
        XCTAssertFalse(session.canTrash)
    }

    func testCancelScanReturnsToIdle() async {
        let scanner = FakeScanner(snapshot: .duplicates, delayNanoseconds: 300_000_000)
        let session = CleanStorageSession(scanner: scanner, trasher: FakeTrasher())
        session.selectPath("/tmp/docs")

        let scanTask = Task { await session.scan() }
        try? await Task.sleep(nanoseconds: 50_000_000)
        session.cancelScan()
        await scanTask.value

        XCTAssertEqual(session.phase, .idle)
        XCTAssertNil(session.snapshot)
        XCTAssertEqual(session.errorMessage, "扫描已取消")
    }

    func testTrashPreviewRequiresPendingFiles() async {
        let session = CleanStorageSession(
            scanner: FakeScanner(snapshot: .empty),
            trasher: FakeTrasher()
        )
        session.selectPath("/tmp/docs")
        await session.scan()

        session.beginTrashPreview()

        XCTAssertEqual(session.phase, .results)
        XCTAssertEqual(session.errorMessage, "没有需要移到废纸篓的重复文件")
    }

    func testConfirmTrashMovesPendingFiles() async {
        let trasher = FakeTrasher()
        let session = CleanStorageSession(
            scanner: FakeScanner(snapshot: .duplicates),
            trasher: trasher
        )
        session.selectPath("/tmp/docs")
        await session.scan()
        session.beginTrashPreview()

        XCTAssertEqual(session.phase, .confirmingTrash)

        await session.confirmTrash()

        XCTAssertEqual(trasher.appliedPlans.count, 1)
        XCTAssertEqual(trasher.appliedPlans[0].pending.map(\.path), ["/tmp/docs/b.txt"])
        XCTAssertEqual(session.applyResult?.moved.map(\.path), ["/tmp/docs/b.txt"])
        XCTAssertEqual(session.phase, .results)
        XCTAssertEqual(session.snapshot, .duplicates)
    }

    func testCancelTrashPreviewReturnsToResults() async {
        let session = CleanStorageSession(
            scanner: FakeScanner(snapshot: .duplicates),
            trasher: FakeTrasher()
        )
        session.selectPath("/tmp/docs")
        await session.scan()
        session.beginTrashPreview()

        session.cancelTrashPreview()

        XCTAssertEqual(session.phase, .results)
        XCTAssertNil(session.applyResult)
    }

    func testScanPublishesProgressWhileScanning() async {
        let scanner = FakeScanner(
            snapshot: .duplicates,
            delayNanoseconds: 250_000_000,
            progressEvents: [
                ScanProgress(
                    stage: .enumerating,
                    processedCount: 1,
                    totalCount: 0,
                    discoveredFileCount: 1,
                    currentPath: "/tmp/docs/a.txt"
                ),
                ScanProgress(
                    stage: .analyzingContent,
                    processedCount: 1,
                    totalCount: 2,
                    discoveredFileCount: 2,
                    currentPath: "/tmp/docs/b.txt"
                )
            ]
        )
        let session = CleanStorageSession(scanner: scanner, trasher: FakeTrasher())
        session.selectPath("/tmp/docs")

        let scanTask = Task { await session.scan() }
        try? await Task.sleep(nanoseconds: 80_000_000)

        XCTAssertEqual(session.phase, .scanning)
        XCTAssertEqual(session.scanProgress?.stage, .analyzingContent)
        XCTAssertEqual(session.scanProgress?.currentPath, "/tmp/docs/b.txt")
        XCTAssertEqual(session.scanProgress?.processedCount, 1)
        XCTAssertEqual(session.scanProgress?.totalCount, 2)

        await scanTask.value
        XCTAssertEqual(session.phase, .results)
        XCTAssertNil(session.scanProgress)
    }

    func testScanBuildsFileContentAnalysis() async {
        let session = CleanStorageSession(
            scanner: FakeScanner(snapshot: .duplicates),
            trasher: FakeTrasher()
        )
        session.selectPath("/tmp/docs")
        await session.scan()

        XCTAssertEqual(session.contentSummary.first { $0.kind == .document }?.fileCount, 2)
        XCTAssertEqual(session.contentSummary.first { $0.kind == .document }?.totalBytes, 8)

        session.selectFile("/tmp/docs/a.txt")
        XCTAssertEqual(session.selectedFilePath, "/tmp/docs/a.txt")
        let deadline = Date().addingTimeInterval(1)
        while session.selectedFileAnalysis == nil, Date() < deadline {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(session.selectedFileAnalysis?.path, "/tmp/docs/a.txt")
        XCTAssertEqual(session.selectedFileAnalysis?.kind, .document)
    }

    func testScanPublishesFlatResultFilesAndSelectsDuplicateExtras() async {
        let snapshot = ScanSnapshot.duplicatesWithUnique
        let session = CleanStorageSession(
            scanner: FakeScanner(snapshot: snapshot),
            trasher: FakeTrasher()
        )
        session.selectPath("/tmp/docs")
        await session.scan()

        XCTAssertEqual(
            session.resultFiles.map(\.path),
            ["/tmp/docs/a.txt", "/tmp/docs/b.txt", "/tmp/docs/unique.txt"]
        )
        XCTAssertFalse(session.isSelectedForTrash("/tmp/docs/a.txt"))
        XCTAssertTrue(session.isSelectedForTrash("/tmp/docs/b.txt"))
        XCTAssertFalse(session.isSelectedForTrash("/tmp/docs/unique.txt"))
        XCTAssertEqual(session.plan?.pending.map(\.path), ["/tmp/docs/b.txt"])
        XCTAssertEqual(session.plan?.kept.map(\.path), ["/tmp/docs/a.txt"])
        XCTAssertTrue(session.canTrash)
        XCTAssertEqual(session.duplicateFileCount, 2)
        XCTAssertEqual(session.resultFiles.count, 3)
    }

    func testSelectedReclaimableBytesFollowCheckboxSelection() async {
        let session = CleanStorageSession(
            scanner: FakeScanner(snapshot: .duplicatesWithUnique),
            trasher: FakeTrasher()
        )
        session.selectPath("/tmp/docs")
        await session.scan()

        XCTAssertEqual(session.selectedReclaimableBytes, 4096)

        session.setTrashSelection("/tmp/docs/b.txt", selected: false)
        XCTAssertEqual(session.selectedReclaimableBytes, 0)
        XCTAssertEqual(session.duplicateFileCount, 2)
    }

    func testUncheckingDuplicateExtraRemovesItFromPendingTrash() async {
        let session = CleanStorageSession(
            scanner: FakeScanner(snapshot: .duplicates),
            trasher: FakeTrasher()
        )
        session.selectPath("/tmp/docs")
        await session.scan()

        session.setTrashSelection("/tmp/docs/b.txt", selected: false)

        XCTAssertFalse(session.isSelectedForTrash("/tmp/docs/b.txt"))
        XCTAssertEqual(session.plan?.pending.map(\.path), [])
        XCTAssertEqual(Set(session.plan?.kept.map(\.path) ?? []), ["/tmp/docs/a.txt", "/tmp/docs/b.txt"])
        XCTAssertEqual(session.plan?.reclaimableBytes, 0)
        XCTAssertFalse(session.canTrash)
        XCTAssertEqual(session.role(for: "/tmp/docs/b.txt"), .keep)
    }

    func testCheckingDuplicateExtraAddsItBackToPendingTrash() async {
        let session = CleanStorageSession(
            scanner: FakeScanner(snapshot: .duplicates),
            trasher: FakeTrasher()
        )
        session.selectPath("/tmp/docs")
        await session.scan()
        session.setTrashSelection("/tmp/docs/b.txt", selected: false)

        session.setTrashSelection("/tmp/docs/b.txt", selected: true)

        XCTAssertTrue(session.isSelectedForTrash("/tmp/docs/b.txt"))
        XCTAssertEqual(session.plan?.pending.map(\.path), ["/tmp/docs/b.txt"])
        XCTAssertEqual(session.plan?.kept.map(\.path), ["/tmp/docs/a.txt"])
        XCTAssertEqual(session.plan?.reclaimableBytes, 4096)
        XCTAssertTrue(session.canTrash)
        XCTAssertEqual(session.role(for: "/tmp/docs/b.txt"), .trash)
    }

    func testCannotSelectUniqueOrProtectedFilesForTrash() async {
        let session = CleanStorageSession(
            scanner: FakeScanner(snapshot: .duplicatesWithProtectedAndUnique),
            trasher: FakeTrasher()
        )
        session.selectPath("/tmp/docs")
        await session.scan()

        session.setTrashSelection("/tmp/docs/unique.txt", selected: true)
        session.setTrashSelection("/usr/bin/cleanstorage-dup.txt", selected: true)

        XCTAssertFalse(session.isSelectedForTrash("/tmp/docs/unique.txt"))
        XCTAssertFalse(session.isSelectedForTrash("/usr/bin/cleanstorage-dup.txt"))
        XCTAssertFalse(session.canSelectForTrash("/tmp/docs/unique.txt"))
        XCTAssertFalse(session.canSelectForTrash("/usr/bin/cleanstorage-dup.txt"))
        XCTAssertEqual(session.plan?.pending.map(\.path), ["/tmp/docs/b.txt"])
        XCTAssertEqual(session.plan?.skipped.map(\.path), ["/usr/bin/cleanstorage-dup.txt"])
        XCTAssertEqual(session.role(for: "/usr/bin/cleanstorage-dup.txt"), .skipped)
    }

    func testCannotTrashTheLastRemainingCopyInADuplicateGroup() async {
        let session = CleanStorageSession(
            scanner: FakeScanner(snapshot: .threeCopies),
            trasher: FakeTrasher()
        )
        session.selectPath("/tmp/docs")
        await session.scan()

        XCTAssertEqual(session.plan?.pending.map(\.path), ["/tmp/docs/b.txt", "/tmp/docs/c.txt"])
        XCTAssertFalse(session.isSelectedForTrash("/tmp/docs/a.txt"))

        session.setTrashSelection("/tmp/docs/a.txt", selected: true)

        XCTAssertFalse(session.isSelectedForTrash("/tmp/docs/a.txt"))
        XCTAssertEqual(session.plan?.pending.map(\.path), ["/tmp/docs/b.txt", "/tmp/docs/c.txt"])
        XCTAssertFalse(session.canSelectForTrash("/tmp/docs/a.txt"))
    }

    func testCheckingKeptCopyIsAllowedWhenAnotherCopyStays() async {
        let session = CleanStorageSession(
            scanner: FakeScanner(snapshot: .duplicates),
            trasher: FakeTrasher()
        )
        session.selectPath("/tmp/docs")
        await session.scan()
        session.setTrashSelection("/tmp/docs/b.txt", selected: false)

        session.setTrashSelection("/tmp/docs/a.txt", selected: true)

        XCTAssertTrue(session.isSelectedForTrash("/tmp/docs/a.txt"))
        XCTAssertFalse(session.isSelectedForTrash("/tmp/docs/b.txt"))
        XCTAssertEqual(session.plan?.pending.map(\.path), ["/tmp/docs/a.txt"])
        XCTAssertEqual(session.plan?.kept.map(\.path), ["/tmp/docs/b.txt"])
        XCTAssertTrue(session.canTrash)
    }

    func testSelectAllVisibleTogglesChecklistSelectionState() async {
        let session = CleanStorageSession(
            scanner: FakeScanner(snapshot: .threeCopies),
            trasher: FakeTrasher()
        )
        session.selectPath("/tmp/docs")
        await session.scan()

        XCTAssertEqual(session.visibleSelectableTrashCount, 2)
        XCTAssertEqual(session.visibleSelectedTrashCount, 2)
        XCTAssertTrue(session.isAllVisibleSelectableChecked)

        session.toggleSelectAllVisible()
        XCTAssertEqual(session.visibleSelectedTrashCount, 0)
        XCTAssertFalse(session.isAllVisibleSelectableChecked)

        session.toggleSelectAllVisible()
        XCTAssertEqual(session.visibleSelectedTrashCount, 2)
        XCTAssertTrue(session.isAllVisibleSelectableChecked)
    }

    func testConfirmTrashUsesCheckboxSelection() async {
        let trasher = FakeTrasher()
        let session = CleanStorageSession(
            scanner: FakeScanner(snapshot: .threeCopies),
            trasher: trasher
        )
        session.selectPath("/tmp/docs")
        await session.scan()
        session.setTrashSelection("/tmp/docs/c.txt", selected: false)
        session.beginTrashPreview()

        await session.confirmTrash()

        XCTAssertEqual(trasher.appliedPlans.count, 1)
        XCTAssertEqual(trasher.appliedPlans[0].pending.map(\.path), ["/tmp/docs/b.txt"])
        XCTAssertEqual(session.applyResult?.moved.map(\.path), ["/tmp/docs/b.txt"])
    }

    func testLiveScannerFindsDuplicatesInTempDirectory() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cleanstorage-ui-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data("same-body".utf8).write(to: dir.appendingPathComponent("a.txt"))
        try Data("same-body".utf8).write(to: dir.appendingPathComponent("b.txt"))

        let session = CleanStorageSession()
        session.selectPath(dir.path)
        await session.scan()

        XCTAssertEqual(session.phase, .results)
        XCTAssertEqual(session.snapshot?.result.groups.count, 1)
        XCTAssertEqual(session.plan?.pending.count, 1)
        XCTAssertGreaterThan(session.snapshot?.result.reclaimableBytes ?? 0, 0)
    }

    func testSelectingScanKindsFiltersLiveScanAndResultView() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cleanstorage-kinds-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data("same-img".utf8).write(to: dir.appendingPathComponent("a.png"))
        try Data("same-img".utf8).write(to: dir.appendingPathComponent("b.png"))
        try Data("same-vid".utf8).write(to: dir.appendingPathComponent("a.mp4"))
        try Data("same-vid".utf8).write(to: dir.appendingPathComponent("b.mp4"))
        try Data("same-aud".utf8).write(to: dir.appendingPathComponent("a.mp3"))
        try Data("same-doc".utf8).write(to: dir.appendingPathComponent("a.txt"))
        try Data("same-doc".utf8).write(to: dir.appendingPathComponent("b.txt"))

        let session = CleanStorageSession()
        session.selectPath(dir.path)

        session.selectOnlyScanKinds([])
        XCTAssertFalse(session.canScan)

        session.selectOnlyScanKinds(FileKind.mediaKinds)
        XCTAssertTrue(session.canScan)
        XCTAssertTrue(session.isMediaScanKindsSelected)

        await session.scan()

        XCTAssertEqual(session.phase, .results)
        XCTAssertEqual(session.resultFiles.count, 5)
        XCTAssertEqual(session.snapshot?.result.groups.count, 2)
        XCTAssertFalse(session.resultFiles.contains { $0.path.hasSuffix(".txt") })

        session.setResultKindFilter(.audio)
        XCTAssertEqual(session.filteredResultFiles.count, 1)
        XCTAssertTrue(session.filteredResultFiles[0].path.hasSuffix("a.mp3"))

        session.setResultKindFilter(.video)
        XCTAssertEqual(session.filteredResultFiles.count, 2)

        session.setResultKindFilter(nil)
        XCTAssertEqual(session.filteredResultFiles.count, 5)
    }

    func testMarksDuplicateGroupsChecksExtrasAndSupportsDuplicatesOnlyFilter() async {
        let cloneSnapshot = ScanSnapshot(
            result: ScanResult(
                groups: [
                    DuplicateGroup(
                        sha256: "clone-hash",
                        logicalSize: 8,
                        reclaimableBytes: 0,
                        files: [
                            DuplicateFile(path: "/tmp/docs/clone-a.jpg", logicalSize: 8, allocatedSize: 4096),
                            DuplicateFile(path: "/tmp/docs/clone-b.jpg", logicalSize: 8, allocatedSize: 4096)
                        ],
                        cloneDetectionUnavailable: false
                    )
                ],
                skipped: [],
                dataless: [],
                reclaimableBytes: 0,
                scannedFileCount: 3
            ),
            records: [
                FileRecord(
                    path: "/tmp/docs/00-unique.jpg",
                    logicalSize: 12,
                    allocatedSize: 4096,
                    volumeIdentifier: "vol",
                    fileResourceIdentifier: "1",
                    linkCount: 1,
                    fileContentIdentifier: 100
                ),
                FileRecord(
                    path: "/tmp/docs/clone-a.jpg",
                    logicalSize: 8,
                    allocatedSize: 4096,
                    volumeIdentifier: "vol",
                    fileResourceIdentifier: "2",
                    linkCount: 1,
                    fileContentIdentifier: 200
                ),
                FileRecord(
                    path: "/tmp/docs/clone-b.jpg",
                    logicalSize: 8,
                    allocatedSize: 4096,
                    volumeIdentifier: "vol",
                    fileResourceIdentifier: "3",
                    linkCount: 1,
                    fileContentIdentifier: 200
                )
            ]
        )

        let session = CleanStorageSession(
            scanner: FakeScanner(snapshot: cloneSnapshot),
            trasher: FakeTrasher()
        )
        session.selectPath("/tmp/docs")
        await session.scan()

        // Duplicate files are sorted to the top and marked with group number #1.
        XCTAssertEqual(
            session.resultFiles.map(\.path),
            ["/tmp/docs/clone-a.jpg", "/tmp/docs/clone-b.jpg", "/tmp/docs/00-unique.jpg"]
        )
        XCTAssertTrue(session.isDuplicate("/tmp/docs/clone-a.jpg"))
        XCTAssertTrue(session.isDuplicate("/tmp/docs/clone-b.jpg"))
        XCTAssertFalse(session.isDuplicate("/tmp/docs/00-unique.jpg"))
        XCTAssertEqual(session.duplicateGroupNumber(for: "/tmp/docs/clone-a.jpg"), 1)
        XCTAssertEqual(session.duplicateGroupNumber(for: "/tmp/docs/clone-b.jpg"), 1)
        XCTAssertNil(session.duplicateGroupNumber(for: "/tmp/docs/00-unique.jpg"))

        // Duplicate extra copy is checked by default even for APFS clone copies.
        XCTAssertFalse(session.isSelectedForTrash("/tmp/docs/clone-a.jpg"))
        XCTAssertTrue(session.isSelectedForTrash("/tmp/docs/clone-b.jpg"))
        XCTAssertTrue(session.canTrash)

        session.setShowDuplicatesOnly(true)
        XCTAssertEqual(
            session.filteredResultFiles.map(\.path),
            ["/tmp/docs/clone-a.jpg", "/tmp/docs/clone-b.jpg"]
        )

        session.clearTrashSelection()
        XCTAssertTrue(session.selectedTrashPaths.isEmpty)
        session.selectAllDuplicateExtras()
        XCTAssertEqual(session.selectedTrashPaths, ["/tmp/docs/clone-b.jpg"])
    }

    func testConfirmPermanentDeletePassesModeToTrasher() async {
        let trasher = FakeTrasher()
        let session = CleanStorageSession(
            scanner: FakeScanner(snapshot: .duplicates),
            trasher: trasher
        )
        session.selectPath("/tmp/docs")
        await session.scan()

        session.beginTrashPreview(mode: .permanentDelete)
        XCTAssertEqual(session.phase, .confirmingTrash)
        XCTAssertEqual(session.pendingRemovalMode, .permanentDelete)

        await session.confirmTrash()

        XCTAssertEqual(trasher.appliedModes, [.permanentDelete])
        XCTAssertEqual(session.applyResult?.mode, .permanentDelete)
        XCTAssertEqual(session.applyResult?.moved.map(\.path), ["/tmp/docs/b.txt"])
    }

    func testRemoveSingleFileSupportsTrashAndPermanentDelete() async {
        let remover = FakeItemRemover()
        let session = CleanStorageSession(
            scanner: FakeScanner(snapshot: .duplicatesWithUnique),
            trasher: FakeTrasher(),
            itemRemover: remover
        )
        session.selectPath("/tmp/docs")
        await session.scan()

        XCTAssertTrue(session.canRemoveSingleFile("/tmp/docs/unique.txt"))
        XCTAssertFalse(session.canRemoveSingleFile("/System/Library"))

        await session.removeSingleFile(at: "/tmp/docs/unique.txt", mode: .permanentDelete)

        XCTAssertEqual(remover.requests.count, 1)
        XCTAssertEqual(remover.requests[0].path, "/tmp/docs/unique.txt")
        XCTAssertEqual(remover.requests[0].mode, .permanentDelete)
        XCTAssertEqual(session.applyResult?.mode, .permanentDelete)
        XCTAssertEqual(session.applyResult?.moved.map(\.path), ["/tmp/docs/unique.txt"])
    }

    func testCheckboxResultKindFilterExcludesUncheckedTypesAndFindsDuplicates() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cleanstorage-multikind-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data("same-img".utf8).write(to: dir.appendingPathComponent("a.png"))
        try Data("same-img".utf8).write(to: dir.appendingPathComponent("b.png"))
        try Data("same-vid".utf8).write(to: dir.appendingPathComponent("a.mp4"))
        try Data("same-vid".utf8).write(to: dir.appendingPathComponent("b.mp4"))
        try Data("unique-aud".utf8).write(to: dir.appendingPathComponent("solo.mp3"))
        try Data("same-doc".utf8).write(to: dir.appendingPathComponent("a.txt"))
        try Data("same-doc".utf8).write(to: dir.appendingPathComponent("b.txt"))

        let session = CleanStorageSession()
        session.selectPath(dir.path)
        await session.scan()

        // Initially all 7 scanned files and all 6 duplicates (3 groups) are visible.
        XCTAssertEqual(session.filteredResultFiles.count, 7)
        XCTAssertEqual(session.visibleDuplicateFileCount, 6)
        XCTAssertEqual(session.visibleDuplicateGroupCount, 3)
        XCTAssertEqual(session.duplicateCount(for: .image), 2)
        XCTAssertEqual(session.duplicateCount(for: .video), 2)
        XCTAssertEqual(session.duplicateCount(for: .document), 2)
        XCTAssertEqual(session.duplicateCount(for: .audio), 0)

        // Uncheck document type via checkbox -> filters out .txt files while keeping image + video + audio.
        session.setResultKind(.document, included: false)
        XCTAssertFalse(session.isResultKindIncluded(.document))
        XCTAssertTrue(session.isResultKindIncluded(.image))
        XCTAssertTrue(session.isResultKindIncluded(.video))
        XCTAssertEqual(session.filteredResultFiles.count, 5)
        XCTAssertFalse(session.filteredResultFiles.contains { $0.kind == .document })
        XCTAssertEqual(session.visibleDuplicateFileCount, 4)
        XCTAssertEqual(session.visibleDuplicateGroupCount, 2)
        XCTAssertEqual(session.visibleSelectableTrashCount, 2)

        // Combine with "仅看重复文件" -> only duplicate images & videos remain (excludes solo.mp3 and filtered-out .txt).
        session.setShowDuplicatesOnly(true)
        XCTAssertEqual(session.filteredResultFiles.count, 4)
        XCTAssertTrue(session.filteredResultFiles.allSatisfy { session.isDuplicate($0.path) })
        XCTAssertTrue(session.filteredResultFiles.allSatisfy { $0.kind == .image || $0.kind == .video })

        // Uncheck video as well -> only duplicate images remain.
        session.setResultKind(.video, included: false)
        XCTAssertEqual(session.filteredResultFiles.count, 2)
        XCTAssertTrue(session.filteredResultFiles.allSatisfy { $0.kind == .image })
        XCTAssertEqual(session.visibleDuplicateGroupCount, 1)

        // Clear all types -> empty filtered results; reset restores everything.
        session.clearAllResultKinds()
        XCTAssertTrue(session.filteredResultFiles.isEmpty)

        session.resetResultFilters()
        XCTAssertTrue(session.isAllResultKindsIncluded)
        XCTAssertFalse(session.showDuplicatesOnly)
        XCTAssertEqual(session.filteredResultFiles.count, 7)
    }
}

private struct FakeScanner: DuplicateScanning {
    var snapshot: ScanSnapshot = .empty
    var error: Error?
    var delayNanoseconds: UInt64 = 0
    var progressEvents: [ScanProgress] = []

    func scan(path: String, cancellation: ScanCancellation) throws -> ScanSnapshot {
        try scan(path: path, cancellation: cancellation, progress: nil)
    }

    func scan(
        path: String,
        cancellation: ScanCancellation,
        progress: (@Sendable (ScanProgress) -> Void)?
    ) throws -> ScanSnapshot {
        for event in progressEvents {
            progress?(event)
            if delayNanoseconds > 0 {
                Thread.sleep(forTimeInterval: 0.04)
            }
        }
        if delayNanoseconds > 0 {
            let deadline = DispatchTime.now() + .nanoseconds(Int(delayNanoseconds))
            while DispatchTime.now() < deadline {
                try cancellation.throwIfCancelled()
                Thread.sleep(forTimeInterval: 0.01)
            }
        }
        try cancellation.throwIfCancelled()
        if let error {
            throw error
        }
        return snapshot
    }
}

private final class FakeTrasher: DuplicateTrashing, @unchecked Sendable {
    var appliedPlans: [TrashPlan] = []
    var appliedModes: [RemovalMode] = []

    func apply(_ plan: TrashPlan, cancellation: ScanCancellation) -> TrashApplyResult {
        apply(plan, mode: .trash, cancellation: cancellation)
    }

    func apply(_ plan: TrashPlan, mode: RemovalMode, cancellation: ScanCancellation) -> TrashApplyResult {
        appliedPlans.append(plan)
        appliedModes.append(mode)
        return TrashApplyResult(moved: plan.pending, failed: [], mode: mode)
    }
}

private final class FakeItemRemover: ItemRemoving, @unchecked Sendable {
    struct Request: Equatable {
        let path: String
        let mode: RemovalMode
    }

    var requests: [Request] = []

    func remove(path: String, mode: RemovalMode) throws {
        requests.append(Request(path: path, mode: mode))
    }
}

private extension ScanSnapshot {
    static let empty = ScanSnapshot(
        result: ScanResult(
            groups: [],
            skipped: [],
            dataless: [],
            reclaimableBytes: 0,
            scannedFileCount: 0
        ),
        records: []
    )

    static let duplicates = ScanSnapshot(
        result: ScanResult(
            groups: [
                DuplicateGroup(
                    sha256: "abc",
                    logicalSize: 4,
                    reclaimableBytes: 4096,
                    files: [
                        DuplicateFile(path: "/tmp/docs/a.txt", logicalSize: 4, allocatedSize: 4096),
                        DuplicateFile(path: "/tmp/docs/b.txt", logicalSize: 4, allocatedSize: 4096)
                    ],
                    cloneDetectionUnavailable: false
                )
            ],
            skipped: [],
            dataless: [],
            reclaimableBytes: 4096,
            scannedFileCount: 2
        ),
        records: [
            FileRecord(
                path: "/tmp/docs/a.txt",
                logicalSize: 4,
                allocatedSize: 4096,
                volumeIdentifier: "vol",
                fileResourceIdentifier: "1",
                linkCount: 1,
                fileContentIdentifier: 10
            ),
            FileRecord(
                path: "/tmp/docs/b.txt",
                logicalSize: 4,
                allocatedSize: 4096,
                volumeIdentifier: "vol",
                fileResourceIdentifier: "2",
                linkCount: 1,
                fileContentIdentifier: 20
            )
        ]
    )

    static let duplicatesWithUnique = ScanSnapshot(
        result: ScanResult(
            groups: duplicates.result.groups,
            skipped: [],
            dataless: [],
            reclaimableBytes: 4096,
            scannedFileCount: 3
        ),
        records: duplicates.records + [
            FileRecord(
                path: "/tmp/docs/unique.txt",
                logicalSize: 6,
                allocatedSize: 4096,
                volumeIdentifier: "vol",
                fileResourceIdentifier: "3",
                linkCount: 1,
                fileContentIdentifier: 30
            )
        ]
    )

    static let duplicatesWithProtectedAndUnique = ScanSnapshot(
        result: ScanResult(
            groups: [
                DuplicateGroup(
                    sha256: "abc",
                    logicalSize: 4,
                    reclaimableBytes: 4096,
                    files: [
                        DuplicateFile(path: "/tmp/docs/a.txt", logicalSize: 4, allocatedSize: 4096),
                        DuplicateFile(path: "/tmp/docs/b.txt", logicalSize: 4, allocatedSize: 4096),
                        DuplicateFile(path: "/usr/bin/cleanstorage-dup.txt", logicalSize: 4, allocatedSize: 4096)
                    ],
                    cloneDetectionUnavailable: false
                )
            ],
            skipped: [],
            dataless: [],
            reclaimableBytes: 4096,
            scannedFileCount: 4
        ),
        records: duplicates.records + [
            FileRecord(
                path: "/tmp/docs/unique.txt",
                logicalSize: 6,
                allocatedSize: 4096,
                volumeIdentifier: "vol",
                fileResourceIdentifier: "3",
                linkCount: 1,
                fileContentIdentifier: 30
            ),
            FileRecord(
                path: "/usr/bin/cleanstorage-dup.txt",
                logicalSize: 4,
                allocatedSize: 4096,
                volumeIdentifier: "vol",
                fileResourceIdentifier: "9",
                linkCount: 1,
                fileContentIdentifier: 90
            )
        ]
    )

    static let threeCopies = ScanSnapshot(
        result: ScanResult(
            groups: [
                DuplicateGroup(
                    sha256: "abc",
                    logicalSize: 4,
                    reclaimableBytes: 8192,
                    files: [
                        DuplicateFile(path: "/tmp/docs/a.txt", logicalSize: 4, allocatedSize: 4096),
                        DuplicateFile(path: "/tmp/docs/b.txt", logicalSize: 4, allocatedSize: 4096),
                        DuplicateFile(path: "/tmp/docs/c.txt", logicalSize: 4, allocatedSize: 4096)
                    ],
                    cloneDetectionUnavailable: false
                )
            ],
            skipped: [],
            dataless: [],
            reclaimableBytes: 8192,
            scannedFileCount: 3
        ),
        records: [
            FileRecord(
                path: "/tmp/docs/a.txt",
                logicalSize: 4,
                allocatedSize: 4096,
                volumeIdentifier: "vol",
                fileResourceIdentifier: "1",
                linkCount: 1,
                fileContentIdentifier: 10
            ),
            FileRecord(
                path: "/tmp/docs/b.txt",
                logicalSize: 4,
                allocatedSize: 4096,
                volumeIdentifier: "vol",
                fileResourceIdentifier: "2",
                linkCount: 1,
                fileContentIdentifier: 20
            ),
            FileRecord(
                path: "/tmp/docs/c.txt",
                logicalSize: 4,
                allocatedSize: 4096,
                volumeIdentifier: "vol",
                fileResourceIdentifier: "3",
                linkCount: 1,
                fileContentIdentifier: 30
            )
        ]
    )
}
