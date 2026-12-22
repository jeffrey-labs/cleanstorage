import XCTest
@testable import CleanStorageCore

final class FileContentAnalyzerTests: XCTestCase {
    func testClassifiesCommonFileKindsFromName() {
        XCTAssertEqual(FileContentAnalyzer.kind(for: "/tmp/photo.JPG"), .image)
        XCTAssertEqual(FileContentAnalyzer.kind(for: "/tmp/clip.mp4"), .video)
        XCTAssertEqual(FileContentAnalyzer.kind(for: "/tmp/song.mp3"), .audio)
        XCTAssertEqual(FileContentAnalyzer.kind(for: "/tmp/note.pdf"), .document)
        XCTAssertEqual(FileContentAnalyzer.kind(for: "/tmp/bundle.zip"), .archive)
        XCTAssertEqual(FileContentAnalyzer.kind(for: "/tmp/blob.bin"), .other)
    }

    func testSummarizesScannedFilesByKind() {
        let records = [
            record(path: "/tmp/a.jpg", size: 10),
            record(path: "/tmp/b.png", size: 20),
            record(path: "/tmp/c.mp4", size: 30),
            record(path: "/tmp/d.txt", size: 40)
        ]

        let summary = FileContentAnalyzer.summarize(records: records)
        XCTAssertEqual(summary.first { $0.kind == .image }?.fileCount, 2)
        XCTAssertEqual(summary.first { $0.kind == .image }?.totalBytes, 30)
        XCTAssertEqual(summary.first { $0.kind == .video }?.fileCount, 1)
        XCTAssertEqual(summary.first { $0.kind == .document }?.fileCount, 1)
        XCTAssertNil(summary.first { $0.kind == .audio })
    }

    func testTextFilePreviewShowsDecodedContent() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("note.txt")
        try TestSupport.write(file, string: "hello duplicate scan")

        let analysis = FileContentAnalyzer.analyze(path: file.path)
        XCTAssertEqual(analysis.kind, .document)
        XCTAssertEqual(analysis.preview, .text("hello duplicate scan"))
        XCTAssertFalse(analysis.typeDescription.isEmpty)
    }

    func testBinaryFilePreviewShowsHexPrefix() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("blob.bin")
        try TestSupport.write(file, data: Data([0x00, 0x01, 0xFF, 0x10]))

        let analysis = FileContentAnalyzer.analyze(path: file.path)
        XCTAssertEqual(analysis.kind, .other)
        XCTAssertEqual(analysis.preview, .binary(hexPrefix: "00 01 ff 10"))
    }

    func testImagePreviewIsMarkedAsImage() throws {
        let dir = try TestSupport.makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("photo.png")
        try TestSupport.write(file, data: Data([0x89, 0x50, 0x4E, 0x47]))

        let analysis = FileContentAnalyzer.analyze(path: file.path)
        XCTAssertEqual(analysis.kind, .image)
        XCTAssertEqual(analysis.preview, .image)
    }

    func testMissingFilePreviewIsUnavailable() {
        let analysis = FileContentAnalyzer.analyze(path: "/tmp/cleanstorage-missing-\(UUID().uuidString).txt")
        XCTAssertEqual(analysis.preview, .unavailable("文件已不存在"))
    }

    func testParsesFileKindListsInEnglishAndChinese() throws {
        XCTAssertEqual(try FileKind.parseList("image,video,audio"), [.image, .video, .audio])
        XCTAssertEqual(try FileKind.parseList("图片，视频，音频"), [.image, .video, .audio])
        XCTAssertEqual(try FileKind.parseList("media"), FileKind.mediaKinds)
        XCTAssertEqual(try FileKind.parseList("全部"), Set(FileKind.allCases))
        XCTAssertThrowsError(try FileKind.parseList("unknown-kind")) { error in
            guard case ScanFailure.invalidInput = error else {
                return XCTFail("expected invalidInput, got \(error)")
            }
        }
    }

    private func record(path: String, size: Int64) -> FileRecord {
        FileRecord(
            path: path,
            logicalSize: size,
            allocatedSize: size,
            volumeIdentifier: "vol",
            fileResourceIdentifier: path,
            linkCount: 1,
            fileContentIdentifier: 1
        )
    }
}
