import XCTest
@testable import CleanStorageCore

final class TrashReportTests: XCTestCase {
    func testPreviewListsKeptPendingAndSkipped() {
        let plan = TrashPlan(
            kept: [TrashItem(path: "/tmp/a.txt", logicalSize: 4, allocatedSize: 4096)],
            pending: [TrashItem(path: "/tmp/b.txt", logicalSize: 4, allocatedSize: 4096)],
            skipped: [SkippedItem(path: "/tmp/c.txt", reason: "protectedPath")],
            reclaimableBytes: 4096
        )

        let text = TrashReport.preview(plan)
        XCTAssertTrue(text.contains("keep: /tmp/a.txt"))
        XCTAssertTrue(text.contains("trash: /tmp/b.txt"))
        XCTAssertTrue(text.contains("skipped: /tmp/c.txt reason=protectedPath"))
        XCTAssertTrue(text.contains("reclaimableBytes: 4096"))
        XCTAssertTrue(text.contains("pending: 1"))
    }

    func testEmptyPlanSaysNothingToMove() {
        let plan = TrashPlan(kept: [], pending: [], skipped: [], reclaimableBytes: 0)
        XCTAssertTrue(TrashReport.preview(plan).contains("没有需要移到废纸篓的重复文件"))
    }
}
