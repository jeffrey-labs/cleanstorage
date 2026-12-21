import XCTest
@testable import CleanStorageCore

final class ScanProgressTests: XCTestCase {
    func testScanReportsEnumerationAndContentAnalysisProgress() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try TestSupport.write(dir.appendingPathComponent("a.txt"), string: "same-body")
        try TestSupport.write(dir.appendingPathComponent("b.txt"), string: "same-body")
        try TestSupport.write(dir.appendingPathComponent("c.txt"), string: "unique")

        let collector = ProgressCollector()
        _ = try ScanEngine().scanWithRecords(path: dir.path) { progress in
            collector.append(progress)
        }

        let stages = collector.stages
        XCTAssertTrue(stages.contains(.enumerating))
        XCTAssertTrue(stages.contains(.analyzingContent))
        XCTAssertEqual(stages.last, .finished)

        let analyzing = collector.events.filter { $0.stage == .analyzingContent }
        XCTAssertFalse(analyzing.isEmpty)
        XCTAssertEqual(analyzing.last?.processedCount, analyzing.last?.totalCount)
        XCTAssertGreaterThan(analyzing.last?.totalCount ?? 0, 0)
        XCTAssertTrue(analyzing.contains { $0.currentPath?.hasSuffix("a.txt") == true || $0.currentPath?.hasSuffix("b.txt") == true })

        let finished = try XCTUnwrap(collector.events.last)
        XCTAssertEqual(finished.discoveredFileCount, 3)
        XCTAssertEqual(finished.fractionCompleted, 1)
    }

    func testEnumerationProgressCountsDiscoveredFiles() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try TestSupport.write(dir.appendingPathComponent("one.txt"), string: "one")
        try TestSupport.write(dir.appendingPathComponent("two.txt"), string: "two")

        let collector = ProgressCollector()
        _ = try FileEnumerator().enumerate(path: dir.path) { progress in
            collector.append(progress)
        }

        XCTAssertEqual(collector.events.last?.stage, .enumerating)
        XCTAssertEqual(collector.events.last?.discoveredFileCount, 2)
        XCTAssertEqual(collector.events.last?.processedCount, 2)
    }
}

private final class ProgressCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [ScanProgress] = []

    func append(_ progress: ScanProgress) {
        lock.lock()
        stored.append(progress)
        lock.unlock()
    }

    var events: [ScanProgress] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    var stages: [ScanStage] {
        events.map(\.stage)
    }
}
